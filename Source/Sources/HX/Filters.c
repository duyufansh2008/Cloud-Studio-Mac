#include "../RNNoise/include/rnnoise.h"
#include "Pitch.h"
#include "include/HX.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
typedef struct {
  double b0, b1, b2, a1, a2;
} Coeff;
typedef struct {
  double x, y;
} Memory;
typedef struct {
  Coeff band[10], highPass, presence, sibilance;
  double gain, width, alpha, mix, room, pan[2];
  int fx, lag, echo;
  float pitch, formant, robot;
} Settings;
struct Engine {
  Settings slot[3], now;
  // Producer owns back, consumer owns front. Bit 2 marks a new middle slot.
  _Atomic int middle;
  int back, front;
  double safety;
  double sr, level, gate, gain, lp1, lp2, env[3], alpha1, alpha2;
  Memory delay[2][10], hp, present, sib;
  double sibEnvelope;
  float history[2][4096];
  int index, spatial;
  double shadow[2];
  _Atomic float peak;
  Pitch *changer;
  CharacterStream *character; // owned by Processor while HAL is running
  float pitch, formant, robot;
  DenoiseState *noise;
  float speech[480], clean[480];
  int cursor, denoising;
  _Atomic unsigned int calls;
  _Atomic float rawPeak;
};
Engine *engineNew(void) { return calloc(1, sizeof(Engine)); }
void engineFree(Engine *e) {
  if (e)
    pitchDelete(e->changer);
  if (e && e->noise)
    rnnoise_destroy(e->noise);
  free(e);
}
unsigned int engineDenoised(Engine *e) { return atomic_load(&e->calls); }
float engineRawPeak(Engine *e) { return atomic_exchange(&e->rawPeak, 0); }
void engineInit(Engine *e, double rate) {
  if (e->noise)
    rnnoise_destroy(e->noise);
  pitchDelete(e->changer);
  memset(e, 0, sizeof(*e));
  atomic_init(&e->calls, 0);
  atomic_init(&e->rawPeak, 0);
  if (rate == 48000) {
    e->noise = rnnoise_create(NULL);
    // Prime the shared FFT tables on the main thread.
    if (e->noise)
      rnnoise_process_frame(e->noise, e->clean, e->speech);
  }
  e->sr = rate;
  e->safety = 1;
  e->back = 2;
  e->front = 0;
  atomic_init(&e->middle, 1);
  atomic_init(&e->peak, 0);
  e->alpha1 = 1 - exp(-2 * M_PI * 220 / rate);
  e->alpha2 = 1 - exp(-2 * M_PI * 3200 / rate);
}
// RBJ peaking, low shelf and high shelf filters.
static Coeff make(double rate, double hz, double db, double q, int kind) {
  double w = 2 * M_PI * fmin(rate * .46, fmax(20, hz)) / rate,
         A = pow(10, db / 40);
  double c = cos(w), a = sin(w) / (2 * fmax(q, 0.2)), b = 2 * sqrt(A) * a;
  double n = A + 1, m = A - 1;
  if (kind == 1) {
    double k = n + m * c + b;
    return (Coeff){A * (n - m * c + b) / k, 2 * A * (m - n * c) / k,
                   A * (n - m * c - b) / k, -2 * (m + n * c) / k,
                   (n + m * c - b) / k};
  }
  if (kind == 2) {
    double k = n - m * c + b;
    return (Coeff){A * (n + m * c + b) / k, -2 * A * (m + n * c) / k,
                   A * (n + m * c - b) / k, 2 * (m - n * c) / k,
                   (n - m * c - b) / k};
  }
  double k = 1 + a / A;
  return (Coeff){(1 + a * A) / k, -2 * c / k, (1 - a * A) / k, -2 * c / k,
                 (1 - a / A) / k};
}
void engineCharacter(Engine *e, CharacterStream *ptr) { e->character = ptr; }
int engineVoicePrepare(Engine *e, int detail) {
  int delay = 0;
  pitchDelete(e->changer);
  e->changer = pitchNew(e->sr, detail, &delay);
  return delay;
}
void engineVoiceSettings(Engine *e, double pitch, double formant,
                         double robot) {
  e->pitch = fmax(-12, fmin(12, pitch));
  e->formant = fmax(-6, fmin(6, formant));
  e->robot = fmax(0, fmin(1, robot));
}
void engineSet(Engine *e, const double *hz, const double *g, const double *q,
               const int *type, double trim, double width, int fx,
               const double *space) {
  if (e->sr <= 0)
    return;
  Settings *s = e->slot + e->back;
  for (int i = 0; i < 10; i++)
    s->band[i] = make(e->sr, hz[i], g[i], q[i], type[i]);
  // 80 Hz Butterworth low cut. Keep the additional voice filters separate
  // from user EQ so toggling them never changes any of its ten bands.
  double w = 2 * M_PI * 80 / e->sr, c = cos(w), a = sin(w) / sqrt(2.0),
         k = 1.0 / (1.0 + a);
  double b = (1.0 + c) * .5 * k;
  s->highPass = (Coeff){b, -2 * b, b, -2 * c * k, (1 - a) * k};
  s->presence = make(e->sr, 3200, 3.0, .9, 0);
  // Bandpass sidechain detects the level around sibilants.
  w = 2 * M_PI * fmin(7000, .38 * e->sr) / e->sr;
  a = sin(w) / (2.0 * 1.3);
  k = 1.0 / (1.0 + a);
  s->sibilance = (Coeff){a * k, 0, -a * k, -2 * cos(w) * k, (1 - a) * k};
  s->gain = pow(10, trim / 20);
  s->width = width;
  s->fx = fx;
  s->pitch = e->pitch;
  s->formant = e->formant;
  s->robot = e->robot;
  // Two virtual speakers. Spherical-head interaural delay and a low-pass
  // far ear, followed by two short, non-recursive room reflections.
  double theta = space[0] * M_PI / 180;
  s->lag = (int)round(e->sr * .0875 * (theta + sin(theta)) / 343);
  s->alpha = 1 - exp(-2 * M_PI * (1800 - 1000 * sin(theta)) / e->sr);
  s->mix = space[1];
  s->room = space[2];
  s->echo = (int)round(e->sr * (.006 + space[3] * .003));
  s->pan[0] = space[4];
  s->pan[1] = space[5];
  e->back = atomic_exchange(&e->middle, e->back | 4) & 3;
}
float enginePeak(Engine *e) { return atomic_exchange(&e->peak, 0); }
static inline double applyBiquad(Coeff f, Memory *u, double a) {
  double y = f.b0 * a + u->x;
  u->x = f.b1 * a - f.a1 * y + u->y;
  u->y = f.b2 * a - f.a2 * y;
  return y;
}
static inline double mic(Engine *e, double v, int fx) {
  double amp = fabs(v);
  e->level += (amp - e->level) * (amp > e->level ? .03 : .0004);
  double target = (!(fx & 1) || e->level > .005) ? 1 : 0.06;
  e->gate += (target - e->gate) * (target > e->gate ? .008 : .0006);
  v *= e->gate;
  if (fx & 2) {
    e->lp1 += e->alpha1 * (v - e->lp1);
    e->lp2 += e->alpha2 * (v - e->lp2);
    double bands[3] = {e->lp1, e->lp2 - e->lp1, v - e->lp2};
    v = 0;
    for (int j = 0; j < 3; j++) {
      double a = fabs(bands[j]);
      e->env[j] += (a - e->env[j]) * (a > e->env[j] ? .01 : .00022);
      v += bands[j] * (e->env[j] > .12 ? sqrt(.12 / e->env[j]) : 1);
    }
  }
  double bright = applyBiquad(e->now.presence, &e->present, v);
  if (fx & 128)
    v = bright;
  double sib = applyBiquad(e->now.sibilance, &e->sib, v);
  double envelope = fabs(sib);
  e->sibEnvelope +=
      (envelope - e->sibEnvelope) * (envelope > e->sibEnvelope ? .03 : .0006);
  if ((fx & 256) && e->sibEnvelope > .025)
    v -= sib * fmin(.7, 1.0 - .025 / e->sibEnvelope);
  if (fx & 4)
    v = .8 * tanh(v / .8);
  return v;
}
void engineRun(Engine *e, float *x, int count) {
  if (atomic_load(&e->middle) & 4) {
    e->front = atomic_exchange(&e->middle, e->front) & 3;
    e->now = e->slot[e->front];
  }
  Settings *s = &e->now;
  float peak = 0, raw = 0;
  int denoise = (s->fx & 32) && (s->fx & 8) && e->noise;
  if (denoise != e->denoising) {
    e->cursor = 0;
    memset(e->clean, 0, sizeof(e->clean));
    e->denoising = denoise;
  }
  if (s->fx & 8) {
    for (int i = 0; i < count; i++) {
      raw = fmaxf(raw, fabsf(x[2 * i]));
      if (denoise) {
        e->speech[e->cursor] = x[2 * i] * 32768.f;
        x[2 * i] = e->clean[e->cursor] / 32768.f;
        if (++e->cursor == 480) {
          rnnoise_process_frame(e->noise, e->clean, e->speech);
          e->cursor = 0;
          atomic_fetch_add(&e->calls, 1);
        }
      }
    }
    if (s->fx & 1024)
      csVoiceRun(e->character, x, count, s->pitch);
    else if (e->changer)
      pitchRun(e->changer, x, count, s->pitch, s->formant, s->robot,
               (s->fx & 512) != 0);
    else if (s->fx & 512)
      memset(x, 0, count * 2 * sizeof(float));
  }
  for (int i = 0; i < count; i++, x += 2) {
    double l = x[0], r = x[1], mid = (l + r) * .5,
           side = (l - r) * .5 * s->width;
    double v[2] = {mid + side, mid - side};
    if (s->fx & 8)
      v[0] = l;
    else
      raw = fmaxf(raw, fmaxf(fabsf(x[0]), fabsf(x[1])));
    if (s->fx & 16) {
      e->spatial = 1;
      int pos = e->index;
      for (int ch = 0; ch < 2; ch++)
        e->history[ch][pos] = v[ch] * s->pan[ch];
      for (int ch = 0; ch < 2; ch++) {
        float *near = e->history[ch], *far = e->history[1 - ch];
        double delayed = far[(pos - s->lag) & 4095];
        e->shadow[ch] += s->alpha * (delayed - e->shadow[ch]);
        double reflect = near[(pos - s->echo) & 4095] * .65 +
                         far[(pos - s->echo * 3 / 2) & 4095] * .35;
        v[ch] = (near[pos] + s->mix * e->shadow[ch] + s->room * reflect) /
                (1 + s->mix + s->room);
      }
      e->index = (pos + 1) & 4095;
    } else if (e->spatial) {
      e->spatial = 0;
      e->index = 0;
      memset(e->history, 0, sizeof(e->history));
      e->shadow[0] = e->shadow[1] = 0;
    }
    e->gain += .006 * (s->gain - e->gain);
    for (int ch = 0; ch < ((s->fx & 8) ? 1 : 2); ch++) {
      double a = v[ch];
      if (s->fx & 8) {
        double lowCut = applyBiquad(s->highPass, &e->hp, a);
        if (s->fx & 64)
          a = lowCut;
      }
      for (int j = 0; j < 10; j++)
        a = applyBiquad(s->band[j], &e->delay[ch][j], a);
      if (s->fx & 8)
        a = mic(e, a, s->fx);
      if (!isfinite(a))
        a = 0;
      peak = fmaxf(peak, fabs(a));
      if (s->fx & 2048)
        v[ch] = a * e->gain;
      else
        x[ch] = fmax(-1, fmin(1, a * e->gain));
    }
    if (s->fx & 2048) {
      double peakNow = fmax(fabs(v[0]), fabs(v[1]));
      double limit = peakNow > .966 ? .966 / peakNow : 1;
      e->safety = fmin(limit, e->safety + (1 - e->safety) * .00026);
      x[0] = v[0] * e->safety;
      x[1] = v[1] * e->safety;
    }
    if (s->fx & 8)
      x[1] = x[0];
  }
  if (raw > atomic_load(&e->rawPeak))
    atomic_store(&e->rawPeak, raw);
  if (peak > atomic_load(&e->peak))
    atomic_store(&e->peak, peak);
}

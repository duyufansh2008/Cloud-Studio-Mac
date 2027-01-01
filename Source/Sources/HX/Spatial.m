#import "include/HX.h"
#import <AVFoundation/AVFoundation.h>
#include <math.h>
#include <stdatomic.h>
#define QUANTUM 4096

// Prepared and disposed only while the AUHAL render callback is stopped.
// The source blocks are pulled synchronously by AVAudioEngine's manual block.
struct Binaural {
  AVAudioEngine *engine;
  AVAudioEnvironmentNode *space;
  AVAudioSourceNode *speaker[12];
  AVAudioEngineManualRenderingBlock render;
  struct {
    UInt32 number;
    AudioBuffer buffer[2];
  } output;
  float result[2][QUANTUM];
  const float *samples;
  unsigned size, cursor[12];
  int count, stride;
  _Atomic int layout;
  float delay[4096], matrix[12 * QUANTUM], low;
  unsigned pos;
  float sr, surroundMix, heightMix;
  _Atomic float busLevel[10], busTarget[8];
  float busActual[8], busSafety;
  _Atomic int expandMusic, inputKind;
  _Atomic float fieldMeter[8];
  int discreteHold, frontHold;
  float musicBass, bass2;

  int algorithm;
  _Atomic int errors, frames;
  _Atomic float wet;
  float fade;
  unsigned drain;
};
void stageFree(Binaural *p) {
  if (!p)
    return;
  [p->engine stop];
  p->render = nil;
  for (int i = 0; i < p->count; i++)
    p->speaker[i] = nil;
  p->space = nil;
  p->engine = nil;
  free(p);
}
void stageSet(Binaural *p, int enabled, double spread, double radius,
              double rotation, double elevation, double room, double amount,
              double left, double right) {
  if (!p)
    return;
  float el = elevation * M_PI / 180;
  for (int ch = 0; ch < 2; ch++) {
    float az = (rotation + (ch == 0 ? -spread : spread)) * M_PI / 180;
    AVAudioSourceNode *src = p->speaker[ch];
    src.position =
        AVAudioMake3DPoint(radius * cosf(el) * sinf(az), radius * sinf(el),
                           -radius * cosf(el) * cosf(az));
    src.volume = pow(10, (ch == 0 ? left : right) / 20.0);
    src.reverbBlend = room;
  }
  atomic_store(&p->wet, enabled ? fmin(1, fmax(0, amount)) : 0);
}
// PCM order follows FFmpeg's native 5.1(side), 7.1 and 7.1.4 layouts.
// LFE is kept centred at a conservative level. The last four channels are
// independent elevation sources when a 7.1.4 file is present.
void stageLayout(Binaural *p, int layout, double rotation, double distance,
                 double room, double centerDB, double surroundDB,
                 double lfeDB) {
  if (!p || p->count < 6)
    return;
  if (layout == 2) {
    atomic_store(&p->layout, 2);
    return;
  }
  const float angles[] = {-30, 30, 0,   0,  -145, 145,
                          -90, 90, -40, 40, -140, 140};
  for (int i = 0; i < p->count; i++) {
    float az = ((p->count == 6 && i >= 4 ? (i == 4 ? -110 : 110) : angles[i]) +
                rotation) *
               M_PI / 180;
    float el = i >= 8 ? M_PI / 4 : 0;
    AVAudioSourceNode *src = p->speaker[i];
    src.position =
        AVAudioMake3DPoint(distance * cosf(el) * sinf(az), distance * sinf(el),
                           -distance * cosf(el) * cosf(az));
    src.volume = pow(10, (i == 3   ? lfeDB
                          : i == 2 ? centerDB
                          : i >= 4 ? surroundDB
                                   : 0) /
                             20);
    src.reverbBlend = i == 3 ? 0 : room;
  }
  atomic_store(&p->layout, layout);
}
void stageWet(Binaural *p, double amount) {
  if (p)
    atomic_store(&p->wet, fmax(0, fmin(1, amount)));
}
Binaural *stageCreate(double rate) { return stageChannels(rate, 2); }
Binaural *stageChannels(double rate, int count) {
  @autoreleasepool {
    if ((count != 2 && count != 6 && count != 8 && count != 12) ||
        rate < 32000 || rate > 96000)
      return NULL;
    Binaural *p = calloc(1, sizeof(Binaural));
    if (!p)
      return NULL;
    p->count = count;
    p->busSafety = 1;
    p->sr = rate;
    atomic_init(&p->expandMusic, 0);
    atomic_init(&p->inputKind, 0);
    for (int i = 0; i < 8; i++)
      atomic_init(&p->fieldMeter[i], 0);
    @try {
      AVAudioFormat *mono =
          [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate
                                                         channels:1];
      AVAudioFormat *stereo =
          [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate
                                                         channels:2];
      AVAudioEngine *eng = [[AVAudioEngine alloc] init];
      p->engine = eng;
      NSError *e = nil;
      if (![eng
              enableManualRenderingMode:AVAudioEngineManualRenderingModeRealtime
                                 format:stereo
                      maximumFrameCount:QUANTUM
                                  error:&e]) {
        stageFree(p);
        return NULL;
      }
      AVAudioEnvironmentNode *env = [[AVAudioEnvironmentNode alloc] init];
      p->space = env;
      [eng attachNode:env];
      if (@available(macOS 27.0, *)) {
        if (![eng connect:env to:eng.mainMixerNode format:stereo error:&e]) {
          stageFree(p);
          return NULL;
        }
      } else {
        [eng connect:env to:eng.mainMixerNode format:stereo];
      }
      env.outputType = AVAudioEnvironmentOutputTypeHeadphones;
      NSArray *list = env.applicableRenderingAlgorithms;
      if ([list containsObject:@(AVAudio3DMixingRenderingAlgorithmHRTFHQ)])
        p->algorithm = AVAudio3DMixingRenderingAlgorithmHRTFHQ;
      else if ([list containsObject:@(AVAudio3DMixingRenderingAlgorithmHRTF)])
        p->algorithm = AVAudio3DMixingRenderingAlgorithmHRTF;
      else {
        stageFree(p);
        return NULL;
      }
      env.distanceAttenuationParameters.rolloffFactor = 0.15;
      env.distanceAttenuationParameters.referenceDistance = 1.0;
      env.reverbParameters.enable = YES;
      [env.reverbParameters
          loadFactoryReverbPreset:AVAudioUnitReverbPresetMediumRoom];
      env.reverbParameters.level = -9;
      for (int ch = 0; ch < count; ch++) {
        AVAudioSourceNode *src = [[AVAudioSourceNode alloc]
            initWithFormat:mono
               renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *time,
                                     AVAudioFrameCount n,
                                     AudioBufferList *out) {
                 if (out->mNumberBuffers != 1 || !out->mBuffers[0].mData ||
                     out->mBuffers[0].mDataByteSize < n * sizeof(float))
                   return kAudio_ParamError;
                 float *y = out->mBuffers[0].mData;
                 if (!p->samples || ch >= p->stride ||
                     n + p->cursor[ch] > p->size) {
                   memset(y, 0, n * sizeof(float));
                   *silent = YES;
                   return noErr;
                 }
                 const float *x = p->samples + ch + p->stride * p->cursor[ch];
                 p->cursor[ch] += n;
                 for (int j = 0; j < n; j++)
                   y[j] = x[p->stride * j];
                 *silent = NO;
                 return noErr;
               }];
        p->speaker[ch] = src;
        [eng attachNode:src];
        if (@available(macOS 27.0, *)) {
          if (![eng connect:src
                         to:env
                    fromBus:0
                      toBus:ch
                     format:mono
                      error:&e]) {
            stageFree(p);
            return NULL;
          }
        } else {
          [eng connect:src to:env fromBus:0 toBus:ch format:mono];
        }
        src.sourceMode = AVAudio3DMixingSourceModePointSource;
        src.renderingAlgorithm =
            (AVAudio3DMixingRenderingAlgorithm)p->algorithm;
      }
      stageSet(p, 0, 35, 1.8, 0, 0, 0.1, 1, 0, 0);
      [eng prepare];
      if (![eng startAndReturnError:&e]) {
        stageFree(p);
        return NULL;
      }
      p->render = eng.manualRenderingBlock;
      if (!p->render) {
        stageFree(p);
        return NULL;
      }
      return p;
    } @catch (NSException *ex) {
      NSLog(@"Spatial audio not available: %@", ex.reason);
      stageFree(p);
      return NULL;
    }
  }
}
int stageAlgorithm(Binaural *p) { return p ? p->algorithm : 0; }
int stageErrors(Binaural *p) { return p ? atomic_load(&p->errors) : 0; }
int stageFrames(Binaural *p) { return p ? atomic_load(&p->frames) : 0; }
static int render(Binaural *p, const float *x, int n, int stride) {
  p->output.number = 2;
  memset(p->cursor, 0, sizeof(p->cursor));
  for (int ch = 0; ch < 2; ch++)
    p->output.buffer[ch] = (AudioBuffer){1, n * sizeof(float), p->result[ch]};
  p->samples = x;
  p->stride = stride;
  p->size = n;
  OSStatus err = 0;
  AVAudioEngineManualRenderingStatus result =
      p->render(n, (AudioBufferList *)&p->output, &err);
  p->samples = NULL;
  if (result != AVAudioEngineManualRenderingStatusSuccess || err ||
      p->output.buffer[0].mDataByteSize != n * sizeof(float) ||
      p->output.buffer[1].mDataByteSize != n * sizeof(float)) {
    atomic_fetch_add(&p->errors, 1);
    return 0;
  }
  if (x)
    atomic_fetch_add(&p->frames, n);
  return 1;
}
int stageDecode(Binaural *p, const float *discrete, float *stereo, int n) {
  if (!p || !discrete || !stereo || n < 1 || n > QUANTUM || p->count < 6)
    return 0;
  if (!render(p, discrete, n, p->count))
    return 0;
  for (int i = 0; i < n; i++)
    for (int c = 0; c < 2; c++) {
      float y = ((float *)p->output.buffer[c].mData)[i] * .53f;
      stereo[2 * i + c] = isfinite(y) ? fmaxf(-1, fminf(1, y)) : 0;
    }
  return 1;
}
// Live matrix uses stereo mid / side. Keep centred signals in front, feed
// decorrelated high-passed ambience to side, back and elevated pairs.
static void expandStereo(Binaural *p, float *in, int n, int layout) {
  int tap[8];
  const float ms[] = {12, 14, 7, 8, 10, 11, 17, 19};
  for (int i = 0; i < 8; i++)
    tap[i] = roundf(ms[i] * p->sr * .001f);
  float a = 1 - expf(-2 * M_PI * 190 / p->sr);
  for (int i = 0; i < n; i++) {
    float *o = p->matrix + i * 12;
    float m = (in[2 * i] + in[2 * i + 1]) * .5f,
          side = (in[2 * i] - in[2 * i + 1]) * .5f;
    p->low += a * (side - p->low);
    p->delay[p->pos] = side - p->low;
    p->surroundMix += .003f * ((layout >= 8) - p->surroundMix);
    p->heightMix += .003f * ((layout == 12) - p->heightMix);
    float k = p->surroundMix;
    o[0] = in[2 * i] * (1 - .11f * k) - m * .25f * k;
    o[1] = in[2 * i + 1] * (1 - .11f * k) - m * .25f * k;
    o[2] = m * .56f * k;
    o[3] = 0;
    for (int j = 0; j < 8; j++) {
      float v = p->delay[(p->pos - tap[j]) & 4095];
      o[4 + j] = (j % 2 ? -v : v) * (j < 4 ? .42f * k : .24f * p->heightMix);
    }
    p->pos = (p->pos + 1) & 4095;
  }
}
void stageProcess(Binaural *p, float *data, int n) {
  if (!p || n < 1 || n > QUANTUM)
    return;
  float wet = atomic_load(&p->wet);
  if (wet > 0)
    p->drain = 96000;
  if (wet == 0 && p->fade == 0 && !p->drain)
    return;
  int layout = atomic_load(&p->layout);
  int matrix = p->count == 12 && (layout >= 8 || p->surroundMix > .0001f);
  int silent = wet == 0 && p->fade == 0;
  if (matrix)
    expandStereo(p, data, n, layout);
  if (wet == 0)
    p->drain = p->drain > n ? p->drain - n : 0;
  if (!render(p, silent ? NULL : matrix ? p->matrix : data, n, matrix ? 12 : 2))
    return;
  for (int i = 0; i < n; i++) {
    p->fade += fmaxf(-.002, fminf(.002, wet - p->fade));
    for (int c = 0; c < 2; c++) {
      float y = ((float *)p->output.buffer[c].mData)[i];
      if (isfinite(y))
        data[2 * i + c] = fmaxf(
            -1, fminf(1, data[2 * i + c] * (1 - p->fade) + y * p->fade * .85));
    }
  }
}

// MPEG 7.1 C order on Core Audio: L R C LFE Ls Rs Rls Rrs.
// stageDecode uses FFmpeg order, whose back and side pairs are reversed.
// Keep all eight discrete channels until AVAudioEnvironmentNode renders them.
void busTrim(Binaural *p, int lane, float value) {
  if (p && lane >= 0 && lane < 8)
    atomic_store(&p->busTarget[lane], fmaxf(0, fminf(1, value)));
}
void busRead(Binaural *p, float *values) {
  for (int i = 0; i < 10; i++)
    values[i] = p ? atomic_exchange(&p->busLevel[i], 0) : 0;
}
// Keep input metering independent of virtual speaker activity. L/R alone
// cannot establish the source format. Allow a quiet gap in discrete material.
void busStereo(Binaural *p, int on) {
  if (p)
    atomic_store(&p->expandMusic, on);
}
int busMode(Binaural *p) { return p ? atomic_load(&p->inputKind) : 0; }
void busField(Binaural *p, float *meters) {
  for (int i = 0; i < 8; i++)
    meters[i] = p ? atomic_exchange(&p->fieldMeter[i], 0) : 0;
}
int busRender(Binaural *p, const float *src, float *out, int n) {
  if (!p || p->count != 8 || !src || !out || n < 1 || n > QUANTUM)
    return 0;
  const int index[8] = {0, 1, 2, 3, 6, 7, 4, 5};
  float target[8], peak[10] = {0}, field[8] = {0};
  for (int i = 0; i < 8; i++)
    target[i] = atomic_load(&p->busTarget[i]);
  for (int j = 0; j < n; j++)
    for (int i = 0; i < 8; i++) {
      float x = src[8 * j + i];
      if (isfinite(x))
        peak[i] = fmaxf(peak[i], fabsf(x));
    }
  int more = 0;
  for (int i = 2; i < 8; i++)
    more |= peak[i] > 0.00001f;
  p->discreteHold =
      more ? 192000 : (p->discreteHold > n ? p->discreteHold - n : 0);
  p->frontHold = fmaxf(peak[0], peak[1]) > 0.00001f
                     ? 24000
                     : (p->frontHold > n ? p->frontHold - n : 0);
  int enabled = atomic_load(&p->expandMusic);
  int expand = enabled && !p->discreteHold;
  atomic_store(&p->inputKind, p->discreteHold ? 3
                                              : (!p->frontHold ? 0
                                                 : expand      ? 2
                                                               : 1));
  // Delay only the side signal. The centre stays on axis. 2-pole low pass
  // lends a little weight to the low-frequency channel without extra gain.
  for (int j = 0; j < n; j++) {
    float lane[8];
    for (int i = 0; i < 8; i++) {
      float x = src[8 * j + i];
      lane[i] = isfinite(x) ? x : 0;
    }
    if (more)
      p->surroundMix = 0;
    else
      p->surroundMix +=
          fminf(.00055f, fmaxf(-.00055f, (float)expand - p->surroundMix));
    float k = p->surroundMix;
    if (k > 0) {
      float m = (lane[0] + lane[1]) * .5f, d = (lane[0] - lane[1]) * .5f;
      p->low += .02456f * (d - p->low);
      p->musicBass += .01236f * (m - p->musicBass);
      p->bass2 += .01236f * (p->musicBass - p->bass2);
      p->delay[p->pos] = d - p->low;
      lane[0] -= k * (.09f * lane[0] + .24f * m + .06f * p->bass2);
      lane[1] -= k * (.09f * lane[1] + .24f * m + .06f * p->bass2);
      lane[2] += k * .50f * m;
      lane[3] += k * .22f * p->bass2;
      lane[4] += k * .57f * p->delay[(p->pos - 336) & 4095];
      lane[5] -= k * .57f * p->delay[(p->pos - 417) & 4095];
      lane[6] += k * .39f * p->delay[(p->pos - 636) & 4095];
      lane[7] -= k * .39f * p->delay[(p->pos - 792) & 4095];
    } else {
      p->delay[p->pos] = 0;
      p->low = p->musicBass = p->bass2 = 0;
    }
    p->pos = (p->pos + 1) & 4095;
    for (int i = 0; i < 8; i++) {
      p->busActual[i] += .006f * (target[i] - p->busActual[i]);
      float y = lane[i] * p->busActual[i];
      p->matrix[j * 8 + index[i]] = y;
      field[i] = fmaxf(field[i], fabsf(y));
    }
  }
  for (int i = 0; i < 8; i++)
    if (field[i] > atomic_load(&p->fieldMeter[i]))
      atomic_store(&p->fieldMeter[i], field[i]);
  // Unlike movie decoding, the 7.1 output is already controlled by the
  // headset master. Leave quiet passages at unity and link both ears on peaks.
  if (!render(p, p->matrix, n, 8))
    return 0;
  for (int j = 0; j < n; j++) {
    float l = ((float *)p->output.buffer[0].mData)[j];
    float r = ((float *)p->output.buffer[1].mData)[j];
    if (!isfinite(l) || !isfinite(r))
      l = r = 0;
    float m = fmaxf(fabsf(l), fabsf(r));
    float limit = m > .966f ? .966f / m : 1.f;
    p->busSafety = fminf(limit, p->busSafety + (1 - p->busSafety) * .00026f);
    out[2 * j] = l * p->busSafety;
    out[2 * j + 1] = r * p->busSafety;
  }
  for (int j = 0; j < n; j++)
    for (int i = 0; i < 2; i++)
      peak[8 + i] = fmaxf(peak[8 + i], fabsf(out[2 * j + i]));
  for (int i = 0; i < 10; i++)
    if (peak[i] > atomic_load(&p->busLevel[i]))
      atomic_store(&p->busLevel[i], peak[i]);
  return 1;
}

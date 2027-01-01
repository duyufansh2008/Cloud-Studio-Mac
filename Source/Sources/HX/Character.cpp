#ifndef CLOUD_WITH_BEATRICE
#include "include/Character.h"
#include <algorithm>
extern "C" int csVoiceAvailable(void){return 0;}
extern "C" CharacterStream *csVoiceOpen(const char *,int){return nullptr;}
extern "C" void csVoiceClose(CharacterStream *){}
extern "C" void csVoiceRun(CharacterStream *,float *p,int n,float){
  if(p && n>0)std::fill_n(p,2*n,0.f);
}
#else
extern "C" int csVoiceAvailable(void){return 1;}
// Local, single-stream speaker conversion for the 48 kHz headset microphone.
#include "include/Character.h"
#include "Pitch.h"
#include "beatrice.h"
#include <algorithm>
#include <cmath>
#include <string>
#include <vector>
#define B(name) Beatrice20rc0_##name
namespace {
struct Style {
  int voice, resonance;
  float baseHz;
};
constexpr Style styles[] = {
    {55, 3, 190}, {14, 6, 252}, {49, 7, 213}, {72, 4, 142}};
// Causal, unity gain windowed-sinc filter for 48 -> 16 and 24 -> 48 kHz.
// Double storage lets the inner product read a continuous range.
struct LowPass {
  static constexpr int n = 61;
  float weights[n], ring[2 * n] = {};
  int head = 0;
  explicit LowPass(double cutoff) {
    double sum = 0;
    for (int j = 0; j < n; j++) {
      double x = j - (n - 1) / 2;
      double w = .42 + .5 * cos(M_PI * x / 30) + .08 * cos(2 * M_PI * x / 30);
      weights[j] =
          w * (x == 0 ? 2 * cutoff : sin(2 * M_PI * cutoff * x) / (M_PI * x));
      sum += weights[j];
    }
    for (auto &f : weights)
      f /= sum;
  }
  void push(float f) {
    ring[head] = ring[head + n] = f;
    if (++head == n)
      head = 0;
  }
  float read() const {
    float r = 0;
    for (int i = 0; i < n; i++)
      r += weights[i] * ring[head + i];
    return r;
  }
};
} // namespace
struct CharacterStream {
#define MODULE(n) B(n) *n = B(Create##n)()
  MODULE(PhoneExtractor);
  MODULE(PhoneContext1);
  MODULE(PitchEstimator);
  MODULE(PitchContext1);
  MODULE(WaveformGenerator);
  MODULE(WaveformContext1);
  MODULE(EmbeddingSetter);
  MODULE(EmbeddingContext);
#undef MODULE
  LowPass down{7150. / 48000}, up{11100. / 48000};
  float input[160] = {}, output[240] = {}, target = 0, base = 0, delta = 0;
  int frame = 0, voiced = 0;
  Pitch *supplement = nullptr;
  int latency = 0, cursor = 0;
  float resonance = 0, low = 0, neuralLow = 0;
  float delayed[512] = {};
  ~CharacterStream() {
    pitchDelete(supplement);

#define DROP(n)                                                                \
  if (n)                                                                       \
  B(Destroy##n)(n)
    DROP(EmbeddingContext);
    DROP(EmbeddingSetter);
    DROP(WaveformContext1);
    DROP(WaveformGenerator);
    DROP(PhoneContext1);
    DROP(PhoneExtractor);
    DROP(PitchContext1);
    DROP(PitchEstimator);
#undef DROP
  }
  bool load(const std::string &dir, Style s) {
    if (!PhoneExtractor || !PitchEstimator || !WaveformGenerator ||
        !EmbeddingSetter || !PhoneContext1 || !PitchContext1 ||
        !WaveformContext1 || !EmbeddingContext)
      return false;
    auto path = [&](const char *file) { return dir + "/" + file + ".bin"; };
    if (B(ReadPhoneExtractorParameters)(PhoneExtractor,
                                        path("phone_extractor").c_str()) ||
        B(ReadPitchEstimatorParameters)(PitchEstimator,
                                        path("pitch_estimator").c_str()) ||
        B(ReadWaveformGeneratorParameters)(
            WaveformGenerator, path("waveform_generator").c_str()) ||
        B(ReadEmbeddingSetterParameters)(EmbeddingSetter,
                                         path("embedding_setter").c_str()))
      return false;
    auto file = path("speaker_embeddings");
    int count = 0;
    if (B(ReadNSpeakers)(file.c_str(), &count) || count != 100 || s.voice < 0 ||
        s.voice >= count)
      return false;
    constexpr int code = 512 * 128, width = 256, kv = 384 * 128;
    std::vector<float> codes(code * count), voices(width * count),
        formants(width * 9), keys(kv * count);
    if (B(ReadSpeakerEmbeddings)(file.c_str(), codes.data(), voices.data(),
                                 formants.data(), keys.data()))
      return false;
    B(SetCodebook)(PhoneContext1, codes.data() + s.voice * code);
    B(SetVQNumNeighbors)(PhoneContext1, 0);
    B(SetAdditiveSpeakerEmbedding)(EmbeddingSetter,
                                   voices.data() + s.voice * width,
                                   EmbeddingContext, WaveformContext1);
    B(SetFormantShiftEmbedding)(EmbeddingSetter,
                                formants.data() + s.resonance * width,
                                EmbeddingContext, WaveformContext1);
    B(RegisterKeyValueSpeakerEmbedding)(
        EmbeddingSetter, keys.data() + s.voice * kv, EmbeddingContext);
    for (int i = 0; i < 4; i++)
      B(SetKeyValueSpeakerEmbedding)(EmbeddingSetter, i, EmbeddingContext,
                                     WaveformContext1);
    supplement = pitchNew(48000, 0, &latency);
    if (!supplement || latency != 1536)
      return false;
    resonance = s.baseHz > 230   ? 2.75f
                : s.baseHz > 200 ? 1.75f
                : s.baseHz > 170 ? 1.0f
                                 : -.75f;
    target = 96 * log2f(s.baseHz / 55);
    for (int i = 0; i < 6; i++)
      infer(0);
    std::fill_n(output, 240, 0.f);
    return true;
  }
  void infer(float tune) {
    float phones[128], features[4];
    int f0;
    B(ExtractPhone1)(PhoneExtractor, input, phones, PhoneContext1);
    B(EstimatePitch1)(PitchEstimator, input, &f0, features, PitchContext1);
    // Follow the long-term register only. Keep Mandarin tone movement within
    // each syllable. Exclude whispered/unvoiced and near-silent frames.
    if (f0 > 40 && f0 < 290 && features[0] > -.58f) {
      if (!voiced)
        base = f0;
      base += std::clamp(float(f0) - base, -44.f, 44.f) *
              (voiced < 35 ? .055f : .004f);
      float goal = std::clamp(target - base, -122.f, 148.f);
      delta = voiced ? delta + (goal - delta) * .05f : goal;
      voiced = std::min(voiced + 1, 1000);
    }
    int pitch = std::clamp(int(std::round(f0 + delta + 8 * tune)), 1, 447);
    B(GenerateWaveform1)(WaveformGenerator, phones, &pitch, features, output,
                         WaveformContext1);
  }
};
extern "C" CharacterStream *csVoiceOpen(const char *dir, int style) {
  if (!dir || style < 0 || style >= 4)
    return nullptr;
  CharacterStream *p = nullptr;
  try {
    p = new CharacterStream;
    if (p->load(dir, styles[style]))
      return p;
  } catch (...) {
  }
  delete p;
  return nullptr;
}
extern "C" void csVoiceClose(CharacterStream *p) { delete p; }
extern "C" void csVoiceRun(CharacterStream *p, float *data, int frames,
                           float tune) {
  if (!p) {
    std::fill_n(data, 2 * frames, 0.f);
    return;
  }
  float buffer[1024];
  for (int i = 0; i < frames; i += 512) {
    const int span = std::min(frames - i, 512);
    std::copy_n(data + 2 * i, span * 2, buffer);
    pitchRun(p->supplement, buffer, span,
             std::clamp(p->delta / 8 + tune, -14.f, 16.f), p->resonance, 0, 1);
    for (int t = i; t < i + span; t++) {

      int f = p->frame;
      p->down.push(
          std::isfinite(data[2 * t]) ? std::clamp(data[2 * t], -1.f, 1.f) : 0);
      if (f % 3 == 2)
        p->input[f / 3] = p->down.read();
      p->up.push(f % 2 == 0 ? 2 * p->output[f / 2] : 0);
      float y = p->up.read();
      // Match the 32 ms pitch shifter to the neural stream; restore transformed
      // articulation above ~1.4 kHz.
      float z = p->delayed[p->cursor];
      p->delayed[p->cursor] = buffer[2 * (t - i)];
      if (++p->cursor == 288)
        p->cursor = 0;
      p->low += .17f * (z - p->low);
      p->neuralLow += .17f * (y - p->neuralLow);
      y += .68f * ((z - p->low) - (y - p->neuralLow));
      data[2 * t] = data[2 * t + 1] =
          std::isfinite(y) ? std::clamp(y, -.94f, .94f) : 0;
      if (++p->frame == 480) {
        p->infer(tune);
        p->frame = 0;
      }
    }
  }
}

#endif

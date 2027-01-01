#pragma once
#include <stdint.h>
typedef struct {
  int status, link, percent, mv, charging, mic, monitor, minutes, prompt, rev,
      wired, source, monitorIndex;
} HXState;
HXState hxRead(void);
int hxCommand(int op, int value, const double *eq);
int hxSingleBand(int index, double dB);
int hxPacket(int op, int value, int index, uint8_t *data);
typedef struct Engine Engine;
Engine *engineNew(void);
void engineFree(Engine *);
void engineInit(Engine *, double hz);
void engineSet(Engine *, const double *frequencies, const double *gains,
               const double *q, const int *kinds, double trim, double width,
               int features, const double *space);
int engineVoicePrepare(Engine *e, int detail);
void engineVoiceSettings(Engine *e, double pitch, double formant, double robot);
void engineRun(Engine *, float *stereo, int frames);
float enginePeak(Engine *);
unsigned int engineDenoised(Engine *e);
float engineRawPeak(Engine *e);

// An AVAudioEngine in real-time manual mode, with independent left/right
// emitters.
typedef struct Binaural Binaural;
Binaural *stageCreate(double rate);
void stageFree(Binaural *);
void busTrim(Binaural *, int lane, float linear);
void busRead(Binaural *, float *tenValues);
int busRender(Binaural *, const float *eight, float *stereo, int frames);
void stageWet(Binaural *, double amount);
void stageSet(Binaural *, int enabled, double spread, double radius,
              double rotation, double elevation, double room, double amount,
              double left, double right);
void stageProcess(Binaural *, float *data, int count);
int stageAlgorithm(Binaural *);
int stageErrors(Binaural *);
int stageFrames(Binaural *);

Binaural *stageChannels(double rate, int channels);
void stageLayout(Binaural *, int layout, double rotation, double distance,
                 double room, double centerDB, double surroundDB, double lfeDB);
int stageDecode(Binaural *, const float *discrete, float *stereo, int n);
#include "Character.h"
void engineCharacter(Engine *, CharacterStream *);
void busStereo(Binaural *, int on);
int busMode(Binaural *);
void busField(Binaural *, float *eightValues);

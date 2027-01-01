#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct Pitch Pitch;
Pitch *pitchNew(double sr, int detail, int *latencyFrames);
void pitchDelete(Pitch *);
void pitchRun(Pitch *p, float *stereo, int n, float shift, float formant, float robot, int on);
#ifdef __cplusplus
}
#endif

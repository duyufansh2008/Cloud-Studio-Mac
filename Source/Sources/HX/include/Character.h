#pragma once
#ifdef __cplusplus
extern "C" {
#endif
int csVoiceAvailable(void);
typedef struct CharacterStream CharacterStream;
CharacterStream *csVoiceOpen(const char *directory, int style);
void csVoiceRun(CharacterStream *stream, float *stereo, int frames,
                float adjustment);
void csVoiceClose(CharacterStream *stream);
#ifdef __cplusplus
}
#endif

#ifndef LGERKINO_TONE_H
#define LGERKINO_TONE_H
#include <stdbool.h>
#include <stdint.h>

typedef struct KinoTone KinoTone;
KinoTone *KinoToneCreate(void);
void KinoToneDestroy(KinoTone *tone);
// May be called from UI during playback. Gain steps are half dB.
void KinoToneSet(KinoTone *tone, int bass, int warmth, int mid, int presence, int air, int width);
int KinoToneChannels(KinoTone *tone);
// Prepare and process are serialized by the owning audio tap.
void KinoTonePrepare(KinoTone *tone, double rate);
void KinoToneRender(KinoTone *tone, float *left, float *right, int stride, int frames, bool discontinuity);

#endif

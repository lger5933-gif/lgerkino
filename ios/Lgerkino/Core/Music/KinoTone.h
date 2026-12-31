#ifndef LGERKINO_TONE_H
#define LGERKINO_TONE_H
#include <stdbool.h>
#include <stdint.h>

typedef struct KinoTone KinoTone;
KinoTone *KinoToneCreate(void);
void KinoToneDestroy(KinoTone *tone);
// May be called from UI during playback. Gain steps are half dB.
void KinoToneSet(KinoTone *tone, int bass, int warmth, int mid, int presence, int air, int width);
void KinoToneSetAdaptive(KinoTone *tone, int bass, int warmth, int mid, int presence, int air, int width, bool bypass);
// Packed target, zero until sufficient non-silent input is available.
uint32_t KinoToneAnalysis(KinoTone *tone);
// Single control-thread consumer. Capture happens before any processing.
bool KinoToneBeginClip(KinoTone *tone);
void KinoToneCancelClip(KinoTone *tone);
const float *KinoToneClip(KinoTone *tone, int *frames, int *channels, double *rate);
int KinoToneChannels(KinoTone *tone);
// Offline only. Measure perceptually weighted power and render faded PCM16.
double KinoClipPower(const float *samples, int frames, int channels, double rate, double *peak);
void KinoClipEncode(const float *samples, int16_t *out, int frames, int channels, double rate, double gain);
// Prepare and process are serialized by the owning audio tap.
void KinoTonePrepare(KinoTone *tone, double rate);
void KinoToneRender(KinoTone *tone, float *left, float *right, int stride, int frames, bool discontinuity);

#endif

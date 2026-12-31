#include "KinoTone.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// One renderer per player item. The control thread publishes all settings in
// one atomic word. No audio buffers, locks or Swift objects cross threads.
typedef struct {
    double b0, b1, b2, a1, a2;
    double z1[2], z2[2];
} Peak;

typedef struct {
    Peak bands[5];
    int count;
    double gain, width, envelope;
    bool dry;
} Bank;

struct KinoTone {
    _Atomic(uint32_t) requested;
    atomic_int channels;
    uint32_t applied;
    double rate, release;
    int fadeLength, remaining, active;
    Bank banks[2];
};

KinoTone *KinoToneCreate(void) {
    KinoTone *tone = calloc(1, sizeof(KinoTone));
    if (tone) {
        atomic_init(&tone->requested, 0);
        atomic_init(&tone->channels, 0);
        KinoToneSet(tone, 0, 0, 0, 0, 0, 100);
    }
    return tone;
}

void KinoToneDestroy(KinoTone *tone) { free(tone); }

int KinoToneChannels(KinoTone *tone) {
    return tone ? atomic_load_explicit(&tone->channels, memory_order_relaxed) : 0;
}

void KinoToneSet(KinoTone *tone, int bass, int warmth, int mid, int presence, int air, int width) {
    if (!tone) return;
    int steps[] = {bass, warmth, mid, presence, air};
    uint32_t word = (uint32_t)(width < 0 ? 0 : width > 150 ? 150 : width) / 2;
    for (int i = 4; i >= 0; --i) {
        int step = steps[i] < -12 ? -12 : steps[i] > 12 ? 12 : steps[i];
        word = (word << 5) | (uint32_t)(step + 12);
    }
    atomic_store_explicit(&tone->requested, word, memory_order_relaxed);
}

void KinoTonePrepare(KinoTone *tone, double rate) {
    if (!tone) return;
    atomic_store_explicit(&tone->channels, 0, memory_order_relaxed);
    tone->rate = (rate >= 8000 && rate <= 384000) ? rate : 0;
    tone->release = tone->rate ? exp(-1.0 / (0.090 * rate)) : 0;
    tone->fadeLength = (int)(0.025 * tone->rate);
    tone->applied = UINT32_MAX;
}

static void configure(Bank *bank, double rate, uint32_t word, bool stereo) {
    memset(bank, 0, sizeof(*bank));
    static const double center[] = {70, 250, 1000, 3200, 10000};
    double boost = 0;
    for (int i = 0; i < 5; ++i, word >>= 5) {
        double db = ((int)(word & 31) - 12) * 0.5;
        if (db == 0 || center[i] >= rate * 0.48) continue;
        // Constant-Q peaking biquad. Use doubles even for Float32 PCM so
        // low-frequency poles stay accurate on high sample-rate inputs.
        double w = 6.283185307179586 * center[i] / rate;
        double a = pow(10.0, db / 40.0);
        double alpha = sin(w) / (2 * 0.9);
        double scale = 1 / (1 + alpha / a);
        Peak *p = &bank->bands[bank->count++];
        p->b0 = (1 + alpha * a) * scale;
        p->b1 = p->a1 = -2 * cos(w) * scale;
        p->b2 = (1 - alpha * a) * scale;
        p->a2 = (1 - alpha / a) * scale;
        boost = fmax(boost, db);
    }
    bank->width = stereo ? word / 50.0 : 1.0;
    bank->dry = !bank->count && bank->width == 1;
    bank->gain = pow(10, -boost / 20) / fmax(1, bank->width);
    bank->envelope = 1;
}

static inline double filter(Bank *bank, int channel, double x) {
    for (int i = 0; i < bank->count; ++i) {
        Peak *p = &bank->bands[i];
        double y = p->b0 * x + p->z1[channel];
        p->z1[channel] = p->b1 * x - p->a1 * y + p->z2[channel];
        p->z2[channel] = p->b2 * x - p->a2 * y;
        x = y;
    }
    return x;
}

typedef struct { double l, r; } Pair;
static inline Pair sample(Bank *bank, Pair input, bool stereo, double release) {
    if (bank->dry) return input;
    double l = filter(bank, 0, input.l);
    double r = stereo ? filter(bank, 1, input.r) : l;
    double mid = (l + r) * 0.5 * bank->gain;
    double side = (l - r) * 0.5 * bank->gain * bank->width;
    l = mid + side;
    r = mid - side;
    // Linked sample-peak protection preserves the stereo image on transients.
    double peak = fmax(fabs(l), fabs(r));
    double ceiling = peak > 0.98 ? 0.98 / peak : 1;
    bank->envelope = fmin(ceiling, 1 - (1 - bank->envelope) * release);
    return (Pair){l * bank->envelope, r * bank->envelope};
}

void KinoToneRender(KinoTone *tone, float *left, float *right, int stride, int frames, bool discontinuity) {
    if (!tone || !tone->rate || !left || frames <= 0 || (stride != 1 && stride != 2)) return;
    int channels = right ? 2 : 1;
    uint32_t word = atomic_load_explicit(&tone->requested, memory_order_relaxed);
    if (discontinuity || tone->applied == UINT32_MAX || KinoToneChannels(tone) != channels) {
        tone->remaining = 0;
        configure(&tone->banks[tone->active], tone->rate, word, right != NULL);
        tone->applied = word;
        atomic_store_explicit(&tone->channels, channels, memory_order_relaxed);
    } else if (!tone->remaining && word != tone->applied) {
        // Fade between stable filters instead of interpolating their poles.
        tone->active ^= 1;
        configure(&tone->banks[tone->active], tone->rate, word, right != NULL);
        tone->applied = word;
        tone->remaining = tone->fadeLength;
    }
    Bank *current = &tone->banks[tone->active];
    if (current->dry && !tone->remaining) return;
    for (int i = 0; i < frames; ++i) {
        int j = i * stride;
        Pair in = {left[j], right ? right[j] : 0};
        if (!isfinite(in.l)) in.l = 0;
        if (!isfinite(in.r)) in.r = 0;
        Pair out = sample(current, in, right != NULL, tone->release);
        if (tone->remaining) {
            Pair old = sample(&tone->banks[tone->active ^ 1], in, right != NULL, tone->release);
            double t = (double)tone->remaining-- / tone->fadeLength;
            out.l += (old.l - out.l) * t;
            out.r += (old.r - out.r) * t;
        }
        left[j] = (float)out.l;
        if (right) right[j] = (float)out.r;
    }
}

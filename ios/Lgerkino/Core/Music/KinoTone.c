#include "KinoTone.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// One renderer per player item. The control thread publishes all settings in
// one atomic word. The optional clip is handed off only after the writer
// publishes completion. No locks, heap allocation or Swift calls in render.
typedef struct {
    double b0, b1, b2, a1, a2;
    double z1[2], z2[2];
} Peak;

typedef struct {
    Peak bands[5];
    int count;
    double gain, width, envelope, bassSide, bassBlend;
    bool dry;
} Bank;

typedef struct {
    Peak bands[5];
    double energy[5], average[5], total, side, spread;
    int frames, seconds;
    uint32_t target;
} Spectrum;

typedef struct {
    float *samples;
    atomic_uint state; // odd = recording, following even = immutable, zero = cancelled
    unsigned serial, writer;
    double rate;
    int frames, channels;
} Clip;

struct KinoTone {
    _Atomic(uint64_t) requested;
    _Atomic(uint32_t) analysis;
    Spectrum spectrum;
    Clip clip;
    atomic_int channels;
    uint64_t applied, spectrumBase;
    double rate, release, adaptiveGain;
    int fadeLength, remaining, active;
    Bank banks[2];
};

KinoTone *KinoToneCreate(void) {
    KinoTone *tone = calloc(1, sizeof(KinoTone));
    if (tone) {
        atomic_init(&tone->requested, 0);
        atomic_init(&tone->channels, 0);
        atomic_init(&tone->analysis, 0);
        atomic_init(&tone->clip.state, 0);
        KinoToneSet(tone, 0, 0, 0, 0, 0, 100);
    }
    return tone;
}

void KinoToneDestroy(KinoTone *tone) {
    if (tone) free(tone->clip.samples);
    free(tone);
}

bool KinoToneBeginClip(KinoTone *tone) {
    if (!tone || !KinoToneChannels(tone)) return false;
    Clip *c = &tone->clip;
    if (!c->samples) c->samples = calloc(5 * 192000 * 2, sizeof(float));
    if (!c->samples) return false;
    c->serial += 2;
    atomic_store_explicit(&c->state, c->serial | 1U, memory_order_release);
    return true;
}

void KinoToneCancelClip(KinoTone *tone) {
    if (!tone) return;
    Clip *c = &tone->clip;
    unsigned state = atomic_exchange(&c->state, 0);
    if (state && !(state & 1)) {
        free(c->samples);
        c->samples = NULL;
    }
}

const float *KinoToneClip(KinoTone *tone, int *frames, int *channels, double *rate) {
    if (!tone) return NULL;
    Clip *c = &tone->clip;
    unsigned state = atomic_load_explicit(&c->state, memory_order_acquire);
    if (!state || (state & 1)) return NULL;
    *frames = c->frames;
    *channels = c->channels;
    *rate = c->rate;
    return c->samples;
}

static void capture(Clip *c, double rate, float *l, float *r, int stride, int frames, bool reset) {
    unsigned id = atomic_load_explicit(&c->state, memory_order_acquire);
    if (!(id & 1) || rate > 192000) return;
    if (id != c->writer || reset || c->rate != rate) {
        c->writer = id;
        c->rate = rate;
        c->frames = 0;
        c->channels = r ? 2 : 1;
    }
    int limit = (int)(5 * rate);
    int n = frames < limit - c->frames ? frames : limit - c->frames;
    float *dest = c->samples + c->frames * c->channels;
    for (int i = 0; i < n; i++) {
        *dest++ = isfinite(l[i * stride]) ? l[i * stride] : 0;
        if (r) *dest++ = isfinite(r[i * stride]) ? r[i * stride] : 0;
    }
    c->frames += n;
    if (c->frames == limit) atomic_compare_exchange_strong(&c->state, &id, id + 1);
}

uint32_t KinoToneAnalysis(KinoTone *tone) {
    return tone ? atomic_load_explicit(&tone->analysis, memory_order_relaxed) : 0;
}

int KinoToneChannels(KinoTone *tone) {
    return tone ? atomic_load_explicit(&tone->channels, memory_order_relaxed) : 0;
}

static uint32_t pack(const int steps[5], int width) {
    uint32_t word = (uint32_t)(width < 0 ? 0 : width > 150 ? 150 : width) / 2;
    for (int i = 4; i >= 0; --i) {
        int step = steps[i] < -12 ? -12 : steps[i] > 12 ? 12 : steps[i];
        word = (word << 5) | (uint32_t)(step + 12);
    }
    return word;
}

#define ADAPTIVE (UINT64_C(1) << 32)
#define BYPASS (UINT64_C(1) << 33)
void KinoToneSet(KinoTone *tone, int a, int b, int c, int d, int e, int width) {
    if (tone) atomic_store(&tone->requested, pack((int[]){a,b,c,d,e}, width));
}

void KinoToneSetAdaptive(KinoTone *tone, int a, int b, int c, int d, int e, int width, bool bypass) {
    if (tone) atomic_store(&tone->requested, ADAPTIVE | (bypass ? BYPASS : 0) | pack((int[]){a,b,c,d,e}, width));
}

void KinoTonePrepare(KinoTone *tone, double rate) {
    if (!tone) return;
    atomic_store_explicit(&tone->channels, 0, memory_order_relaxed);
    tone->rate = (rate >= 8000 && rate <= 384000) ? rate : 0;
    tone->release = tone->rate ? exp(-1.0 / (0.090 * rate)) : 0;
    tone->fadeLength = (int)(0.025 * tone->rate);
    tone->applied = UINT64_MAX;
    atomic_store(&tone->analysis, 0);
}

static const double center[] = {70, 250, 1000, 3200, 10000};

// Estimate average power over logarithmically spaced bands. Leave room
// for transients without turning the entire mix down by the largest EQ
// boost. This reference is fixed per setting, independent of song level.
static double referenceGain(const Bank *bank, double rate) {
    const double hz[] = {40, 63, 100, 160, 250, 400, 630, 1000, 1600, 2500, 4000, 6300, 10000, 16000};
    double total = 0, weight = 0;
    for (unsigned i = 0; i < sizeof(hz) / sizeof(*hz) && hz[i] < 0.48 * rate; i++) {
        double omega = 6.283185307179586 * hz[i] / rate;
        double c = cos(omega), s = sin(omega);
        double power = 1;
        for (int k = 0; k < bank->count; k++) {
            // Evaluate H(z) after multiplying numerator and denominator by z.
            const Peak *p = &bank->bands[k];
            double nr = (p->b0 + p->b2) * c + p->b1, ni = (p->b0 - p->b2) * s;
            double dr = (1 + p->a2) * c + p->a1, di = (1 - p->a2) * s;
            power *= (nr*nr + ni*ni) / (dr*dr + di*di);
        }
        double w = hz[i] < 60 || hz[i] > 12000 ? 0.5 : 1;
        total += w * power;
        weight += w;
    }
    // Reserve a small share for stereo ambience. Never make up cuts.
    double widthPower = 1 + 0.18 * fmax(0, bank->width * bank->width - 1);
    return 1 / sqrt(fmax(1, total / weight) * widthPower);
}

static void configure(Bank *bank, double rate, uint64_t setting, bool stereo, double adaptiveGain) {
    uint32_t word = (uint32_t)setting;
    memset(bank, 0, sizeof(*bank));
    for (int i = 0; i < 5; ++i, word >>= 5) {
        double db = ((int)(word & 31) - 12) * 0.5;
        if (db == 0 || center[i] >= rate * 0.48) continue;
        // Constant-Q peaking biquad. Use doubles even for Float32 PCM so
        // low-frequency poles stay accurate on high sample-rate inputs.
        double w = 6.283185307179586 * center[i] / rate;
        double a = pow(10.0, db / 40.0);
        // Broader outer bands include the bass attack and cymbal overtones.
        double q = (i == 0 || i == 4) ? 0.62 : 0.9;
        double alpha = sin(w) / (2 * q);
        double scale = 1 / (1 + alpha / a);
        Peak *p = &bank->bands[bank->count++];
        p->b0 = (1 + alpha * a) * scale;
        p->b1 = p->a1 = -2 * cos(w) * scale;
        p->b2 = (1 - alpha * a) * scale;
        p->a2 = (1 - alpha / a) * scale;
    }
    bank->width = stereo ? word / 50.0 : 1.0;
    bank->dry = !bank->count && bank->width == 1;
    bank->gain = (setting & ADAPTIVE) ? adaptiveGain : referenceGain(bank, rate);
    bank->bassBlend = 1 - exp(-6.283185307179586 * 190 / rate);
    bank->envelope = 1;
}

static inline double tick(Peak *p, int channel, double x) {
    double y = p->b0 * x + p->z1[channel];
    p->z1[channel] = p->b1 * x - p->a1 * y + p->z2[channel];
    p->z2[channel] = p->b2 * x - p->a2 * y;
    return y;
}

static void resetSpectrum(Spectrum *s, double rate) {
    memset(s, 0, sizeof(*s));
    for (int i = 0; i < 5; i++) {
        if (center[i] >= rate * 0.48) continue;
        double w = 6.283185307179586 * center[i] / rate;
        double alpha = sin(w) / 2.4;
        Peak *p = &s->bands[i];
        p->b0 = alpha / (1 + alpha);
        p->b2 = -p->b0;
        p->a1 = -2 * cos(w) / (1 + alpha);
        p->a2 = (1 - alpha) / (1 + alpha);
    }
}

static uint32_t analyze(Spectrum *s, uint32_t base, double rate, float *l, float *r, int stride, int frames) {
    // Pre-EQ band energy relative to total power, including out-of-phase content.
    for (int i = 0; i < frames; i++) {
        double a = isfinite(l[i * stride]) ? l[i * stride] : 0;
        double b = r && isfinite(r[i * stride]) ? r[i * stride] : a;
        s->total += a*a + b*b;
        s->side += (a-b)*(a-b)*0.5;
        for (int k = 0; k < 5; k++) {
            double u = tick(&s->bands[k], 0, a);
            double v = r ? tick(&s->bands[k], 1, b) : u;
            s->energy[k] += u*u + v*v;
        }
    }
    s->frames += frames;
    if (s->frames >= rate) {
        if (s->total > 0.000002 * s->frames) {
            // Average the opening, then follow changes over roughly 20 s.
            double mix = s->seconds < 20 ? 1.0 / (s->seconds + 1) : 0.05;
            s->seconds++;
            for (int k = 0; k < 5; k++)
                s->average[k] += mix * (s->energy[k] / s->total - s->average[k]);
            s->spread += mix * (s->side / s->total - s->spread);
            if (s->seconds % 3 == 0) {
                // Keep a neutral zone. Tame dominant bands by up to 2 dB;
                // never boost a missing band or try to rebuild a codec cutoff.
                const double high[] = {0.32, 0.27, 0.22, 0.15, 0.065};
                const double low[] = {0.055, 0.045, 0.035, 0.023, 0.009};
                int steps[5];
                for (int k = 0; k < 5; k++, base >>= 5) {
                    double e = s->average[k];
                    int delta = e > high[k]*1.6 ? -4 : e > high[k]*1.25 ? -3 :
                                e > high[k] ? -2 : 0;
                    if (e < low[k] && e > low[k]*0.2)
                        delta = e < low[k]*0.55 ? 3 : 2;
                    steps[k] = (int)(base & 31) - 12 + delta;
                }
                int width = r ? (int)base * 2 : 100;
                if (s->spread > 0.32 && width >= 106) width -= 6;
                s->target = pack(steps, width);
            }
        }
        s->frames = 0;
        s->total = s->side = 0;
        memset(s->energy, 0, sizeof(s->energy));
    }
    return s->target;
}

static inline double filter(Bank *bank, int channel, double x) {
    for (int i = 0; i < bank->count; ++i) {
        x = tick(&bank->bands[i], channel, x);
    }
    return x;
}

typedef struct { double l, r; } Pair;
static inline Pair sample(Bank *bank, Pair input, bool stereo, double release) {
    if (bank->dry) return input;
    double l = filter(bank, 0, input.l);
    double r = stereo ? filter(bank, 1, input.r) : l;
    double mid = (l + r) * 0.5 * bank->gain;
    double side = (l - r) * 0.5 * bank->gain;
    if (bank->width > 1) {
        // Widen only the upper part of the difference signal. Keep the
        // original low end and leave the mono sum entirely untouched.
        bank->bassSide += bank->bassBlend * (side - bank->bassSide);
        side += (side - bank->bassSide) * (bank->width - 1);
    } else {
        side *= bank->width;
    }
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
    uint64_t word = atomic_load_explicit(&tone->requested, memory_order_relaxed);
    bool bypass = (word & BYPASS) != 0;
    word &= ~BYPASS;
    bool reset = discontinuity || tone->applied == UINT64_MAX || KinoToneChannels(tone) != channels;
    capture(&tone->clip, tone->rate, left, right, stride, frames, reset);
    uint32_t target = 0;
    if (word & ADAPTIVE) {
        if (reset || tone->spectrumBase != word) {
            resetSpectrum(&tone->spectrum, tone->rate);
            // Keep trim constant while the song analysis moves the bands.
            Bank base;
            configure(&base, tone->rate, (uint32_t)word, right != NULL, 1);
            tone->adaptiveGain = base.gain;
        }
        target = analyze(&tone->spectrum, (uint32_t)word, tone->rate, left, right, stride, frames);
    }
    tone->spectrumBase = word;
    atomic_store_explicit(&tone->analysis, target, memory_order_relaxed);
    if (target) word = ADAPTIVE | target;
    if (bypass) word = pack((int[5]){0}, 100);
    if (reset) {
        tone->remaining = 0;
        configure(&tone->banks[tone->active], tone->rate, word, right != NULL, tone->adaptiveGain);
        tone->applied = word;
        atomic_store_explicit(&tone->channels, channels, memory_order_relaxed);
    } else if (!tone->remaining && word != tone->applied) {
        // Fade between stable filters instead of interpolating their poles.
        tone->active ^= 1;
        configure(&tone->banks[tone->active], tone->rate, word, right != NULL, tone->adaptiveGain);
        tone->applied = word;
        tone->fadeLength = (int)(((word & ADAPTIVE) ? 0.25 : 0.025) * tone->rate);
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

// Approximate perceived level for short A/B comparisons: roll off sub-bass,
// emphasize content above 1.6 kHz. This is not a calibrated LUFS meter.
double KinoClipPower(const float *samples, int frames, int channels, double rate, double *peak) {
    if (!samples || frames <= 0 || channels < 1 || channels > 2 || rate < 8000 || !peak) return 0;
    double low[2] = {0}, mid[2] = {0}, sum = 0;
    double a = 1 - exp(-6.283185307179586 * 55 / rate);
    double b = 1 - exp(-6.283185307179586 * 1600 / rate);
    *peak = 0;
    for (int i = 0; i < frames; i++) {
        for (int k = 0; k < channels; k++) {
            double x = *samples++;
            *peak = fmax(*peak, fabs(x));
            low[k] += a * (x - low[k]);
            x -= low[k];
            mid[k] += b * (x - mid[k]);
            double y = x + 0.58 * (x - mid[k]);
            sum += y * y;
        }
    }
    return sum / (frames * channels);
}

void KinoClipEncode(const float *samples, int16_t *out, int frames, int channels, double rate, double gain) {
    for (int i = 0; i < frames; i++) {
        double fade = fmin(1, fmin(i, frames - 1 - i) / (0.015 * rate));
        for (int k = 0; k < channels; k++) {
            double x = *samples++ * gain * fade;
            *out++ = (int16_t)lrint(fmax(-0.98, fmin(x, 0.98)) * 32767);
        }
    }
}

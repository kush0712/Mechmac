#include "RealtimeAudioCore.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const float *samples;
    uint32_t frameCount;
    double cursor;
    double rateRatio;
    float leftGain;
    float rightGain;
    uint64_t startOrder;
    bool active;
} KCVoice;

typedef struct {
    float phase;
    float phaseInc;
    float amplitude;
    float decay;
    bool active;
} KCThumpVoice;

struct KCAudioMixer {
    double sampleRate;
    _Atomic float masterGain;
    _Atomic uint32_t ringHead;
    _Atomic uint32_t ringTail;
    KCTriggerEvent ring[KC_RING_CAPACITY];

    KCSampleBuffer bank[KC_MAX_BANK_SAMPLES];
    KCVoice voices[KC_MAX_VOICES];
    KCThumpVoice thump;
    uint64_t voiceSeq;
};

KCAudioMixer *kc_mixer_create(double sampleRate) {
    KCAudioMixer *m = (KCAudioMixer *)calloc(1, sizeof(KCAudioMixer));
    if (!m) return NULL;
    m->sampleRate = sampleRate > 0.0 ? sampleRate : 48000.0;
    atomic_init(&m->masterGain, 0.85f);
    atomic_init(&m->ringHead, 0);
    atomic_init(&m->ringTail, 0);
    return m;
}

void kc_mixer_destroy(KCAudioMixer *mixer) {
    if (!mixer) return;
    kc_mixer_clear_samples(mixer);
    free(mixer);
}

void kc_mixer_clear_samples(KCAudioMixer *mixer) {
    if (!mixer) return;
    for (int i = 0; i < KC_MAX_VOICES; i++) {
        mixer->voices[i].active = false;
        mixer->voices[i].samples = NULL;
    }
    mixer->thump.active = false;
    for (int i = 0; i < KC_MAX_BANK_SAMPLES; i++) {
        if (mixer->bank[i].samples) {
            free((void *)mixer->bank[i].samples);
            mixer->bank[i].samples = NULL;
            mixer->bank[i].frameCount = 0;
        }
    }
}

int kc_mixer_register_sample(KCAudioMixer *mixer, uint16_t index, const float *samples, uint32_t frameCount) {
    if (!mixer || index >= KC_MAX_BANK_SAMPLES || !samples || frameCount == 0) return -1;
    float *copy = (float *)malloc((size_t)frameCount * sizeof(float));
    if (!copy) return -1;
    memcpy(copy, samples, (size_t)frameCount * sizeof(float));

    if (mixer->bank[index].samples) {
        free((void *)mixer->bank[index].samples);
    }
    mixer->bank[index].samples = copy;
    mixer->bank[index].frameCount = frameCount;
    return 0;
}

void kc_mixer_set_master_gain(KCAudioMixer *mixer, float gain) {
    if (!mixer) return;
    if (gain < 0.0f) gain = 0.0f;
    if (gain > 2.0f) gain = 2.0f;
    atomic_store_explicit(&mixer->masterGain, gain, memory_order_relaxed);
}

bool kc_mixer_enqueue(KCAudioMixer *mixer, KCTriggerEvent event) {
    if (!mixer) return false;
    uint32_t head = atomic_load_explicit(&mixer->ringHead, memory_order_relaxed);
    uint32_t next = (head + 1) & (KC_RING_CAPACITY - 1);
    uint32_t tail = atomic_load_explicit(&mixer->ringTail, memory_order_acquire);
    if (next == tail) {
        return false; /* Queue full; drop rather than block input thread */
    }
    mixer->ring[head] = event;
    atomic_store_explicit(&mixer->ringHead, next, memory_order_release);
    return true;
}

static void kc_spawn_voice(KCAudioMixer *m, const KCTriggerEvent *ev) {
    if (ev->sampleIndex >= KC_MAX_BANK_SAMPLES) return;
    const KCSampleBuffer *buf = &m->bank[ev->sampleIndex];
    if (!buf->samples || buf->frameCount < 2) return;

    int slot = -1;
    uint64_t oldestOrder = UINT64_MAX;
    for (int i = 0; i < KC_MAX_VOICES; i++) {
        if (!m->voices[i].active) {
            slot = i;
            break;
        }
        if (m->voices[i].startOrder < oldestOrder) {
            oldestOrder = m->voices[i].startOrder;
            slot = i;
        }
    }
    if (slot < 0) return;

    float pan = ev->pan;
    if (pan < -1.0f) pan = -1.0f;
    if (pan > 1.0f) pan = 1.0f;
    /* Equal-power stereo pan law */
    float angle = (pan + 1.0f) * 0.78539816339f; /* [0, pi/2] */
    float gain = ev->gain;
    if (gain < 0.0f) gain = 0.0f;
    if (gain > 2.5f) gain = 2.5f;

    float ratio = ev->pitchRatio;
    if (ratio < 0.5f) ratio = 0.5f;
    if (ratio > 2.0f) ratio = 2.0f;

    KCVoice *v = &m->voices[slot];
    v->samples = buf->samples;
    v->frameCount = buf->frameCount;
    v->cursor = 0.0;
    v->rateRatio = (double)ratio;
    v->leftGain = gain * cosf(angle);
    v->rightGain = gain * sinf(angle);
    v->startOrder = ++m->voiceSeq;
    v->active = true;

    if (ev->thumpGain > 0.001f) {
        /* 82 Hz short damped chassis resonance pulse */
        m->thump.phase = 0.0f;
        m->thump.phaseInc = (float)(2.0 * M_PI * 82.0 / m->sampleRate);
        m->thump.amplitude = ev->thumpGain * 0.22f;
        m->thump.decay = expf((float)(-1.0 / (0.014 * m->sampleRate)));
        m->thump.active = true;
    }
}

void kc_mixer_render(KCAudioMixer *mixer, float *outLeft, float *outRight, uint32_t frameCount) {
    if (!mixer || !outLeft || !outRight || frameCount == 0) return;

    memset(outLeft, 0, (size_t)frameCount * sizeof(float));
    memset(outRight, 0, (size_t)frameCount * sizeof(float));

    uint32_t tail = atomic_load_explicit(&mixer->ringTail, memory_order_relaxed);
    uint32_t head = atomic_load_explicit(&mixer->ringHead, memory_order_acquire);
    while (tail != head) {
        KCTriggerEvent ev = mixer->ring[tail];
        tail = (tail + 1) & (KC_RING_CAPACITY - 1);
        kc_spawn_voice(mixer, &ev);
    }
    atomic_store_explicit(&mixer->ringTail, tail, memory_order_release);

    for (int i = 0; i < KC_MAX_VOICES; i++) {
        KCVoice *v = &mixer->voices[i];
        if (!v->active || !v->samples) continue;

        const float *src = v->samples;
        uint32_t maxIdx = v->frameCount - 1;
        double cursor = v->cursor;
        double inc = v->rateRatio;
        float lg = v->leftGain;
        float rg = v->rightGain;

        for (uint32_t f = 0; f < frameCount; f++) {
            uint32_t idx = (uint32_t)cursor;
            if (idx >= maxIdx) {
                v->active = false;
                break;
            }
            float frac = (float)(cursor - (double)idx);
            float s = src[idx] + frac * (src[idx + 1] - src[idx]);
            outLeft[f] += s * lg;
            outRight[f] += s * rg;
            cursor += inc;
        }
        v->cursor = cursor;
        if ((uint32_t)cursor >= maxIdx) {
            v->active = false;
        }
    }

    if (mixer->thump.active) {
        for (uint32_t f = 0; f < frameCount; f++) {
            float t = sinf(mixer->thump.phase) * mixer->thump.amplitude;
            outLeft[f] += t;
            outRight[f] += t;
            mixer->thump.phase += mixer->thump.phaseInc;
            mixer->thump.amplitude *= mixer->thump.decay;
            if (mixer->thump.amplitude < 0.0005f) {
                mixer->thump.active = false;
                break;
            }
        }
    }

    float master = atomic_load_explicit(&mixer->masterGain, memory_order_relaxed);
    for (uint32_t f = 0; f < frameCount; f++) {
        outLeft[f] = tanhf(outLeft[f] * master);
        outRight[f] = tanhf(outRight[f] * master);
    }
}

uint32_t kc_mixer_active_voices(const KCAudioMixer *mixer) {
    if (!mixer) return 0;
    uint32_t count = 0;
    for (int i = 0; i < KC_MAX_VOICES; i++) {
        if (mixer->voices[i].active) count++;
    }
    return count;
}

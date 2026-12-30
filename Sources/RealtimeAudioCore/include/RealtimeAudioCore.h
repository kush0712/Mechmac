#ifndef REALTIME_AUDIO_CORE_H
#define REALTIME_AUDIO_CORE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KC_MAX_VOICES 32
#define KC_RING_CAPACITY 256
#define KC_MAX_BANK_SAMPLES 256

typedef struct {
    const float *samples;
    uint32_t frameCount;
} KCSampleBuffer;

typedef struct {
    uint16_t sampleIndex;
    float gain;
    float pitchRatio;
    float pan;         /* -1.0 (left) to +1.0 (right) */
    float thumpGain;   /* 0.0 = off, >0 = sub-bass chassis impulse */
} KCTriggerEvent;

typedef struct KCAudioMixer KCAudioMixer;

KCAudioMixer *kc_mixer_create(double sampleRate);
void kc_mixer_destroy(KCAudioMixer *mixer);

/* Called from non-audio thread when loading/switching sound packs while audio is paused or swapped atomically */
void kc_mixer_clear_samples(KCAudioMixer *mixer);
int kc_mixer_register_sample(KCAudioMixer *mixer, uint16_t index, const float *samples, uint32_t frameCount);
void kc_mixer_set_master_gain(KCAudioMixer *mixer, float gain);

/* Lock-free SPSC push from input/event thread */
bool kc_mixer_enqueue(KCAudioMixer *mixer, KCTriggerEvent event);

/* Real-time safe render callback: zero locks, zero allocations */
void kc_mixer_render(KCAudioMixer *mixer, float *outLeft, float *outRight, uint32_t frameCount);

/* Telemetry for diagnostics/tests */
uint32_t kc_mixer_active_voices(const KCAudioMixer *mixer);

#ifdef __cplusplus
}
#endif

#endif

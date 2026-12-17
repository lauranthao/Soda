#include "HAoAudioDSP.h"

#include <stdatomic.h>
#include <string.h>

static _Atomic(uint32_t) revision = 0;
static _Atomic(uint32_t) gainBits[HAO_EQUALIZER_BAND_COUNT];
static _Atomic(uint32_t) preampBits;
static _Atomic(uint32_t) bypassedBits = 1;

static uint32_t bitsFromFloat(float value) {
    uint32_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static float floatFromBits(uint32_t bits) {
    float value = 0;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

uint32_t HAoEqualizerPublish(const float gains[HAO_EQUALIZER_BAND_COUNT],
                             float preampDB,
                             bool bypassed) {
    // Odd means a writer is in flight. Every field is atomic as well, so even
    // the bounded fallback in the reader remains data-race free.
    atomic_fetch_add_explicit(&revision, 1, memory_order_acq_rel);
    for (int index = 0; index < HAO_EQUALIZER_BAND_COUNT; index += 1) {
        atomic_store_explicit(&gainBits[index], bitsFromFloat(gains[index]),
                              memory_order_relaxed);
    }
    atomic_store_explicit(&preampBits, bitsFromFloat(preampDB), memory_order_relaxed);
    atomic_store_explicit(&bypassedBits, bypassed ? 1 : 0, memory_order_relaxed);
    return atomic_fetch_add_explicit(&revision, 1, memory_order_release) + 1;
}

uint32_t HAoEqualizerLoad(float gains[HAO_EQUALIZER_BAND_COUNT],
                          float *preampDB,
                          bool *bypassed) {
    uint32_t start = 0;
    uint32_t end = 0;
    for (int attempt = 0; attempt < 4; attempt += 1) {
        start = atomic_load_explicit(&revision, memory_order_acquire);
        if ((start & 1U) != 0) {
            continue;
        }
        for (int index = 0; index < HAO_EQUALIZER_BAND_COUNT; index += 1) {
            gains[index] = floatFromBits(
                atomic_load_explicit(&gainBits[index], memory_order_relaxed));
        }
        *preampDB = floatFromBits(atomic_load_explicit(&preampBits, memory_order_relaxed));
        *bypassed = atomic_load_explicit(&bypassedBits, memory_order_relaxed) != 0;
        end = atomic_load_explicit(&revision, memory_order_acquire);
        if (start == end && (end & 1U) == 0) {
            return end;
        }
    }

    // A UI gesture can publish repeatedly. Atomic fields make a mixed fallback
    // safe; the DSP's 80 ms glide makes it inaudible, and the next buffer will
    // pick up the settled revision.
    for (int index = 0; index < HAO_EQUALIZER_BAND_COUNT; index += 1) {
        gains[index] = floatFromBits(
            atomic_load_explicit(&gainBits[index], memory_order_relaxed));
    }
    *preampDB = floatFromBits(atomic_load_explicit(&preampBits, memory_order_relaxed));
    *bypassed = atomic_load_explicit(&bypassedBits, memory_order_relaxed) != 0;
    end = atomic_load_explicit(&revision, memory_order_acquire);
    return end & ~1U;
}

void HAoEqualizerReset(void) {
    float gains[HAO_EQUALIZER_BAND_COUNT] = {0};
    HAoEqualizerPublish(gains, 0, true);
}

static _Atomic(uint32_t) effectsRevision = 0;
static _Atomic(int32_t) spatialBits = 0;
static _Atomic(int32_t) reverbBits = 0;
static _Atomic(uint32_t) vocalLevelBits = 0x3F800000; /* 1.0f */
static _Atomic(int32_t) dynamicsBits = 0;

uint32_t HAoEffectsPublish(int spatial, int reverb, float vocalLevel, int dynamics) {
    atomic_fetch_add_explicit(&effectsRevision, 1, memory_order_acq_rel);
    atomic_store_explicit(&spatialBits, (int32_t)spatial, memory_order_relaxed);
    atomic_store_explicit(&reverbBits, (int32_t)reverb, memory_order_relaxed);
    atomic_store_explicit(&vocalLevelBits, bitsFromFloat(vocalLevel), memory_order_relaxed);
    atomic_store_explicit(&dynamicsBits, (int32_t)dynamics, memory_order_relaxed);
    return atomic_fetch_add_explicit(&effectsRevision, 1, memory_order_release) + 1;
}

uint32_t HAoEffectsLoad(int *spatial, int *reverb, float *vocalLevel, int *dynamics) {
    uint32_t start = 0;
    uint32_t end = 0;
    for (int attempt = 0; attempt < 4; attempt += 1) {
        start = atomic_load_explicit(&effectsRevision, memory_order_acquire);
        if ((start & 1U) != 0) {
            continue;
        }
        *spatial = (int)atomic_load_explicit(&spatialBits, memory_order_relaxed);
        *reverb = (int)atomic_load_explicit(&reverbBits, memory_order_relaxed);
        *vocalLevel = floatFromBits(atomic_load_explicit(&vocalLevelBits, memory_order_relaxed));
        *dynamics = (int)atomic_load_explicit(&dynamicsBits, memory_order_relaxed);
        end = atomic_load_explicit(&effectsRevision, memory_order_acquire);
        if (start == end && (end & 1U) == 0) {
            return end;
        }
    }

    // Same bounded fallback as the equalizer load: atomic fields make a
    // mixed read safe, and the next buffer picks up the settled revision.
    *spatial = (int)atomic_load_explicit(&spatialBits, memory_order_relaxed);
    *reverb = (int)atomic_load_explicit(&reverbBits, memory_order_relaxed);
    *vocalLevel = floatFromBits(atomic_load_explicit(&vocalLevelBits, memory_order_relaxed));
    *dynamics = (int)atomic_load_explicit(&dynamicsBits, memory_order_relaxed);
    end = atomic_load_explicit(&effectsRevision, memory_order_acquire);
    return end & ~1U;
}

void HAoEffectsReset(void) {
    HAoEffectsPublish(0, 0, 1.0f, 0);
}

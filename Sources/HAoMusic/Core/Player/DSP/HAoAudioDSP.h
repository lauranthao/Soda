#ifndef HAO_AUDIO_DSP_H
#define HAO_AUDIO_DSP_H

#include <stdbool.h>
#include <stdint.h>

#define HAO_EQUALIZER_BAND_COUNT 10

/// Publishes one complete equalizer target from the UI thread.
/// Returns the new even revision number.
uint32_t HAoEqualizerPublish(const float gains[HAO_EQUALIZER_BAND_COUNT],
                             float preampDB,
                             bool bypassed);

/// Loads a coherent target on the real-time audio thread without locking.
/// Returns the even revision that was read.
uint32_t HAoEqualizerLoad(float gains[HAO_EQUALIZER_BAND_COUNT],
                          float *preampDB,
                          bool *bypassed);

/// Restores the process-global store to transparent defaults. Intended for tests.
void HAoEqualizerReset(void);

/// Sound-effects parameters, published as one block from the UI thread
/// and read lock-free from the real-time tap. Same revision-lock
/// protocol as the equalizer store; a separate store so an effects
/// publish never disturbs the EQ target. Values are the C integers
/// of SpatialEffect / ReverbScene / DynamicsMode (0 = off).
/// `vocalLevel` is the lead-vocal level: 1 = original vocal,
/// 0 = accompaniment only.
uint32_t HAoEffectsPublish(int spatial, int reverb, float vocalLevel, int dynamics);

/// Loads a coherent effects block on the real-time audio thread.
/// Returns the even revision that was read.
uint32_t HAoEffectsLoad(int *spatial, int *reverb, float *vocalLevel, int *dynamics);

/// Restores the effects store to all-off. Intended for tests.
void HAoEffectsReset(void);

#endif

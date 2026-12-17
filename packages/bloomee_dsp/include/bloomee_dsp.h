#ifndef BLOOMEE_DSP_H
#define BLOOMEE_DSP_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct BloomeeDsp BloomeeDsp;

enum { BLOOMEE_DSP_OFF = 0, BLOOMEE_DSP_WIDE = 1, BLOOMEE_DSP_HEADPHONES = 2 };

uint32_t bloomee_dsp_abi_version(void);
/* One instance per stereo stream. Returns NULL outside 8000..192000 Hz. */
BloomeeDsp *bloomee_dsp_create(uint32_t sample_rate);
void bloomee_dsp_destroy(BloomeeDsp *dsp);

/* Calls on a live instance must not overlap, including destroy. Apply settings
 * between blocks. Mix, room and strength are normalized to [0, 1]; surround
 * is one of the constants above. Returns 0 or -1. Invalid settings leave the
 * previous settings intact. */
int32_t bloomee_dsp_configure(BloomeeDsp *dsp, float mix, float room,
                              uint32_t surround, float strength);
/* Interleaved finite float PCM: L,R,L,R,... in [-1, 1]. No allocation.
 * 'frames' counts stereo frames, not floats. The buffer is modified in place. */
int32_t bloomee_dsp_process(BloomeeDsp *dsp, float *pcm, size_t frames);
/* Clear delay lines on seek or track change without changing the settings. */
int32_t bloomee_dsp_reset(BloomeeDsp *dsp);

#ifdef __cplusplus
}
#endif

#endif

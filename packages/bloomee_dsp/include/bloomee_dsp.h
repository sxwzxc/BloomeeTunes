#ifndef BLOOMEE_DSP_H
#define BLOOMEE_DSP_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct BloomeeDsp BloomeeDsp;

enum { BLOOMEE_DSP_OFF = 0, BLOOMEE_DSP_WIDE = 1, BLOOMEE_DSP_HEADPHONES = 2 };
enum { BLOOMEE_DSP_ROOM_CUSTOM = 19 };
enum {
    BLOOMEE_DSP_CROSSFEED_OFF = 0,
    BLOOMEE_DSP_CROSSFEED_BS2B_WEAK = 1,
    BLOOMEE_DSP_CROSSFEED_BS2B_STRONG = 2,
};

typedef struct {
    uint32_t preset; /* JamesDSP preset 0..18, or custom (19). */
    float mix;
    float room;
    uint32_t surround;
    float strength;
    float bass_db; /* 0 (off) to 15 dB. */
    float compression;
    uint32_t response_ms; /* 60..300 ms. */
} BloomeeDspSettingsV2;

typedef struct {
    BloomeeDspSettingsV2 base;
    float width; /* 0.30..0.75; 0.50 is neutral. */
    uint32_t crossfeed; /* One of the crossfeed constants above. */
    float differential; /* Reserved for ABI compatibility; ignored. */
} BloomeeDspSettingsV3;

uint32_t bloomee_dsp_abi_version(void);
uint32_t bloomee_dsp_viper_version(void);
/* One instance per stereo stream. Returns NULL outside 8000..192000 Hz. */
BloomeeDsp *bloomee_dsp_create(uint32_t sample_rate);
void bloomee_dsp_destroy(BloomeeDsp *dsp);

/* Calls on a live instance must not overlap, including destroy. Apply settings
 * between blocks. Mix, room and strength are normalized to [0, 1]; surround
 * is one of the constants above. Returns 0 or -1. Invalid settings leave the
 * previous settings intact. */
int32_t bloomee_dsp_configure(BloomeeDsp *dsp, float mix, float room,
                              uint32_t surround, float strength);
/* V2 adds preset selection and dynamics. Compression is normalized to [0, 1]. */
int32_t bloomee_dsp_configure_v2(BloomeeDsp *dsp, const BloomeeDspSettingsV2 *settings);
/* V3 adds independently selectable soundstage width and crossfeed. */
int32_t bloomee_dsp_configure_v3(BloomeeDsp *dsp, const BloomeeDspSettingsV3 *settings);
/* V4 also accepts optional NUL-terminated ViPER rows: id/value/value;id/value.
 * A NULL or empty string leaves all ViPER stages off. See the crate's README. */
int32_t bloomee_dsp_configure_v4(BloomeeDsp *dsp, const BloomeeDspSettingsV3 *settings,
                               const char *viper);
/* Ordered catalog stages: library.id=value/value;library.id=. An empty value
 * list selects the upstream defaults. Invalid input leaves the rack unchanged. */
int32_t bloomee_dsp_configure_catalog(BloomeeDsp *dsp, const char *settings);
/* Interleaved finite float PCM: L,R,L,R,... in [-1, 1]. No allocation.
 * 'frames' counts stereo frames, not floats. The buffer is modified in place. */
int32_t bloomee_dsp_process(BloomeeDsp *dsp, float *pcm, size_t frames);
/* Clear delay lines on seek or track change without changing the settings. */
int32_t bloomee_dsp_reset(BloomeeDsp *dsp);

/* Independent output tap. Serialize calls per instance. Create (8000..384000 Hz)
 * and snapshot outside the audio path. Push only copies read-only stereo PCM. */
typedef struct BloomeeSpectrum BloomeeSpectrum;
enum { BLOOMEE_SPECTRUM_BYTES = 176 };
BloomeeSpectrum *bloomee_spectrum_create(uint32_t sample_rate);
void bloomee_spectrum_destroy(BloomeeSpectrum *tap);
void bloomee_spectrum_reset(BloomeeSpectrum *tap);
void bloomee_spectrum_push(BloomeeSpectrum *tap, const float *pcm, size_t frames);
/* Delay counts output frames. Writes 48 bands and 128 waveform bytes, returning
 * 1 on success or 0 without writing if the requested audio is unavailable. */
int32_t bloomee_spectrum_snapshot(BloomeeSpectrum *tap, size_t delay_frames,
                                  uint8_t *out, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif

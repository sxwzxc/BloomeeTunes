/* SPDX-License-Identifier: GPL-2.0-only */

#include <math.h>
#include <string.h>

#include "config.h"
#include "audio/filter/bloomee_dsp.h"
#include "audio/chmap.h"
#include "audio/format.h"
#include "audio/out/ao.h"
#include "options/m_property.h"
#include "osdep/timer.h"
#include "core.h"

// Owned by this deck's ao_chain. Both property access and ao_process run
// under mpv's player-core serialization, never on the device callback.
struct bloomee_tap {
    BloomeeSpectrum *analyzer;
    int rate;
    double end_pts;
    double next_update;
    bool ready;
    uint8_t frame[BLOOMEE_SPECTRUM_BYTES];
};

static void destroy_tap(void *ptr)
{
    struct bloomee_tap *tap = ptr;
    bloomee_spectrum_destroy(tap->analyzer);
}

void mp_bloomee_tap_reset(struct ao_chain *chain)
{
    struct bloomee_tap *tap = chain->spectrum;
    if (tap) {
        bloomee_spectrum_reset(tap->analyzer);
        tap->end_pts = MP_NOPTS_VALUE;
        tap->ready = false;
        tap->next_update = 0;
    }
}

// Read the native PCM format without negotiating a converter in the graph.
static float pcm_sample(const uint8_t *src, int format)
{
    int16_t s16;
    int32_t s32;
    int64_t s64;
    float f;
    double d;
    switch (format) {
    case AF_FORMAT_U8:     return (*src - 128) / 128.f;
    case AF_FORMAT_S16:    memcpy(&s16, src, sizeof(s16)); return s16 / 0x1p15f;
    case AF_FORMAT_S32:    memcpy(&s32, src, sizeof(s32)); return s32 / 0x1p31f;
    case AF_FORMAT_S64:    memcpy(&s64, src, sizeof(s64)); return s64 / 0x1p63f;
    case AF_FORMAT_FLOAT:  memcpy(&f, src, sizeof(f));     return f;
    case AF_FORMAT_DOUBLE: memcpy(&d, src, sizeof(d));     return d;
    default: return 0;
    }
}

void mp_bloomee_tap_capture(struct ao_chain *chain, struct mp_aframe *af)
{
    struct MPContext *mpctx = chain->mpctx;
    if (!mpctx->spectrum_deadline)
        return;
    if (mp_time_sec() >= mpctx->spectrum_deadline) {
        // No history can span a missed write. A paused/preloaded deck that
        // hasn't written anything, however, can still use its queued samples.
        mpctx->spectrum_deadline = 0;
        TA_FREEP(&chain->spectrum);
        return;
    }
    struct bloomee_tap *tap = chain->spectrum;
    if (!tap) {
        chain->spectrum = tap = talloc_zero(chain, struct bloomee_tap);
        talloc_set_destructor(tap, destroy_tap);
        tap->end_pts = MP_NOPTS_VALUE;
        tap->rate = mp_aframe_get_rate(af);
        if (af_fmt_is_pcm(mp_aframe_get_format(af)))
            tap->analyzer = bloomee_spectrum_create(tap->rate);
    }
    if (!tap->analyzer)
        return;

    uint8_t **planes = mp_aframe_get_data_ro(af);
    int channels = mp_aframe_get_channels(af);
    int format = mp_aframe_get_format(af);
    bool planar = af_fmt_is_planar(format);
    if (!planes || !planes[0] || channels < 1 || (planar && channels > 1 && !planes[1]) ||
        mp_aframe_get_rate(af) != tap->rate || !af_fmt_is_pcm(format)) {
        mp_bloomee_tap_reset(chain);
        return;
    }
    double pts = mp_aframe_get_pts(af);
    if (pts != MP_NOPTS_VALUE && tap->end_pts != MP_NOPTS_VALUE &&
        fabs(pts - tap->end_pts) > 0.05)
        mp_bloomee_tap_reset(chain);
    tap->end_pts = chain->last_out_pts;

    int count = mp_aframe_get_size(af);
    if (format == AF_FORMAT_FLOAT && channels == 2) {
        bloomee_spectrum_push(tap->analyzer, (const float *)planes[0], count);
        return;
    }

    // The downmix belongs only to the meter. Include the center and LFE even
    // when the output device accepts the original surround layout unchanged.
    struct mp_chmap map;
    if (channels > MP_NUM_CHANNELS || !mp_aframe_get_chmap(af, &map)) {
        mp_bloomee_tap_reset(chain);
        return;
    }
    const uint8_t *sources[MP_NUM_CHANNELS];
    float weights[MP_NUM_CHANNELS][2] = {0};
    for (int ch = 0; ch < channels; ch++) {
        sources[ch] = planar ? planes[ch] : planes[0] + ch * af_fmt_to_bytes(format);
        if (!sources[ch]) {
            mp_bloomee_tap_reset(chain);
            return;
        }
        if (channels == 1) {
            weights[ch][0] = weights[ch][1] = 1;
        } else if (channels == 2 || map.speaker[ch] == MP_SP(NA)) {
            weights[ch][ch % 2] = 1;
        } else {
            switch (map.speaker[ch]) {
            case MP_SP(FL): weights[ch][0] = 1; break;
            case MP_SP(FR): weights[ch][1] = 1; break;
            case MP_SP(BL): case MP_SP(SL): case MP_SP(FLC):
            case MP_SP(TFL): case MP_SP(TBL): case MP_SP(WL):
                weights[ch][0] = 0.7071f; break;
            case MP_SP(BR): case MP_SP(SR): case MP_SP(FRC):
            case MP_SP(TFR): case MP_SP(TBR): case MP_SP(WR):
                weights[ch][1] = 0.7071f; break;
            default:
                weights[ch][0] = weights[ch][1] = map.speaker[ch] == MP_SP(FC) ? 0.7071f : 0.5f;
            }
        }
    }
    size_t stride = mp_aframe_get_sstride(af);
    int packed = af_fmt_from_planar(format);
    float pcm[256 * 2];
    for (int offset = 0; offset < count; ) {
        int n = MPMIN(256, count - offset);
        for (int i = 0; i < n; i++) {
            size_t pos = (offset + i) * stride;
            float left = 0, right = 0;
            for (int ch = 0; ch < channels; ch++) {
                float sample = pcm_sample(sources[ch] + pos, packed);
                left += weights[ch][0] * sample;
                right += weights[ch][1] * sample;
            }
            pcm[2 * i] = left;
            pcm[2 * i + 1] = right;
        }
        bloomee_spectrum_push(tap->analyzer, pcm, n);
        offset += n;
    }
}

static bool audible(struct MPContext *mpctx)
{
    return !mpctx->stop_play && mpctx->playback_initialized &&
           mpctx->audio_status >= STATUS_PLAYING && mpctx->audio_status < STATUS_EOF &&
           !get_internal_paused(mpctx) && mpctx->opts->softvol_mute != 1 &&
           mpctx->opts->softvol_volume > 0;
}

// Synchronous property getters can execute on the Flutter thread. Only mpv's
// player core may plan the FFT, query the audio driver and produce snapshots.
void mp_bloomee_tap_update(struct MPContext *mpctx)
{
    struct ao_chain *chain = mpctx->ao_chain;
    if (!chain || !chain->ao || !chain->spectrum)
        return;
    struct bloomee_tap *tap = chain->spectrum;
    double now = mp_time_sec();
    if (now >= mpctx->spectrum_deadline || !audible(mpctx)) {
        tap->ready = false;
        return;
    }
    if (!tap->analyzer)
        return;
    if (now >= tap->next_update) {
        tap->next_update = now + 0.025;
        // Delay is in output samples, independent of playback speed.
        double delay = ao_get_delay(chain->ao) * tap->rate;
        tap->ready = ao_is_playing(chain->ao) && delay >= 0 && delay <= INT32_MAX &&
            bloomee_spectrum_snapshot(tap->analyzer, (size_t)(delay + 0.5),
                                      tap->frame, sizeof(tap->frame));
    }
    mp_set_timeout(mpctx, tap->next_update - now);
}

int mp_property_bloomee_spectrum(void *ctx, struct m_property *prop,
                                 int action, void *arg)
{
    struct MPContext *mpctx = ctx;
    struct ao_chain *chain = mpctx->ao_chain;
    if (action != M_PROPERTY_GET)
        return m_property_strdup_ro(action, arg, "v1");
    // The lease belongs to the deck so it can be requested *before* loadfile.
    // Never return data before that deck is actually audible.
    double now = mp_time_sec();
    bool expired = now >= mpctx->spectrum_deadline;
    mpctx->spectrum_deadline = now + 0.75;
    if (expired) {
        if (chain && chain->spectrum)
            chain->spectrum->ready = false;
        mp_wakeup_core(mpctx);
    }
    struct bloomee_tap *tap = chain ? chain->spectrum : NULL;
    if (!tap || !tap->ready || !chain->ao || !audible(mpctx))
        return m_property_strdup_ro(action, arg, "v1");

    static const char hex[] = "0123456789abcdef";
    char result[4 + 2 * sizeof(tap->frame)] = "v1:";
    for (size_t i = 0; i < sizeof(tap->frame); i++) {
        result[3 + i * 2] = hex[tap->frame[i] >> 4];
        result[4 + i * 2] = hex[tap->frame[i] & 15];
    }
    return m_property_strdup_ro(action, arg, result);
}

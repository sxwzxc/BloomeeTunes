#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "audio/aframe.h"
#include "audio/chmap.h"
#include "audio/format.h"
#include "common/msg.h"
#include "filters/f_autoconvert.h"
#include "filters/f_utils.h"
#include "filters/filter_internal.h"
#include "filters/user_filters.h"
#include "options/m_option.h"
#include "phonon.h"

#define BLOCK_SIZE 256
#define MAX_POINTS 12
#define DEG_TO_RAD 0.01745329251994329577f
#define OUTPUT_CEILING 0.98f

struct position {
    float azimuth;
    float elevation;
};

struct steam_options {
    int period;
    char *points;
    bool preview;
};

struct priv {
    struct mp_pin *input;
    struct steam_options *options;
    IPLContext context;
    IPLHRTF hrtf;
    IPLBinauralEffect effect;
    struct position points[MAX_POINTS];
    int count;
    int rate;
    int phase;
    float output_gain;
    float release_step;
    float mono[BLOCK_SIZE];
    float left[BLOCK_SIZE];
    float right[BLOCK_SIZE];
};

static const char *parse_point(const char *text, struct position *point)
{
    char *slash, *end;
    long az = strtol(text, &slash, 10);
    if (slash == text || *slash != '/' || az < -180 || az > 180)
        return NULL;
    long el = strtol(slash + 1, &end, 10);
    if (end == slash + 1 || el < -90 || el > 90)
        return NULL;
    *point = (struct position){az, el};
    return end;
}

static bool parse_points(struct priv *p, const char *text)
{
    if (!text)
        return false;
    while (p->count < MAX_POINTS) {
        const char *end = parse_point(text, &p->points[p->count]);
        if (!end)
            return false;
        p->count++;
        if (*end == '\0')
            return true;
        if (*end != ';' || !end[1])
            return false;
        text = end + 1;
    }
    return false;
}

static bool command(struct mp_filter *filter, struct mp_filter_command *cmd)
{
    struct priv *p = filter->priv;
    if (cmd->type != MP_FILTER_COMMAND_TEXT || !p->options->preview ||
        p->count != 1 || !cmd->cmd || strcmp(cmd->cmd, "point") || !cmd->arg)
        return false;

    struct position point;
    const char *end = parse_point(cmd->arg, &point);
    if (!end || *end)
        return false;
    p->points[0] = point;
    return true;
}

static IPLVector3 direction(const struct priv *p, int frames)
{
    struct position from = p->points[0];
    if (p->count > 1) {
        int cycle = p->rate * p->options->period;
        double segment = ((p->phase + frames / 2) % cycle) *
                         (double)p->count / cycle;
        int index = (int)segment;
        float t = segment - index;
        from = p->points[index];
        struct position to = p->points[(index + 1) % p->count];
        float turn = to.azimuth - from.azimuth;
        if (turn > 180)
            turn -= 360;
        if (turn < -180)
            turn += 360;
        from.azimuth += turn * t;
        from.elevation += (to.elevation - from.elevation) * t;
    }
    float az = from.azimuth * DEG_TO_RAD;
    float el = from.elevation * DEG_TO_RAD;
    float horizontal = cosf(el);
    // Steam Audio is right handed: right is +X, up is +Y, ahead is -Z.
    return (IPLVector3){sinf(az) * horizontal, sinf(el), -cosf(az) * horizontal};
}

static void release_effect(struct priv *p)
{
    if (p->effect)
        iplBinauralEffectRelease(&p->effect);
    if (p->hrtf)
        iplHRTFRelease(&p->hrtf);
}

static void reset(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    p->phase = 0;
    p->output_gain = 1;
    if (p->effect)
        iplBinauralEffectReset(p->effect);
}

static void destroy(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    release_effect(p);
    if (p->context)
        iplContextRelease(&p->context);
}

static void update_rate(struct mp_filter *filter, int rate)
{
    struct priv *p = filter->priv;
    if (rate == p->rate)
        return;

    release_effect(p);
    p->rate = rate;
    p->phase = 0;
    p->output_gain = 1;
    p->release_step = 1.0f - expf(-1.0f / (0.06f * rate));
    IPLAudioSettings audio = {.samplingRate = rate, .frameSize = BLOCK_SIZE};
    IPLHRTFSettings hrtf = {.type = IPL_HRTFTYPE_DEFAULT, .volume = 1};
    if (iplHRTFCreate(p->context, &audio, &hrtf, &p->hrtf) == IPL_STATUS_SUCCESS) {
        IPLBinauralEffectSettings binaural = {.hrtf = p->hrtf};
        if (iplBinauralEffectCreate(p->context, &audio, &binaural,
                                   &p->effect) == IPL_STATUS_SUCCESS)
            return;
    }
    MP_WARN(filter, "Could not initialise Steam Audio at %d Hz; bypassing.\n", rate);
    release_effect(p);
}

static void spatialize(struct priv *p, float *pcm, int frames)
{
    for (int i = 0; i < frames; i++) {
        float mono = 0.5f * pcm[2 * i] + 0.5f * pcm[2 * i + 1];
        p->mono[i] = isfinite(mono) ? mono * 0.70710678f : 0;
    }
    // Pad the last SDK block without adding samples to the playback timeline.
    memset(p->mono + frames, 0, (BLOCK_SIZE - frames) * sizeof(float));
    float *in_channels[] = {p->mono};
    float *out_channels[] = {p->left, p->right};
    IPLAudioBuffer in = {.numChannels = 1, .numSamples = BLOCK_SIZE, .data = in_channels};
    IPLAudioBuffer out = {.numChannels = 2, .numSamples = BLOCK_SIZE, .data = out_channels};
    // Steam Audio 4.8.1's NEON phase wrapping is broken for bilinear HRTFs (#590).
#if defined(__arm__) || defined(__aarch64__)
    const IPLHRTFInterpolation interpolation = IPL_HRTFINTERPOLATION_NEAREST;
#else
    const IPLHRTFInterpolation interpolation = IPL_HRTFINTERPOLATION_BILINEAR;
#endif
    IPLBinauralEffectParams settings = {
        .direction = direction(p, frames),
        .interpolation = interpolation,
        .spatialBlend = 1,
        .hrtf = p->hrtf,
    };
    iplBinauralEffectApply(p->effect, &settings, &in, &out);
    // Keep both ears at the same gain when a directional filter boosts peaks.
    for (int i = 0; i < frames; i++) {
        float left = isfinite(p->left[i]) ? p->left[i] : 0;
        float right = isfinite(p->right[i]) ? p->right[i] : 0;
        float peak = fmaxf(fabsf(left), fabsf(right));
        p->output_gain += (1 - p->output_gain) * p->release_step;
        if (peak * p->output_gain > OUTPUT_CEILING)
            p->output_gain = OUTPUT_CEILING / peak;
        pcm[2 * i] = left * p->output_gain;
        pcm[2 * i + 1] = right * p->output_gain;
    }
    p->phase = (p->phase + frames) % (p->rate * p->options->period);
}

static void process(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    struct mp_pin *output = filter->ppins[1];
    if (!mp_pin_can_transfer_data(output, p->input))
        return;

    struct mp_frame frame = mp_pin_out_read(p->input);
    if (frame.type == MP_FRAME_AUDIO) {
        struct mp_aframe *audio = frame.data;
        int frames = mp_aframe_get_size(audio);
        if (frames > 0 && frames <= BLOCK_SIZE &&
            mp_aframe_get_format(audio) == AF_FORMAT_FLOAT &&
            mp_aframe_get_channels(audio) == 2) {
            update_rate(filter, mp_aframe_get_rate(audio));
            if (p->effect) {
                uint8_t **planes = mp_aframe_get_data_rw(audio);
                if (planes)
                    spatialize(p, (float *)planes[0], frames);
            }
        }
    } else if (frame.type == MP_FRAME_EOF) {
        reset(filter);
    }
    mp_pin_in_write(output, frame);
}

static const struct mp_filter_info info = {
    .name = "bloomee-steam-audio",
    .priv_size = sizeof(struct priv),
    .process = process,
    .command = command,
    .reset = reset,
    .destroy = destroy,
};

static struct mp_filter *create(struct mp_filter *parent, void *options)
{
    struct mp_filter *filter = mp_filter_create(parent, &info);
    if (!filter) {
        talloc_free(options);
        return NULL;
    }

    struct priv *p = filter->priv;
    p->options = talloc_steal(filter, options);
    if (!parse_points(p, p->options->points) ||
        (p->options->preview && p->count != 1)) {
        MP_ERR(filter, "Invalid Steam Audio position sequence.\n");
        talloc_free(filter);
        return NULL;
    }
    IPLContextSettings context = {.version = STEAMAUDIO_VERSION};
    if (iplContextCreate(&context, &p->context) != IPL_STATUS_SUCCESS) {
        MP_ERR(filter, "Could not create a Steam Audio context.\n");
        talloc_free(filter);
        return NULL;
    }

    mp_filter_add_pin(filter, MP_PIN_IN, "in");
    mp_filter_add_pin(filter, MP_PIN_OUT, "out");
    struct mp_autoconvert *convert = mp_autoconvert_create(filter);
    struct mp_filter *repack = mp_fixed_aframe_size_create(filter, BLOCK_SIZE, false);
    if (!convert || !repack) {
        talloc_free(filter);
        return NULL;
    }

    struct mp_chmap stereo = MP_CHMAP_INIT_STEREO;
    mp_autoconvert_add_chmap(convert, &stereo);
    mp_autoconvert_add_afmt(convert, AF_FORMAT_FLOAT);
    mp_autoconvert_add_srate(convert, 48000);
    mp_autoconvert_add_srate(convert, 44100);
    mp_autoconvert_add_srate(convert, 24000);
    mp_pin_connect(convert->f->pins[0], filter->ppins[0]);
    mp_pin_connect(repack->pins[0], convert->f->pins[1]);
    p->input = repack->pins[1];
    return filter;
}

#define OPT_BASE_STRUCT struct steam_options

const struct mp_user_filter_entry af_bloomee_steam_audio = {
    .create = create,
    .desc = {
        .name = "bloomee-steam-audio",
        .description = "Steam Audio binaural point source",
        .priv_size = sizeof(struct steam_options),
        .priv_defaults = &(const struct steam_options){
            .period = 8, .points = "0/0;90/0;180/0;-90/0",
        },
        .options = (const struct m_option[]){
            {"period", OPT_INT(period), M_RANGE(3, 30)},
            {"points", OPT_STRING(points)},
            {"preview", OPT_BOOL(preview)},
            {0},
        },
    },
};

#include <math.h>
#include <stdint.h>
#include <stdio.h>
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
#include "osdep/io.h"
#include "osdep/threads.h"
#include "phonon.h"

#define BLOCK_SIZE 256
#define MAX_POINTS 12
#define AMBISONIC_ORDER 3
#define FIELD_CHANNELS ((AMBISONIC_ORDER + 1) * (AMBISONIC_ORDER + 1))
#define PREVIEW_RAMP_MS 80
#define DEG_TO_RAD 0.01745329251994329577f
#define OUTPUT_CEILING 0.98f
#define SPATIAL_MAKEUP 1.15f
#define MIN_DISTANCE_CM 25
#define MAX_DISTANCE_CM 4000
#define MAX_SOFA_BYTES (32 * 1024 * 1024)

struct position {
    float azimuth;
    float elevation;
    float distance;
};

struct steam_options {
    int period;
    char *points;
    bool preview;
    int distance_cm;
    bool distance_attenuation;
    int reference_cm;
    int air_absorption;
    int spread;
    int mix;
    int gain_db;
    int order;
    int stereo_angle;
    char *sofa_file;
};

struct priv {
    struct mp_pin *input;
    struct steam_options *options;
    IPLContext context;
    IPLHRTF hrtf;
    IPLBinauralEffect effect;
    IPLAmbisonicsBinauralEffect decoder;
    IPLDirectEffect direct;
    struct position points[MAX_POINTS];
    struct position preview;
    int preview_remaining;
    int count;
    int rate;
    int phase;
    float output_gain;
    float release_step;
    float downmix_gain;
    float shelf_pole;
    float shelf_state[2];
    float wet_mix;
    float wet_gain;
    float stereo_sin;
    float stereo_cos;
    float spread_weights[AMBISONIC_ORDER + 1];
    float sources[2][BLOCK_SIZE];
    float weights[2][FIELD_CHANNELS];
    float field[FIELD_CHANNELS][BLOCK_SIZE];
    float wet[2][BLOCK_SIZE];
};

static const char *parse_point(const char *text, int distance_cm, struct position *point)
{
    char *slash, *end;
    long az = strtol(text, &slash, 10);
    if (slash == text || *slash != '/' || az < -180 || az > 180)
        return NULL;
    long el = strtol(slash + 1, &end, 10);
    if (end == slash + 1 || el < -90 || el > 90)
        return NULL;
    if (*end == '/') {
        const char *start = end + 1;
        long distance = strtol(start, &end, 10);
        if (end == start || distance < MIN_DISTANCE_CM || distance > MAX_DISTANCE_CM)
            return NULL;
        distance_cm = distance;
    }
    *point = (struct position){az, el, distance_cm / 100.0f};
    return end;
}

static bool parse_points(struct priv *p, const char *text)
{
    if (!text)
        return false;
    while (p->count < MAX_POINTS) {
        const char *end = parse_point(text, p->options->distance_cm, &p->points[p->count]);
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
    const char *end = parse_point(cmd->arg, p->options->distance_cm, &point);
    if (!end || *end)
        return false;
    struct position previous = p->points[0];
    if (point.azimuth != previous.azimuth || point.elevation != previous.elevation ||
        point.distance != previous.distance) {
        p->points[0] = point;
        p->preview_remaining = p->rate * PREVIEW_RAMP_MS / 1000;
    }
    return true;
}

static float short_turn(float delta)
{
    if (delta > 180)
        return delta - 360;
    if (delta < -180)
        return delta + 360;
    return delta;
}

// Monotone Hermite tangents: keep a uniform orbit uniform, come to rest at
// reversals and never overshoot an elevation or a deliberately repeated point.
static float tangent(float a, float b)
{
    return a * b > 0 ? 2 * a * b / (a + b) : 0;
}

static float travel(float before, float delta, float after, float t)
{
    float start = tangent(before, delta);
    float end = tangent(delta, after);
    return t * (delta + (1 - t) * ((1 - t) * (start - delta) - t * (end - delta)));
}

static struct position advance_position(struct priv *p, int frames)
{
    if (p->count == 1) {
        struct position target = p->points[0];
        if (p->preview_remaining <= frames) {
            p->preview_remaining = 0;
            p->preview = target;
            return target;
        }
        float t = (float)frames / p->preview_remaining;
        p->preview_remaining -= frames;
        float turn = short_turn(target.azimuth - p->preview.azimuth);
        p->preview.azimuth = short_turn(p->preview.azimuth + turn * t);
        p->preview.elevation += (target.elevation - p->preview.elevation) * t;
        p->preview.distance += (target.distance - p->preview.distance) * t;
        return p->preview;
    }

    int cycle = p->rate * p->options->period;
    p->phase = (p->phase + frames) % cycle;
    double segment = p->phase * (double)p->count / cycle;
    int i = (int)segment;
    float t = segment - i;
    struct position a = p->points[(i + p->count - 1) % p->count];
    struct position b = p->points[i];
    struct position c = p->points[(i + 1) % p->count];
    struct position d = p->points[(i + 2) % p->count];
    return (struct position){
        b.azimuth + travel(short_turn(b.azimuth - a.azimuth),
                           short_turn(c.azimuth - b.azimuth),
                           short_turn(d.azimuth - c.azimuth), t),
        b.elevation + travel(b.elevation - a.elevation, c.elevation - b.elevation,
                             d.elevation - c.elevation, t),
        b.distance + travel(b.distance - a.distance, c.distance - b.distance,
                             d.distance - c.distance, t),
    };
}

static IPLVector3 direction(struct position point)
{
    float az = point.azimuth * DEG_TO_RAD;
    float el = point.elevation * DEG_TO_RAD;
    float horizontal = cosf(el);
    // Steam Audio is right handed: right is +X, up is +Y, ahead is -Z.
    return (IPLVector3){sinf(az) * horizontal, sinf(el), -cosf(az) * horizontal};
}

// Real orthonormal spherical harmonics in Steam Audio's ACN order. The 4.8.1
// encoder uses a constant blend per channel, not a ramp over the input samples.
static void field_weights(struct priv *p, IPLVector3 dir, float w[FIELD_CHANNELS])
{
    float x = -dir.z, y = -dir.x, z = dir.y; // forward, left, up
    float xx = x * x, yy = y * y, zz = z * z;
    w[0] = 0.28209479f;
    w[1] = 0.48860251f * y;
    w[2] = 0.48860251f * z;
    w[3] = 0.48860251f * x;
    w[4] = 1.09254843f * x * y;
    w[5] = 1.09254843f * y * z;
    w[6] = 0.31539157f * (3 * zz - 1);
    w[7] = 1.09254843f * x * z;
    w[8] = 0.54627422f * (xx - yy);
    w[9] = 0.59004359f * y * (3 * xx - yy);
    w[10] = 2.89061144f * x * y * z;
    w[11] = 0.45704580f * y * (5 * zz - 1);
    w[12] = 0.37317633f * z * (5 * zz - 3);
    w[13] = 0.45704580f * x * (5 * zz - 1);
    w[14] = 1.44530572f * z * (xx - yy);
    w[15] = 0.59004359f * x * (xx - 3 * yy);

    if (p->options->spread) {
        for (int order = 1; order <= p->options->order; order++) {
            for (int ch = order * order; ch < (order + 1) * (order + 1); ch++)
                w[ch] *= p->spread_weights[order];
        }
    }
}

static int source_count(struct priv *p)
{
    return p->decoder && p->options->stereo_angle ? 2 : 1;
}

static void source_weights(struct priv *p, struct position point,
                           float weights[2][FIELD_CHANNELS])
{
    IPLVector3 center = direction(point);
    if (source_count(p) == 1) {
        field_weights(p, center, weights[0]);
        return;
    }

    // Separate the emitters along the local horizontal tangent, so the full
    // angle between them stays constant even as the center approaches a pole.
    float az = point.azimuth * DEG_TO_RAD;
    float dx = cosf(az) * p->stereo_sin;
    float dz = sinf(az) * p->stereo_sin;
    center.x *= p->stereo_cos;
    center.y *= p->stereo_cos;
    center.z *= p->stereo_cos;
    field_weights(p, (IPLVector3){center.x - dx, center.y, center.z - dz}, weights[0]);
    field_weights(p, (IPLVector3){center.x + dx, center.y, center.z + dz}, weights[1]);
}

static void release_effect(struct priv *p)
{
    if (p->direct)
        iplDirectEffectRelease(&p->direct);
    if (p->decoder)
        iplAmbisonicsBinauralEffectRelease(&p->decoder);
    if (p->effect)
        iplBinauralEffectRelease(&p->effect);
    if (p->hrtf)
        iplHRTFRelease(&p->hrtf);
}

static void reset(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    p->phase = 0;
    p->preview = p->points[0];
    p->preview_remaining = 0;
    p->shelf_state[0] = p->shelf_state[1] = 0;
    p->output_gain = 1;
    p->downmix_gain = 0;
    if (p->direct)
        iplDirectEffectReset(p->direct);
    if (p->effect)
        iplBinauralEffectReset(p->effect);
    if (p->decoder) {
        iplAmbisonicsBinauralEffectReset(p->decoder);
        source_weights(p, p->points[0], p->weights);
    }
}

static void destroy(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    release_effect(p);
    if (p->context)
        iplContextRelease(&p->context);
}

static uint8_t *load_sofa(const char *path, int *length)
{
    // mpv's fopen wrapper accepts UTF-8 paths on Windows as well as POSIX.
    FILE *file = fopen(path, "rb");
    if (!file)
        return NULL;
    uint8_t *data = NULL;
    if (fseek(file, 0, SEEK_END) == 0) {
        long bytes = ftell(file);
        if (bytes > 0 && bytes <= MAX_SOFA_BYTES && fseek(file, 0, SEEK_SET) == 0) {
            data = malloc(bytes);
            if (data && fread(data, 1, bytes, file) == (size_t)bytes) {
                *length = bytes;
            } else {
                free(data);
                data = NULL;
            }
        }
    }
    fclose(file);
    return data;
}

// The SDK forbids concurrent HRTF creation (e.g. two decks and a WAV export).
// Only initialization is serialized; rendering never acquires this lock.
static bool create_hrtf(struct priv *p, IPLAudioSettings *audio, const char *sofa)
{
    IPLHRTFSettings settings = {.type = IPL_HRTFTYPE_DEFAULT, .volume = 1};
    uint8_t *data = NULL;
    if (sofa) {
        data = load_sofa(sofa, &settings.sofaDataSize);
        if (!data)
            return false;
        settings.type = IPL_HRTFTYPE_SOFA;
        settings.sofaData = data;
        settings.normType = IPL_HRTFNORMTYPE_RMS;
    }
#ifdef MP_STATIC_MUTEX_INITIALIZER
    static mp_static_mutex lock = MP_STATIC_MUTEX_INITIALIZER;
    mp_mutex_lock(&lock);
#else
    // The mobile mpv 0.35/0.36 headers still use pthreads directly.
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&lock);
#endif
    IPLerror status = iplHRTFCreate(p->context, audio, &settings, &p->hrtf);
#ifdef MP_STATIC_MUTEX_INITIALIZER
    mp_mutex_unlock(&lock);
#else
    pthread_mutex_unlock(&lock);
#endif
    free(data);
    return status == IPL_STATUS_SUCCESS;
}

static void update_rate(struct mp_filter *filter, int rate)
{
    struct priv *p = filter->priv;
    if (rate == p->rate)
        return;

    release_effect(p);
    p->rate = rate;
    p->release_step = 1.0f - expf(-1.0f / (0.06f * rate));
    p->shelf_pole = expf(-2.0f * M_PI * 1500.0f / rate);
    IPLAudioSettings audio = {.samplingRate = rate, .frameSize = BLOCK_SIZE};
    const char *sofa = p->options->sofa_file;
    bool loaded = false;
    if (sofa && *sofa) {
        loaded = create_hrtf(p, &audio, sofa);
        if (!loaded) {
            // Playback may fall back, but WAV export and the import probe
            // must not silently report success with a different HRTF.
            MP_ERR(filter, "Could not load the selected Steam Audio SOFA; using the built-in HRTF.\n");
        }
    }
    if (loaded || create_hrtf(p, &audio, NULL)) {
        if (p->count > 1 || p->options->preview || p->options->spread ||
            p->options->stereo_angle) {
            IPLAmbisonicsBinauralEffectSettings settings = {
                .hrtf = p->hrtf, .maxOrder = p->options->order,
            };
            if (iplAmbisonicsBinauralEffectCreate(p->context, &audio, &settings,
                                                 &p->decoder) != IPL_STATUS_SUCCESS) {
                if (loaded || p->options->stereo_angle)
                    MP_ERR(filter, "Could not initialise Steam Audio Ambisonics; using point rendering.\n");
                else
                    MP_WARN(filter, "Could not initialise Steam Audio Ambisonics; using point rendering.\n");
            }
        }
        if (!p->decoder) {
            IPLBinauralEffectSettings binaural = {.hrtf = p->hrtf};
            iplBinauralEffectCreate(p->context, &audio, &binaural, &p->effect);
        }
        if (p->decoder || p->effect) {
            if (p->options->distance_attenuation || p->options->air_absorption) {
                IPLDirectEffectSettings direct = {.numChannels = source_count(p)};
                if (iplDirectEffectCreate(p->context, &audio, &direct, &p->direct) != IPL_STATUS_SUCCESS)
                    MP_WARN(filter, "Could not initialise Steam Audio distance processing.\n");
            }
            reset(filter);
            return;
        }
    }
    MP_ERR(filter, "Could not initialise Steam Audio at %d Hz; bypassing.\n", rate);
    release_effect(p);
}

static void render_field(struct priv *p, struct position point, int frames, IPLAudioBuffer *out)
{
    // The order-limited decoder rolls off the upper mids and treble. A fixed
    // shelf compensates before spatialization without changing either ear cue.
    float pole = p->shelf_pole;
    int emitters = source_count(p);
    for (int source = 0; source < emitters; source++) {
        for (int i = 0; i < frames; i++) {
            float high = p->sources[source][i] - p->shelf_state[source];
            p->shelf_state[source] += (1 - pole) * high;
            p->sources[source][i] += 0.7f * 0.5f * (1 + pole) * high;
        }
    }

    // Interpolate the source before convolution. Mixing two already delayed
    // ear signals instead produces moving comb notches and audible level dips.
    float target[2][FIELD_CHANNELS];
    source_weights(p, point, target);
    int order = p->options->order;
    int count = (order + 1) * (order + 1);
    float *channels[FIELD_CHANNELS];
    for (int ch = 0; ch < count; ch++) {
        channels[ch] = p->field[ch];
        float start = p->weights[0][ch];
        float step = (target[0][ch] - start) / frames;
        for (int i = 0; i < BLOCK_SIZE; i++)
            channels[ch][i] = p->sources[0][i] * (start + step * i);
        p->weights[0][ch] = target[0][ch];
        if (emitters == 2) {
            start = p->weights[1][ch];
            step = (target[1][ch] - start) / frames;
            for (int i = 0; i < BLOCK_SIZE; i++)
                channels[ch][i] += p->sources[1][i] * (start + step * i);
            p->weights[1][ch] = target[1][ch];
        }
    }
    IPLAudioBuffer in = {.numChannels = count, .numSamples = BLOCK_SIZE, .data = channels};
    IPLAmbisonicsBinauralEffectParams params = {.hrtf = p->hrtf, .order = order};
    iplAmbisonicsBinauralEffectApply(p->decoder, &params, &in, out);
}

static void render_point(struct priv *p, IPLVector3 position, IPLAudioBuffer *out)
{
    float *channels[] = {p->sources[0]};
    IPLAudioBuffer in = {.numChannels = 1, .numSamples = BLOCK_SIZE, .data = channels};
    IPLBinauralEffectParams params = {
        .direction = position,
        // Steam Audio 4.8.1's NEON path cannot safely wrap bilinear HRTF phases.
#if defined(__arm__) || defined(__aarch64__)
        .interpolation = IPL_HRTFINTERPOLATION_NEAREST,
#else
        .interpolation = IPL_HRTFINTERPOLATION_BILINEAR,
#endif
        .spatialBlend = 1,
        .hrtf = p->hrtf,
    };
    iplBinauralEffectApply(p->effect, &params, &in, out);
}

static void prepare_sources(struct priv *p, const float *pcm, int frames)
{
    int emitters = source_count(p);
    float stereo_power = 0;
    float mono_power = 0;
    for (int i = 0; i < frames; i++) {
        float l = isfinite(pcm[2 * i]) ? pcm[2 * i] : 0;
        float r = isfinite(pcm[2 * i + 1]) ? pcm[2 * i + 1] : 0;
        float mono = 0.5f * l + 0.5f * r;
        p->sources[0][i] = emitters == 2 ? 0.5f * l : mono;
        if (emitters == 2)
            p->sources[1][i] = 0.5f * r;
        stereo_power += 0.5f * (l * l + r * r);
        mono_power += mono * mono;
    }
    // Match the stereo input's power, but don't chase cancellation in
    // out-of-phase material. Compensate slowly to avoid gain pumping.
    float target = p->downmix_gain;
    if (stereo_power > 1e-12f && isfinite(stereo_power)) {
        target = sqrtf(stereo_power / fmaxf(mono_power, 0.5f * stereo_power));
    }
    if (p->downmix_gain == 0)
        p->downmix_gain = target;
    float start = p->downmix_gain;
    float smoothing = -expm1f(-(float)frames / (0.25f * p->rate));
    p->downmix_gain += (target - start) * smoothing;
    float step = (p->downmix_gain - start) / frames;
    for (int source = 0; source < emitters; source++) {
        for (int i = 0; i < frames; i++)
            p->sources[source][i] *= SPATIAL_MAKEUP * (start + step * i);
        // Pad the last SDK block without adding samples to the timeline.
        memset(p->sources[source] + frames, 0, (BLOCK_SIZE - frames) * sizeof(float));
    }
}

static void apply_distance(struct priv *p, float metres)
{
    IPLDirectEffectParams params = {0};
    if (p->options->distance_attenuation) {
        params.flags |= IPL_DIRECTEFFECTFLAGS_APPLYDISTANCEATTENUATION;
        // Inverse distance, normalized to unity at the reference distance.
        params.distanceAttenuation = fminf(1, p->options->reference_cm / (100.0f * metres));
    }
    if (p->options->air_absorption) {
        params.flags |= IPL_DIRECTEFFECTFLAGS_APPLYAIRABSORPTION;
        IPLAirAbsorptionModel model = {.type = IPL_AIRABSORPTIONTYPE_DEFAULT};
        // Scaling the distance scales the exponent of the SDK's default model.
        IPLVector3 source = {0, 0, -metres * p->options->air_absorption / 100.0f};
        iplAirAbsorptionCalculate(p->context, source, (IPLVector3){0}, &model,
                                  params.airAbsorption);
    }
    float *channels[] = {p->sources[0], p->sources[1]};
    IPLAudioBuffer input = {.numChannels = source_count(p), .numSamples = BLOCK_SIZE, .data = channels};
    iplDirectEffectApply(p->direct, &params, &input, &input);
}

static void spatialize(struct priv *p, float *pcm, int frames)
{
    prepare_sources(p, pcm, frames);
    float *channels[] = {p->wet[0], p->wet[1]};
    IPLAudioBuffer out = {.numChannels = 2, .numSamples = BLOCK_SIZE, .data = channels};
    struct position point = advance_position(p, frames);
    if (p->direct)
        apply_distance(p, point.distance);
    if (p->decoder)
        render_field(p, point, frames, &out);
    else
        render_point(p, direction(point), &out);

    // Keep both ears at the same gain when a directional filter boosts peaks.
    float dry_mix = 1 - p->wet_mix;
    for (int i = 0; i < frames; i++) {
        float left = p->wet_gain * (isfinite(p->wet[0][i]) ? p->wet[0][i] : 0);
        float right = p->wet_gain * (isfinite(p->wet[1][i]) ? p->wet[1][i] : 0);
        if (dry_mix > 0) {
            left += dry_mix * (isfinite(pcm[2 * i]) ? pcm[2 * i] : 0);
            right += dry_mix * (isfinite(pcm[2 * i + 1]) ? pcm[2 * i + 1] : 0);
        }
        float peak = fmaxf(fabsf(left), fabsf(right));
        p->output_gain += (1 - p->output_gain) * p->release_step;
        if (peak * p->output_gain > OUTPUT_CEILING)
            p->output_gain = OUTPUT_CEILING / peak;
        pcm[2 * i] = left * p->output_gain;
        pcm[2 * i + 1] = right * p->output_gain;
    }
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
        if (p->options->mix > 0 && frames > 0 && frames <= BLOCK_SIZE &&
            mp_aframe_get_format(audio) == AF_FORMAT_FLOAT &&
            mp_aframe_get_channels(audio) == 2) {
            update_rate(filter, mp_aframe_get_rate(audio));
            if (p->decoder || p->effect) {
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
    p->wet_mix = p->options->mix / 100.0f;
    p->wet_gain = p->wet_mix * powf(10, p->options->gain_db / 20.0f);
    float half_angle = 0.5f * p->options->stereo_angle * DEG_TO_RAD;
    p->stereo_sin = sinf(half_angle);
    p->stereo_cos = cosf(half_angle);
    // Average each harmonic over a spherical cap around the source. This
    // widens the image without convolving a second set of ear signals.
    float c = cosf(p->options->spread * DEG_TO_RAD);
    p->spread_weights[1] = (1 + c) / 2;
    p->spread_weights[2] = c * p->spread_weights[1];
    p->spread_weights[3] = p->spread_weights[1] * (5 * c * c - 1) / 4;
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
        .description = "Steam Audio binaural spatialization",
        .priv_size = sizeof(struct steam_options),
        .priv_defaults = &(const struct steam_options){
            .period = 8, .points = "0/0;90/0;180/0;-90/0",
            .distance_cm = 100, .reference_cm = 100, .mix = 100,
            .order = AMBISONIC_ORDER,
        },
        .options = (const struct m_option[]){
            {"period", OPT_INT(period), M_RANGE(3, 30)},
            {"points", OPT_STRING(points)},
            {"preview", OPT_BOOL(preview)},
            {"source-distance-cm", OPT_INT(distance_cm), M_RANGE(MIN_DISTANCE_CM, MAX_DISTANCE_CM)},
            {"distance-attenuation", OPT_BOOL(distance_attenuation)},
            {"reference-cm", OPT_INT(reference_cm), M_RANGE(MIN_DISTANCE_CM, MAX_DISTANCE_CM)},
            {"air-absorption", OPT_INT(air_absorption), M_RANGE(0, 100)},
            {"spread", OPT_INT(spread), M_RANGE(0, 180)},
            {"mix", OPT_INT(mix), M_RANGE(0, 100)},
            {"gain-db", OPT_INT(gain_db), M_RANGE(-24, 12)},
            {"order", OPT_INT(order), M_RANGE(1, AMBISONIC_ORDER)},
            {"stereo-angle", OPT_INT(stereo_angle), M_RANGE(0, 180)},
            {"sofa-file", OPT_STRING(sofa_file)},
            {0},
        },
    },
};

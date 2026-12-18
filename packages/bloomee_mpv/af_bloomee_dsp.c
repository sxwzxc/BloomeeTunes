/* SPDX-License-Identifier: GPL-2.0-only */

#include "audio/aframe.h"
#include "audio/chmap.h"
#include "audio/format.h"
#include "common/msg.h"
#include "filters/f_autoconvert.h"
#include "filters/filter_internal.h"
#include "filters/user_filters.h"
#include "options/m_option.h"

#include "bloomee_dsp.h"

struct dsp_options {
    int preset;
    int mix;
    int room;
    int surround;
    int strength;
    int bassdb;
    int compress;
    int response;
    int width;
    int crossfeed;
    int differential; /* Legacy option, accepted but ignored. */
    char *viper;
    char *catalog;
};

struct priv {
    struct dsp_options *options;
    struct mp_pin *input;
    BloomeeDsp *dsp;
    int rate;
};

static void reset(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    if (p->dsp)
        bloomee_dsp_reset(p->dsp);
}

static void destroy(struct mp_filter *filter)
{
    struct priv *p = filter->priv;
    bloomee_dsp_destroy(p->dsp);
}

static void update_sample_rate(struct mp_filter *filter, int rate)
{
    struct priv *p = filter->priv;
    if (rate == p->rate)
        return;

    bloomee_dsp_destroy(p->dsp);
    p->rate = rate;
    p->dsp = bloomee_dsp_create(rate);
    if (p->dsp) {
        const struct dsp_options *opts = p->options;
        BloomeeDspSettingsV3 settings = {
            .base = {
                .preset = opts->preset,
                .mix = opts->mix / 100.0f,
                .room = opts->room / 100.0f,
                .surround = opts->surround,
                .strength = opts->strength / 100.0f,
                .bass_db = opts->bassdb,
                .compression = opts->compress / 100.0f,
                .response_ms = opts->response,
            },
            .width = opts->width / 100.0f,
            .crossfeed = opts->crossfeed,
        };
        if (bloomee_dsp_configure_v4(p->dsp, &settings, opts->viper) == 0) {
            bloomee_dsp_reset(p->dsp);
            if (bloomee_dsp_configure_catalog(p->dsp, opts->catalog) != 0)
                MP_ERR(filter, "Invalid Bloomee effect rack for %d Hz\n", rate);
        } else {
            MP_ERR(filter, "Invalid Bloomee DSP settings for %d Hz\n", rate);
            bloomee_dsp_destroy(p->dsp);
            p->dsp = NULL;
        }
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
        if (mp_aframe_get_format(audio) == AF_FORMAT_FLOAT &&
            mp_aframe_get_channels(audio) == 2) {
            update_sample_rate(filter, mp_aframe_get_rate(audio));
            if (p->dsp) {
                uint8_t **planes = mp_aframe_get_data_rw(audio);
                if (planes)
                    bloomee_dsp_process(p->dsp, (float *)planes[0],
                                        mp_aframe_get_size(audio));
            }
        }
    } else if (frame.type == MP_FRAME_EOF) {
        reset(filter);
    }

    // mpv keeps ownership of the frame, including its timestamps and speed.
    mp_pin_in_write(output, frame);
}

static const struct mp_filter_info info = {
    .name = "bloomee-dsp",
    .priv_size = sizeof(struct priv),
    .process = process,
    .reset = reset,
    .destroy = destroy,
};

static struct mp_filter *create(struct mp_filter *parent, void *options)
{
    struct mp_filter *filter = bloomee_dsp_viper_version() >= 3
        ? mp_filter_create(parent, &info) : NULL;
    if (!filter) {
        talloc_free(options);
        return NULL;
    }
    struct priv *p = filter->priv;
    p->options = talloc_steal(p, options);

    mp_filter_add_pin(filter, MP_PIN_IN, "in");
    mp_filter_add_pin(filter, MP_PIN_OUT, "out");

    struct mp_autoconvert *convert = mp_autoconvert_create(filter);
    if (!convert) {
        talloc_free(filter);
        return NULL;
    }
    struct mp_chmap stereo = MP_CHMAP_INIT_STEREO;
    mp_autoconvert_add_afmt(convert, AF_FORMAT_FLOAT);
    mp_autoconvert_add_chmap(convert, &stereo);
    mp_pin_connect(convert->f->pins[0], filter->ppins[0]);
    p->input = convert->f->pins[1];
    return filter;
}

#define OPT_BASE_STRUCT struct dsp_options

const struct mp_user_filter_entry af_bloomee_dsp = {
    .desc = {
        .description = "Bloomee PCM effects (DSP ABI 4)",
        .name = "bloomee-dsp",
        .priv_size = sizeof(OPT_BASE_STRUCT),
        .priv_defaults = &(const OPT_BASE_STRUCT) {
            .response = 220,
            .width = 50,
        },
        .options = (const struct m_option[]) {
            {"preset", OPT_INT(preset), M_RANGE(0, 19)},
            {"mix", OPT_INT(mix), M_RANGE(0, 100)},
            {"room", OPT_INT(room), M_RANGE(0, 100)},
            {"surround", OPT_INT(surround), M_RANGE(0, 2)},
            {"strength", OPT_INT(strength), M_RANGE(0, 100)},
            {"bassdb", OPT_INT(bassdb), M_RANGE(0, 15)},
            {"compress", OPT_INT(compress), M_RANGE(0, 100)},
            {"response", OPT_INT(response), M_RANGE(60, 300)},
            {"width", OPT_INT(width), M_RANGE(30, 75)},
            {"crossfeed", OPT_INT(crossfeed), M_RANGE(0, 2)},
            {"differential", OPT_INT(differential), M_RANGE(0, 100)},
            {"viper", OPT_STRING(viper)},
            {"catalog", OPT_STRING(catalog)},
            {0},
        },
    },
    .create = create,
};

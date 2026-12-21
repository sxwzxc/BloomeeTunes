/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once

struct MPContext;
struct ao_chain;
struct mp_aframe;
struct m_property;

void mp_bloomee_tap_update(struct MPContext *mpctx);
void mp_bloomee_tap_reset(struct ao_chain *chain);
void mp_bloomee_tap_capture(struct ao_chain *chain, struct mp_aframe *af);
int mp_property_bloomee_spectrum(void *ctx, struct m_property *prop,
                                 int action, void *arg);

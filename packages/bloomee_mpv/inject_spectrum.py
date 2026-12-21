"""Install the player-core output tap in each of our pinned mpv versions."""

import shutil
import sys
from pathlib import Path


def replace_once(path, anchor, replacement):
    text = path.read_text(encoding='utf-8')
    if text.count(replacement) == 1:
        return
    if text.count(anchor) != 1:
        raise SystemExit(f'{path}: expected exactly one {anchor!r}')
    path.write_text(text.replace(anchor, replacement), encoding='utf-8', newline='\n')


def inject_spectrum(source, backend):
    player = source / 'player'
    for name in ('bloomee_spectrum.c', 'bloomee_spectrum.h'):
        shutil.copyfile(Path(__file__).with_name(name), player / name)

    core = player / 'core.h'
    replace_once(core, '#include "audio/aframe.h"',
                 '#include "audio/aframe.h"\n#include "bloomee_spectrum.h"')
    replace_once(core, 'struct ao_chain {',
                 'struct ao_chain {\n    struct bloomee_tap *spectrum;')
    anchor = '    struct ao_chain *ao_chain;'
    replace_once(core, anchor, anchor + '\n    double spectrum_deadline;')

    audio = player / 'audio.c'
    for anchor in ('static void ao_chain_reset_state(struct ao_chain *ao_c)\n{',
                   '    double ndelay = mp_output_get_measured_total_delay(ao_c->filter);'):
        replace_once(audio, anchor, anchor + '\n    mp_bloomee_tap_reset(ao_c);')
    # A reopened AO may negotiate a different sample rate. The talloc parent
    # handles final destruction even if gapless playback retains the device.
    anchor = '        ao_c->ao_queue = NULL;'
    replace_once(audio, anchor, anchor + '\n        TA_FREEP(&ao_c->spectrum);')
    anchor = '        ao_c->last_out_pts = mp_aframe_end_pts(af);'
    replace_once(audio, anchor, anchor + '\n        mp_bloomee_tap_capture(ao_c, af);')

    anchor = '    fill_audio_out_buffers(mpctx);'
    replace_once(player / 'playloop.c', anchor,
                 anchor + '\n    mp_bloomee_tap_update(mpctx);')

    anchor = '    {"audio-pts", mp_property_audio_pts},'
    replace_once(player / 'command.c', anchor,
                 anchor + '\n    {"bloomee-spectrum", mp_property_bloomee_spectrum},')

    if backend == 'waf':
        build, anchor = 'wscript_build.py', '        ( "player/audio.c" ),'
    else:
        build, anchor = 'meson.build', "    'player/audio.c',"
    replace_once(source / build, anchor,
                 anchor + '\n' + anchor.replace('audio.c', 'bloomee_spectrum.c'))


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: inject_spectrum.py PREPARED_MESON_SOURCE')
    inject_spectrum(Path(sys.argv[1]).resolve(strict=True), 'meson')

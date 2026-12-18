"""Stage the opt-in Steam Audio adapter in a prepared Meson mpv source tree."""

import sys
from pathlib import Path

from inject_legacy_filter import STEAM_SUFFIX, copy_steam_audio_sources, replace_once


def stage(source, include):
    version = source / 'common' / 'version.c'
    if STEAM_SUFFIX not in version.read_text(encoding='utf-8'):
        filters = source / 'filters' / 'user_filters.c'
        replace_once(filters, '#include "user_filters.h"',
                     '#include "user_filters.h"\n\n'
                     'extern const struct mp_user_filter_entry af_bloomee_steam_audio;')
        replace_once(filters, '    &af_drop,\n',
                     '    &af_drop,\n    &af_bloomee_steam_audio,\n')
        options = source / 'meson.options'
        replace_once(options, '# manpages\n',
                     "option('bloomee-steam-audio-library', type: 'string', "
                     "description: 'Steam Audio link library')\n\n# manpages\n")
        build = source / 'meson.build'
        replace_once(build, '# Set config.h\n',
                     "steam_audio = get_option('bloomee-steam-audio-library')\n"
                     "if steam_audio == ''\n"
                     "    error('Set -Dbloomee-steam-audio-library to the Steam Audio link library')\n"
                     "endif\n"
                     "dependencies += declare_dependency(link_args: [steam_audio])\n"
                     "sources += files('audio/filter/af_bloomee_steam_audio.c')\n\n"
                     '# Set config.h\n')
        replace_once(version, '"mpv " VERSION;', f'"mpv " VERSION "{STEAM_SUFFIX}";')

    copy_steam_audio_sources(source, include)


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: prepare_steam_audio.py MPV_SOURCE STEAM_AUDIO_INCLUDE')
    stage(*(Path(arg).resolve(strict=True) for arg in sys.argv[1:]))

"""Add the shared native adapter to pinned mpv 0.35.1 (Waf) or 0.36.0 (Meson)."""

import json
import shutil
import sys
from pathlib import Path


def replace_once(path, anchor, replacement):
    text = path.read_text(encoding='utf-8')
    if text.count(anchor) != 1:
        raise SystemExit(f'{path}: expected exactly one {anchor!r}')
    path.write_text(text.replace(anchor, replacement), encoding='utf-8')


def inject(source, archive, backend):
    version = '0.35.1' if backend == 'waf' else '0.36.0'
    version_file = source / 'VERSION'
    if version_file.read_text().strip() != version:
        raise SystemExit(f'Expected an unmodified mpv {version} source tree')

    here = Path(__file__).resolve().parent
    target = source / 'audio' / 'filter'
    shutil.copyfile(here / 'af_bloomee_dsp.c', target / 'af_bloomee_dsp.c')
    shutil.copyfile(here.parent / 'bloomee_dsp' / 'include' / 'bloomee_dsp.h',
                    target / 'bloomee_dsp.h')

    filters = source / 'filters' / 'user_filters.c'
    declaration = 'const struct mp_user_filter_entry *af_list[] = {'
    replace_once(filters, declaration,
                 'extern const struct mp_user_filter_entry af_bloomee_dsp;\n\n'
                 f'{declaration}\n    &af_bloomee_dsp,')

    if backend == 'waf':
        build = source / 'wscript_build.py'
        anchor = '        ( "audio/filter/af_format.c" ),'
        replace_once(build, anchor,
                     '        ( "audio/filter/af_bloomee_dsp.c" ),\n' + anchor)
        anchor = '            ctx(**libmpv_kwargs)'
        # Waf places LAST_LINKFLAGS after its object and library inputs. Link
        # the Rust archive there so only referenced objects are pulled in.
        flags = json.dumps([str(archive), '-ldl', '-llog', '-lm', '-Wl,--no-undefined'])
        replace_once(build, anchor,
                     f"            ctx.env.append_value('LAST_LINKFLAGS', {flags})\n{anchor}")
    elif backend == 'meson':
        build = source / 'meson.build'
        anchor = 'sources = files('
        flag = "'" + str(archive).replace("'", "\\'") + "'"
        replace_once(build, anchor,
                     f'dependencies += declare_dependency(link_args: [{flag}])\n\n{anchor}')
        anchor = "    'audio/filter/af_format.c',"
        replace_once(build, anchor, "    'audio/filter/af_bloomee_dsp.c',\n" + anchor)
    else:
        raise SystemExit(f'Unknown mpv build system: {backend}')

    # These releases can derive VERSION from git rather than the VERSION file.
    # Put the capability suffix on the actual public property in either case.
    replace_once(source / 'common/version.c', '"mpv " VERSION;',
                 '"mpv " VERSION "-bloomee-dsp4-viper2";')


if __name__ == '__main__':
    if len(sys.argv) != 4:
        raise SystemExit('Usage: inject_legacy_filter.py (waf|meson) MPV_SOURCE DSP_ARCHIVE')
    inject(Path(sys.argv[2]).resolve(strict=True), Path(sys.argv[3]).resolve(strict=True),
           sys.argv[1])

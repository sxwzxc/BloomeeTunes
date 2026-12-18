"""Add the shared native adapter to pinned mpv 0.35.1 (Waf) or 0.36.0 (Meson)."""

import argparse
import json
import shutil
from pathlib import Path


STEAM_SUFFIX = '-steam-audio1'


def replace_once(path, anchor, replacement):
    text = path.read_text(encoding='utf-8')
    if text.count(anchor) != 1:
        raise SystemExit(f'{path}: expected exactly one {anchor!r}')
    path.write_text(text.replace(anchor, replacement), encoding='utf-8', newline='\n')


def copy_steam_audio_sources(source, include):
    target = source / 'audio' / 'filter'
    adapter = Path(__file__).with_name('af_bloomee_steam_audio.c')
    shutil.copyfile(adapter, target / adapter.name)
    for name in ('phonon.h', 'phonon_version.h'):
        shutil.copyfile(include / name, target / name)


def inject(source, archive, backend, *, steam_include=None, steam_library=None):
    if (steam_include is None) != (steam_library is None):
        raise SystemExit('Steam Audio requires both its headers and its platform library')
    steam = steam_library is not None
    if steam and steam_library.name != ('libphonon.so' if backend == 'waf' else 'libphonon.a'):
        raise SystemExit(f'Unexpected Steam Audio library for {backend}: {steam_library}')
    version = '0.35.1' if backend == 'waf' else '0.36.0'
    version_file = source / 'VERSION'
    if version_file.read_text().strip() != version:
        raise SystemExit(f'Expected an unmodified mpv {version} source tree')

    here = Path(__file__).resolve().parent
    target = source / 'audio' / 'filter'
    shutil.copyfile(here / 'af_bloomee_dsp.c', target / 'af_bloomee_dsp.c')
    shutil.copyfile(here.parent / 'bloomee_dsp' / 'include' / 'bloomee_dsp.h',
                    target / 'bloomee_dsp.h')
    adapters = ['bloomee_dsp']
    libraries = [str(archive)]
    if steam:
        copy_steam_audio_sources(source, steam_include)
        adapters.append('bloomee_steam_audio')
        libraries.append(str(steam_library))

    filters = source / 'filters' / 'user_filters.c'
    declaration = 'const struct mp_user_filter_entry *af_list[] = {'
    externs = ''.join(f'extern const struct mp_user_filter_entry af_{adapter};\n'
                      for adapter in adapters)
    entries = ''.join(f'\n    &af_{adapter},' for adapter in adapters)
    replace_once(filters, declaration, f'{externs}\n{declaration}{entries}')

    if backend == 'waf':
        build = source / 'wscript_build.py'
        anchor = '        ( "audio/filter/af_format.c" ),'
        sources = ''.join(f'        ( "audio/filter/af_{adapter}.c" ),\n' for adapter in adapters)
        replace_once(build, anchor, sources + anchor)
        anchor = '            ctx(**libmpv_kwargs)'
        # Waf places LAST_LINKFLAGS after its object and library inputs. Link
        # the Rust archive there so only referenced objects are pulled in.
        flags = libraries + ['-ldl', '-llog', '-lm', '-Wl,--no-undefined']
        if steam:
            flags.append('-Wl,-z,max-page-size=16384')
        replace_once(build, anchor,
                     f"            ctx.env.append_value('LAST_LINKFLAGS', {json.dumps(flags)})\n{anchor}")
    elif backend == 'meson':
        build = source / 'meson.build'
        anchor = 'sources = files('
        if steam:
            libraries += ['-lc++', '-lz']
        flags = ', '.join("'" + lib.replace('\\', '\\\\').replace("'", "\\'") + "'"
                          for lib in libraries)
        replace_once(build, anchor,
                     f'dependencies += declare_dependency(link_args: [{flags}])\n\n{anchor}')
        anchor = "    'audio/filter/af_format.c',"
        sources = ''.join(f"    'audio/filter/af_{adapter}.c',\n" for adapter in adapters)
        replace_once(build, anchor, sources + anchor)
    else:
        raise SystemExit(f'Unknown mpv build system: {backend}')

    # These releases can derive VERSION from git rather than the VERSION file.
    # Put the capability suffix on the actual public property in either case.
    suffix = '-bloomee-dsp4-viper3' + (STEAM_SUFFIX if steam else '')
    replace_once(source / 'common/version.c', '"mpv " VERSION;', f'"mpv " VERSION "{suffix}";')


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('backend', choices=('waf', 'meson'))
    cli.add_argument('source', type=Path)
    cli.add_argument('archive', type=Path)
    cli.add_argument('--steam-include', type=Path)
    cli.add_argument('--steam-library', type=Path)
    args = cli.parse_args()
    inject(args.source.resolve(strict=True), args.archive.resolve(strict=True), args.backend,
           steam_include=args.steam_include and args.steam_include.resolve(strict=True),
           steam_library=args.steam_library and args.steam_library.resolve(strict=True))

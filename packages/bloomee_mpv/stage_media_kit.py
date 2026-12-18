"""Connect staged native binaries to the pinned media_kit packages in CI.

Run after locked pub resolution in an isolated PUB_CACHE. The Dart and JNI
plugin code, pubspec and lockfile are unchanged; only native artifact sourcing
in the resolved, disposable package cache is replaced for this build.
"""

import argparse
import json
import shutil
import zipfile
from pathlib import Path
from urllib.parse import unquote, urlparse

from verify_runtime import verify, verify_android_runtime, verify_ios_runtime


def package_root(config, name, version):
    for entry in json.loads(config.read_text(encoding='utf-8'))['packages']:
        if entry['name'] != name:
            continue
        uri = urlparse(entry['rootUri'])
        if uri.scheme not in ('file', '') or uri.netloc:
            raise SystemExit(f'Unexpected {name} package URI: {entry["rootUri"]}')
        root = (config.parent / unquote(uri.path)).resolve(strict=True)
        if root.name != f'{name}-{version}':
            raise SystemExit(f'Unexpected {name} version: {root}')
        return root
    raise SystemExit(f'{name} has not been resolved by flutter pub get')


def replace(path, old, new):
    source = path.read_text(encoding='utf-8')
    if new in source:
        return
    if source.count(old) != 1:
        raise SystemExit(f'{path}: cannot locate the pinned native packaging entry')
    path.write_text(source.replace(old, new), encoding='utf-8')


def android(config, runtime, *, require_steam_audio=False):
    root = package_root(config, 'media_kit_libs_android_audio', '1.3.8')
    archives = sorted(runtime.glob('default-*.jar'))
    if not archives:
        raise SystemExit('No Android runtime archives were supplied')
    for path in archives:
        abi = path.stem.removeprefix('default-')
        with zipfile.ZipFile(path) as package:
            verify_android_runtime(package, abi, require_steam_audio=require_steam_audio)
    anchor = 'def filesToDownload = ['
    replace(root / 'android/build.gradle', anchor, '''
        def bloomeeRuntime = System.getenv("BLOOMEE_ANDROID_MPV_JARS_DIR")
        if (bloomeeRuntime) {
            def jars = fileTree(dir: bloomeeRuntime, include: "default-*.jar")
            if (jars.isEmpty()) throw new GradleException("Missing Bloomee runtime JARs")
            copy { from jars; into outputDir }
            return
        }
        ''' + anchor)


def apple(config, runtime, platform, *, require_steam_audio=False):
    name = f'media_kit_libs_{platform}_audio'
    root = package_root(config, name, '1.1.4') / platform
    libraries = list(runtime.glob('Mpv.xcframework/*/Mpv.framework/Mpv'))
    if not libraries:
        raise SystemExit('Missing packaged Mpv.xcframework')
    if platform == 'ios':
        verify_ios_runtime(runtime, require_expanded=True, require_steam_audio=require_steam_audio)
    else:
        for mpv in libraries:
            verify(mpv.read_bytes(), mpv, require_expanded=True)
    destination = root / 'BloomeeFrameworks'
    shutil.copytree(runtime, destination, symlinks=True, dirs_exist_ok=True)
    podspec = root / f'{name}.podspec'
    replace(podspec, '  system("make")',
            '  raise "Missing Bloomee Mpv.xcframework" unless '
            'File.directory?(File.join(__dir__, "BloomeeFrameworks/Mpv.xcframework"))')
    replace(podspec, "'Frameworks/*.xcframework'", "'BloomeeFrameworks/*.xcframework'")


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('platform', choices=('android', 'ios', 'macos'))
    cli.add_argument('runtime', type=Path)
    cli.add_argument('--require-steam-audio', action='store_true')
    args = cli.parse_args()
    if args.platform == 'macos' and args.require_steam_audio:
        cli.error('Steam Audio staging is only configured for Android and iOS')
    config = Path('.dart_tool/package_config.json').resolve(strict=True)
    runtime = args.runtime.resolve(strict=True)
    match args.platform:
        case 'android':
            android(config, runtime, require_steam_audio=args.require_steam_audio)
        case 'ios' | 'macos' as platform:
            apple(config, runtime, platform, require_steam_audio=args.require_steam_audio)

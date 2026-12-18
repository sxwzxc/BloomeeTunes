"""Connect staged native binaries to the pinned media_kit packages in CI.

Run after locked pub resolution in an isolated PUB_CACHE. The Dart and JNI
plugin code, pubspec and lockfile are unchanged; only native artifact sourcing
in the resolved, disposable package cache is replaced for this build.
"""

import json
import shutil
import sys
import zipfile
from pathlib import Path
from urllib.parse import unquote, urlparse

from verify_runtime import verify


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


def android(config, runtime):
    root = package_root(config, 'media_kit_libs_android_audio', '1.3.8')
    archives = sorted(runtime.glob('default-*.jar'))
    if not archives:
        raise SystemExit('No Android runtime archives were supplied')
    for path in archives:
        abi = path.stem.removeprefix('default-')
        with zipfile.ZipFile(path) as package:
            verify(package.read(f'lib/{abi}/libmpv.so'), path, require_expanded=True)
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


def apple(config, runtime, platform):
    name = f'media_kit_libs_{platform}_audio'
    root = package_root(config, name, '1.1.4') / platform
    libraries = list(runtime.glob('Mpv.xcframework/*/Mpv.framework/Mpv'))
    if not libraries:
        raise SystemExit('Missing packaged Mpv.xcframework')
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
    if len(sys.argv) != 3:
        raise SystemExit('Usage: stage_media_kit.py (android|ios|macos) RUNTIME_DIRECTORY')
    config = Path('.dart_tool/package_config.json').resolve(strict=True)
    runtime = Path(sys.argv[2]).resolve(strict=True)
    match sys.argv[1]:
        case 'android':
            android(config, runtime)
        case 'ios' | 'macos' as platform:
            apple(config, runtime, platform)
        case _:
            raise SystemExit('Unsupported platform')

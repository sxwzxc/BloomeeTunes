"""Validate staged or packaged Bloomee libmpv, and preserve stock JNI helpers."""

import argparse
import hashlib
import struct
import zipfile
from pathlib import Path, PurePosixPath


ARM64_MACHO = b'\xcf\xfa\xed\xfe\x0c\x00\x00\x01'
LC_LOAD_WEAK_DYLIB = 0x80000018
DYLIB_COMMANDS = {0xC, LC_LOAD_WEAK_DYLIB, 0x8000001F, 0x80000023, 0x20}
VIPER_VERSION = b'-bloomee-dsp4-viper3'
CATALOG_VERSION = VIPER_VERSION + b'-catalog1'
STEAM_VERSION = VIPER_VERSION + b'-steam-audio1\0'
CATALOG_STEAM_VERSION = CATALOG_VERSION + b'-steam-audio1\0'
STEAM_FILTER = b'bloomee-steam-audio\0'
STEAM_ADVANCED_OPTION = b'source-distance-cm\0'
STEAM_SOURCE_OPTIONS = (b'stereo-angle\0', b'sofa-file\0')
PHONON = 'libphonon.so'
PHONON_SYMBOLS = (b'iplHRTFCreate\0', b'iplBinauralEffectApply\0',
                  b'iplAmbisonicsBinauralEffectApply\0', b'iplDirectEffectApply\0',
                  b'iplAirAbsorptionCalculate\0')


def verify(payload, name, *, require_expanded=False, require_steam_audio=False,
           catalog_library=None):
    for marker in (b'-bloomee-dsp4', b'bloomee-dsp\0', b'Bloomee PCM effects (DSP ABI 4)',
                   b'crossfeed\0', b'differential\0', b'viper\0'):
        if marker not in payload:
            raise SystemExit(f'{name}: missing native DSP marker {marker!r}')
    steam = STEAM_VERSION in payload or CATALOG_STEAM_VERSION in payload
    catalog = CATALOG_VERSION + b'\0' in payload or CATALOG_STEAM_VERSION in payload
    if require_expanded and VIPER_VERSION + b'\0' not in payload and not steam and not catalog:
        raise SystemExit(f'{name}: missing ViPER oversampling runtime marker')
    registry = payload if catalog_library is None else catalog_library
    if catalog and (b'catalog\0' not in payload or not all(marker in registry for marker in (
            b'airwindows.purestconsole4\0', b'daisysp.autowah\0'))):
        raise SystemExit(f'{name}: incomplete native effect catalog')
    if (require_steam_audio and not steam) or steam != (STEAM_FILTER in payload):
        raise SystemExit(f'{name}: missing Steam Audio runtime marker or native filter')
    if require_steam_audio and STEAM_ADVANCED_OPTION not in payload:
        raise SystemExit(f'{name}: missing Steam Audio advanced options')
    if require_steam_audio and not all(option in payload for option in STEAM_SOURCE_OPTIONS):
        raise SystemExit(f'{name}: missing Steam Audio stereo sources or SOFA HRTF')
    if require_expanded and b'bloomee-spectrum\0' not in payload:
        raise SystemExit(f'{name}: missing bloomee-spectrum output property')
    return steam


def abi_check(payload, abi, name):
    # e_machine from the little-endian ELF header.
    ids = {'armeabi-v7a': 40, 'arm64-v8a': 183, 'x86_64': 62}
    if (len(payload) < 20 or payload[:4] != b'\x7fELF'
            or struct.unpack_from('<H', payload, 18)[0] != ids[abi]):
        raise SystemExit(f'{name}: native library architecture is not {abi}')


def verify_phonon(payload, abi, name):
    abi_check(payload, abi, name)
    if not all(symbol in payload for symbol in PHONON_SYMBOLS):
        raise SystemExit(f'{name}: missing Steam Audio SDK symbols')


def verify_android_mpv(payload, abi, name, *, require_steam_audio=False):
    steam = verify(payload, name, require_expanded=True, require_steam_audio=require_steam_audio)
    abi_check(payload, abi, name)
    if steam != (b'libphonon.so\0' in payload):
        raise SystemExit(f'{name}: Steam Audio marker and libphonon.so link disagree')
    return steam


def verify_android_runtime(bundle, abi, *, require_steam_audio=False):
    mpv = f'lib/{abi}/libmpv.so'
    phonon = f'lib/{abi}/{PHONON}'
    names = bundle.namelist()
    if names.count(mpv) != 1:
        raise SystemExit(f'{bundle.filename}: expected one {mpv}')
    steam = verify_android_mpv(bundle.read(mpv), abi, mpv,
                               require_steam_audio=require_steam_audio)
    if names.count(phonon) != int(steam):
        raise SystemExit(f'{bundle.filename}: expected {int(steam)} {phonon} entries')
    if steam:
        verify_phonon(bundle.read(phonon), abi, phonon)
        return phonon
    return None


def replace_jar(stock, library, abi, output, *, steam_library=None):
    target = f'lib/{abi}/libmpv.so'
    payload = library.read_bytes()
    steam = verify_android_mpv(payload, abi, library, require_steam_audio=steam_library is not None)
    if steam and steam_library is None:
        raise SystemExit(f'{library}: Steam Audio runtime requires libphonon.so')
    phonon = f'lib/{abi}/{PHONON}'
    phonon_payload = steam_library.read_bytes() if steam_library is not None else None
    if phonon_payload is not None:
        verify_phonon(phonon_payload, abi, steam_library)
    with zipfile.ZipFile(stock) as base:
        if base.namelist().count(target) != 1:
            raise SystemExit(f'{stock}: expected one {target}')
        if any(PurePosixPath(name).name == PHONON for name in base.namelist()):
            raise SystemExit(f'{stock}: unexpected Steam Audio library in stock JAR')
        with zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as jar:
            for entry in base.infolist():
                jar.writestr(entry, payload if entry.filename == target else base.read(entry))
            if phonon_payload is not None:
                jar.writestr(phonon, phonon_payload)


def verify_apk(path, abis, *, require_steam_audio=False):
    with zipfile.ZipFile(path) as apk:
        targets = {f'lib/{abi}/libmpv.so': abi for abi in abis}
        paths = sorted(name for name in apk.namelist()
                       if PurePosixPath(name).name == 'libmpv.so')
        if paths != sorted(targets):
            raise SystemExit(f'{path}: expected {sorted(targets)}, found {paths}')
        phonon_paths = [verify_android_runtime(apk, abi, require_steam_audio=require_steam_audio)
                        for abi in abis]
        present = sorted(name for name in apk.namelist() if PurePosixPath(name).name == PHONON)
        if present != sorted(path for path in phonon_paths if path):
            raise SystemExit(f'{path}: unexpected {PHONON} entries: {present}')


def macho_dependencies(payload, name):
    if len(payload) < 32 or payload[:8] != ARM64_MACHO:
        raise SystemExit(f'{name}: native library is not arm64 Mach-O')
    count, length = struct.unpack_from('<II', payload, 16)
    offset, end = 32, 32 + length
    if end > len(payload) or count * 8 > length:
        raise SystemExit(f'{name}: invalid Mach-O load command table')
    for _ in range(count):
        if offset + 8 > end:
            raise SystemExit(f'{name}: truncated Mach-O load command')
        command, size = struct.unpack_from('<II', payload, offset)
        if size < 8 or offset + size > end:
            raise SystemExit(f'{name}: invalid Mach-O load command size')
        if command in DYLIB_COMMANDS:
            if size < 24:
                raise SystemExit(f'{name}: truncated Mach-O dylib command')
            (path_offset,) = struct.unpack_from('<I', payload, offset + 8)
            path_end = payload.find(b'\0', offset + path_offset, offset + size)
            if path_offset < 24 or path_end <= offset + path_offset:
                raise SystemExit(f'{name}: invalid Mach-O dylib path')
            dependency = payload[offset + path_offset:path_end].decode('utf-8')
            yield dependency, command != LC_LOAD_WEAK_DYLIB
        offset += size


def _verify_ios_link_graph(mpv, read, locate):
    # The C/Rust playback runtime resolves app-local @rpath loads in Frameworks.
    # Absolute SDK install names are provided by iOS, not by the bundle.
    pending, visited, missing = [mpv], set(), set()
    while pending:
        name = pending.pop()
        if name in visited:
            continue
        visited.add(name)
        for dependency, required in macho_dependencies(read(name), name):
            if not dependency.startswith('@rpath/'):
                continue
            target = locate(dependency.removeprefix('@rpath/'))
            if target is not None:
                pending.append(target)
            elif required:
                missing.add((name, dependency))
    if missing:
        details = '\n'.join(f'{name}: Library not loaded: {dependency}'
                            for name, dependency in sorted(missing))
        raise SystemExit('Unresolved iOS playback runtime dependencies:\n' + details)


def verify_ios_dependencies(ipa, mpv):
    frameworks = PurePosixPath(mpv).parent.parent
    files = {entry.filename for entry in ipa.infolist() if entry.file_size}

    def locate(dependency):
        target = str(frameworks / dependency)
        return target if target in files else None

    _verify_ios_link_graph(mpv, ipa.read, locate)


def verify_ios_mpv(payload, name, *, require_expanded=False, require_steam_audio=False):
    # In the pinned iOS build, only AudioUnit teardown uses this selector.
    # A cached stock runtime would deactivate the session shared by both decks.
    if b'AudioUnit (iOS)\0' not in payload:
        raise SystemExit(f'{name}: missing iOS AudioUnit output')
    if b'setActive:withOptions:error:\0' in payload:
        raise SystemExit(f'{name}: AudioUnit teardown deactivates the shared iOS audio session')
    verify(payload, name, require_expanded=require_expanded,
           require_steam_audio=require_steam_audio)


def verify_ios_runtime(path, *, require_expanded=False, require_steam_audio=False):
    """Check build-apple.sh's arm64 device frameworks before staging their pods."""
    files = {}
    for framework in path.glob('*.xcframework/ios-arm64/*.framework'):
        binary = framework / framework.stem
        if not binary.is_file() or not binary.stat().st_size:
            continue
        name = f'{framework.name}/{binary.name}'
        if name in files:
            raise SystemExit(f'{path}: duplicate iOS device framework {name}')
        files[name] = binary
    mpv = files.get('Mpv.framework/Mpv')
    if mpv is None:
        raise SystemExit(f'{path}: missing arm64 Mpv.xcframework executable')
    _verify_ios_link_graph(mpv, Path.read_bytes, files.get)
    verify_ios_mpv(mpv.read_bytes(), mpv, require_expanded=require_expanded,
                   require_steam_audio=require_steam_audio)


def verify_ipa(path, *, require_expanded=False, require_steam_audio=False):
    with zipfile.ZipFile(path) as ipa:
        mpv = []
        for name in ipa.namelist():
            parts = PurePosixPath(name).parts
            if (len(parts) == 5 and parts[0] == 'Payload' and parts[1].endswith('.app')
                    and parts[2:] == ('Frameworks', 'Mpv.framework', 'Mpv')):
                mpv.append(name)
        if len(mpv) != 1:
            raise SystemExit(f'{path}: expected one embedded Mpv.framework executable, found {mpv}')
        verify_ios_dependencies(ipa, mpv[0])
        verify_ios_mpv(ipa.read(mpv[0]), mpv[0], require_expanded=require_expanded,
                       require_steam_audio=require_steam_audio)


def verify_pe_x64(data, name):
    size = len(data)
    if size < 64 or data[:2] != b'MZ':
        raise SystemExit(f'{name}: missing DOS header')
    pe, = struct.unpack_from('<I', data, 0x3c)
    if pe + 26 > size or data[pe:pe + 4] != b'PE\0\0' or (
            struct.unpack_from('<H', data, pe + 4)[0] != 0x8664 or
            struct.unpack_from('<H', data, pe + 24)[0] != 0x20b):
        raise SystemExit(f'{name}: expected an x64 PE image')


def verify_windows_runtime(path, *, require_steam_audio=False):
    mpv, dsp = [path / name for name in ('libmpv-2.dll', 'bloomee_dsp.dll')]
    payload = mpv.read_bytes()
    verify(payload, mpv, require_expanded=True, require_steam_audio=require_steam_audio,
           catalog_library=dsp.read_bytes())
    if CATALOG_VERSION not in payload:
        raise SystemExit('Windows audio runtime is missing the effect catalog')
    if require_steam_audio:
        phonon = (path / 'phonon.dll').read_bytes()
        if not all(symbol in phonon for symbol in PHONON_SYMBOLS):
            raise SystemExit('Unexpected Windows Steam Audio library')
    for dll in path.glob('*.dll'):
        verify_pe_x64(dll.read_bytes(), dll)


def verify_windows_packages(zip_path, audio_path, *, msix_path=None, ort_path=None):
    expected = {dll.name.lower(): hashlib.sha256(dll.read_bytes()).hexdigest()
                for path in (audio_path, ort_path) if path for dll in path.glob('*.dll')}
    common = None
    for package in (zip_path, msix_path) if msix_path else (zip_path,):
        with zipfile.ZipFile(package) as archive:
            entries = {name.lower(): name for name in archive.namelist()}
            required = (*expected, 'bloomee.exe', 'rust_lib_bloomee.dll', 'flutter_windows.dll')
            actual = {}
            for name in required:
                if name not in entries:
                    raise SystemExit(f'{package}: missing {name}')
                data = archive.read(entries[name])
                verify_pe_x64(data, name)
                actual[name] = hashlib.sha256(data).hexdigest()
                if name in expected and actual[name] != expected[name]:
                    raise SystemExit(f'{package}: bundled {name} differs from staged DLL')
            if ort_path and b'OrtGetApiBase\0' not in archive.read(entries['onnxruntime.dll']):
                raise SystemExit(f'{package}: invalid ONNX Runtime DLL')
            if common is not None and common != actual:
                raise SystemExit('ZIP/MSIX runtime payloads differ')
            common = actual


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest='command', required=True)
    library = commands.add_parser('library')
    library.add_argument('path', type=Path)
    apk = commands.add_parser('apk', help='Verify a release APK including Steam Audio')
    apk.add_argument('path', type=Path)
    apk.add_argument('abis', nargs='+', choices=('armeabi-v7a', 'arm64-v8a', 'x86_64'))
    ipa = commands.add_parser('ipa', help='Verify a release IPA including Steam Audio')
    ipa.add_argument('path', type=Path)
    ios = commands.add_parser('ios-runtime')
    ios.add_argument('path', type=Path)
    windows = commands.add_parser('windows-runtime')
    windows.add_argument('path', type=Path)
    windows.add_argument('--require-steam-audio', action='store_true')
    windows_packages = commands.add_parser('windows-packages')
    windows_packages.add_argument('zip', type=Path)
    windows_packages.add_argument('audio', type=Path)
    windows_packages.add_argument('--msix', type=Path)
    windows_packages.add_argument('--ort', type=Path)
    for command in (library, ios):
        command.add_argument('--require-steam-audio', action='store_true')
    jar = commands.add_parser('replace-jar')
    jar.add_argument('stock', type=Path)
    jar.add_argument('library', type=Path)
    jar.add_argument('abi')
    jar.add_argument('output', type=Path)
    jar.add_argument('--steam-library', type=Path)
    args = cli.parse_args()
    match args.command:
        case 'library':
            dsp = args.path.with_name('bloomee_dsp.dll')
            verify(args.path.read_bytes(), args.path, require_expanded=True,
                   require_steam_audio=args.require_steam_audio,
                   catalog_library=dsp.read_bytes() if args.path.suffix.lower() == '.dll' and dsp.is_file() else None)
        case 'apk':
            verify_apk(args.path, args.abis, require_steam_audio=True)
        case 'ipa':
            verify_ipa(args.path, require_expanded=True, require_steam_audio=True)
        case 'ios-runtime':
            verify_ios_runtime(args.path, require_expanded=True,
                               require_steam_audio=args.require_steam_audio)
        case 'windows-runtime':
            verify_windows_runtime(args.path, require_steam_audio=args.require_steam_audio)
        case 'windows-packages':
            verify_windows_packages(args.zip, args.audio, msix_path=args.msix, ort_path=args.ort)
        case 'replace-jar':
            replace_jar(args.stock, args.library, args.abi, args.output,
                        steam_library=args.steam_library)


if __name__ == '__main__':
    main()

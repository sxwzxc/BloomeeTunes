"""Validate staged or packaged Bloomee libmpv, and preserve stock JNI helpers."""

import argparse
import struct
import zipfile
from pathlib import Path, PurePosixPath


ARM64_MACHO = b'\xcf\xfa\xed\xfe\x0c\x00\x00\x01'
LC_LOAD_WEAK_DYLIB = 0x80000018
DYLIB_COMMANDS = {0xC, LC_LOAD_WEAK_DYLIB, 0x8000001F, 0x80000023, 0x20}


def verify(payload, name, *, require_expanded=False):
    for marker in (b'-bloomee-dsp4', b'bloomee-dsp\0', b'Bloomee PCM effects (DSP ABI 4)',
                   b'crossfeed\0', b'differential\0', b'viper\0'):
        if marker not in payload:
            raise SystemExit(f'{name}: missing native DSP marker {marker!r}')
    if require_expanded and b'-bloomee-dsp4-viper2\0' not in payload:
        raise SystemExit(f'{name}: missing expanded ViPER runtime marker')


def abi_check(payload, abi, name):
    # e_machine from the little-endian ELF header.
    ids = {'armeabi-v7a': 40, 'arm64-v8a': 183, 'x86_64': 62}
    if payload[:4] != b'\x7fELF' or struct.unpack_from('<H', payload, 18)[0] != ids[abi]:
        raise SystemExit(f'{name}: native library architecture is not {abi}')


def replace_jar(stock, library, abi, output):
    target = f'lib/{abi}/libmpv.so'
    payload = library.read_bytes()
    verify(payload, library, require_expanded=True)
    abi_check(payload, abi, library)
    with zipfile.ZipFile(stock) as base, zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as jar:
        if base.namelist().count(target) != 1:
            raise SystemExit(f'{stock}: expected one {target}')
        for entry in base.infolist():
            jar.writestr(entry, payload if entry.filename == target else base.read(entry))


def verify_apk(path, abis):
    with zipfile.ZipFile(path) as apk:
        targets = {f'lib/{abi}/libmpv.so': abi for abi in abis}
        paths = sorted(name for name in apk.namelist()
                       if PurePosixPath(name).name == 'libmpv.so')
        if paths != sorted(targets):
            raise SystemExit(f'{path}: expected {sorted(targets)}, found {paths}')
        for target, abi in targets.items():
            payload = apk.read(target)
            verify(payload, target, require_expanded=True)
            abi_check(payload, abi, target)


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


def verify_ios_runtime(path, *, require_expanded=False):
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
    verify(mpv.read_bytes(), mpv, require_expanded=require_expanded)


def verify_ipa(path, *, require_expanded=False):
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
        verify(ipa.read(mpv[0]), mpv[0], require_expanded=require_expanded)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest='command', required=True)
    commands.add_parser('library').add_argument('path', type=Path)
    apk = commands.add_parser('apk')
    apk.add_argument('path', type=Path)
    apk.add_argument('abis', nargs='+', choices=('armeabi-v7a', 'arm64-v8a', 'x86_64'))
    commands.add_parser('ipa').add_argument('path', type=Path)
    commands.add_parser('ios-runtime').add_argument('path', type=Path)
    jar = commands.add_parser('replace-jar')
    jar.add_argument('stock', type=Path)
    jar.add_argument('library', type=Path)
    jar.add_argument('abi')
    jar.add_argument('output', type=Path)
    args = cli.parse_args()
    match args.command:
        case 'library':
            verify(args.path.read_bytes(), args.path, require_expanded=True)
        case 'apk':
            verify_apk(args.path, args.abis)
        case 'ipa':
            verify_ipa(args.path, require_expanded=True)
        case 'ios-runtime':
            verify_ios_runtime(args.path, require_expanded=True)
        case 'replace-jar':
            replace_jar(args.stock, args.library, args.abi, args.output)


if __name__ == '__main__':
    main()

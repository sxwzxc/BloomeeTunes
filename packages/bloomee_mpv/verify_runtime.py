"""Validate staged or packaged Bloomee libmpv, and preserve stock JNI helpers."""

import argparse
import struct
import zipfile
from pathlib import Path, PurePosixPath


def verify(payload, name):
    for marker in (b'-bloomee-dsp1', b'bloomee-dsp', b'Bloomee PCM effects'):
        if marker not in payload:
            raise SystemExit(f'{name}: missing native DSP marker {marker!r}')


def abi_check(payload, abi, name):
    # e_machine from the little-endian ELF header.
    ids = {'armeabi-v7a': 40, 'arm64-v8a': 183, 'x86_64': 62}
    if payload[:4] != b'\x7fELF' or struct.unpack_from('<H', payload, 18)[0] != ids[abi]:
        raise SystemExit(f'{name}: native library architecture is not {abi}')


def replace_jar(stock, library, abi, output):
    target = f'lib/{abi}/libmpv.so'
    payload = library.read_bytes()
    verify(payload, library)
    abi_check(payload, abi, library)
    with zipfile.ZipFile(stock) as base, zipfile.ZipFile(output, 'w', zipfile.ZIP_DEFLATED) as jar:
        if base.namelist().count(target) != 1:
            raise SystemExit(f'{stock}: expected one {target}')
        for entry in base.infolist():
            jar.writestr(entry, payload if entry.filename == target else base.read(entry))


def verify_apk(path, abi):
    with zipfile.ZipFile(path) as apk:
        target = f'lib/{abi}/libmpv.so'
        paths = [name for name in apk.namelist() if PurePosixPath(name).name == 'libmpv.so']
        if paths != [target]:
            raise SystemExit(f'{path}: expected only {target}, found {paths}')
        payload = apk.read(target)
        verify(payload, target)
        abi_check(payload, abi, target)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest='command', required=True)
    commands.add_parser('library').add_argument('path', type=Path)
    apk = commands.add_parser('apk')
    apk.add_argument('path', type=Path)
    apk.add_argument('abi')
    jar = commands.add_parser('replace-jar')
    jar.add_argument('stock', type=Path)
    jar.add_argument('library', type=Path)
    jar.add_argument('abi')
    jar.add_argument('output', type=Path)
    args = cli.parse_args()
    match args.command:
        case 'library':
            verify(args.path.read_bytes(), args.path)
        case 'apk':
            verify_apk(args.path, args.abi)
        case 'replace-jar':
            replace_jar(args.stock, args.library, args.abi, args.output)


if __name__ == '__main__':
    main()

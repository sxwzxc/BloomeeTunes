"""Remove signing data from a staged iOS app and verify its exported IPA."""

import os
import plistlib
from pathlib import Path, PurePosixPath
import shutil
import stat
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
import zipfile


APP = PurePosixPath('Payload/Runner.app')
THIN_MACHO = {
    b'\xce\xfa\xed\xfe': ('<', 28),
    b'\xcf\xfa\xed\xfe': ('<', 32),
    b'\xfe\xed\xfa\xce': ('>', 28),
    b'\xfe\xed\xfa\xcf': ('>', 32),
}
FAT_MACHO = {
    b'\xca\xfe\xba\xbe': '>IIIII',
    b'\xca\xfe\xba\xbf': '>IIQQII',
    b'\xbe\xba\xfe\xca': '<IIIII',
    b'\xbf\xba\xfe\xca': '<IIQQII',
}
LC_CODE_SIGNATURE = 0x1D
BUNDLE_SUFFIXES = {'.app', '.appex', '.bundle', '.framework', '.xpc'}


def read_exact(stream, size):
    data = stream.read(size)
    if len(data) != size:
        raise ValueError('truncated Mach-O data')
    return data


def has_code_signature(stream, size):
    magic = stream.read(4)
    if magic in FAT_MACHO:
        layout = struct.Struct(FAT_MACHO[magic])
        count, = struct.unpack(f'{layout.format[0]}I', read_exact(stream, 4))
        table_end = 8 + count * layout.size
        if not count or table_end > size:
            raise ValueError('invalid Mach-O slice table')
        slices = [entry[2:4] for entry in layout.iter_unpack(read_exact(stream, table_end - 8))]
    elif magic in THIN_MACHO:
        table_end = 0
        slices = [(0, size)]
    else:
        return False

    signed = False
    for offset, length in slices:
        if offset < table_end or length < 28 or offset + length > size:
            raise ValueError('invalid Mach-O slice bounds')
        stream.seek(offset)
        header = THIN_MACHO.get(read_exact(stream, 4))
        if header is None:
            raise ValueError('invalid Mach-O slice magic')
        endian, header_size = header
        count, command_bytes = struct.unpack_from(
            endian + 'II', read_exact(stream, header_size - 4), 12)
        if count * 8 > command_bytes or header_size + command_bytes > length:
            raise ValueError('invalid Mach-O load command table')
        commands = read_exact(stream, command_bytes)
        cursor = 0
        for _ in range(count):
            if cursor + 8 > command_bytes:
                raise ValueError('truncated Mach-O load command')
            command, command_size = struct.unpack_from(endian + 'II', commands, cursor)
            if command_size < 8 or cursor + command_size > command_bytes:
                raise ValueError('invalid Mach-O load command size')
            signed |= command == LC_CODE_SIGNATURE
            cursor += command_size
    return signed


def is_signature_metadata(path):
    return (
        '_CodeSignature' in path.parts
        or path.name in {'embedded.mobileprovision', 'embedded.provisionprofile'}
        or (path.name == 'CodeResources' and (
            path.parent.suffix in BUNDLE_SUFFIXES
            or (path.parent.name == 'Contents' and path.parent.parent.suffix in BUNDLE_SUFFIXES)
        ))
    )


def strip_signing_data(app):
    if sys.platform != 'darwin':
        raise ValueError('removing iOS code signatures requires the Xcode toolchain')
    root = Path(app).resolve(strict=True)
    if root.suffix != '.app' or not (root / 'Info.plist').is_file():
        raise ValueError('expected a staged iOS .app directory')

    metadata = []
    with TemporaryDirectory(prefix='unsigned-', dir=root.parent) as temp:
        unsigned = Path(temp) / 'executable'
        for directory, subdirs, files in os.walk(root):
            for name in [*subdirs, *files]:
                path = Path(directory) / name
                relative = PurePosixPath(root.name) / path.relative_to(root).as_posix()
                if is_signature_metadata(relative):
                    # Do not descend into a signature directory or follow a symlink.
                    if name in subdirs:
                        subdirs.remove(name)
                    metadata.append(path)
                elif not path.is_symlink() and path.is_file():
                    mode = path.stat()
                    with path.open('rb') as stream:
                        signed = has_code_signature(stream, mode.st_size)
                    if signed:
                        subprocess.run(['xcrun', 'codesign_allocate', '-r', '-i',
                                        path, '-o', unsigned], check=True)
                        unsigned.chmod(stat.S_IMODE(mode.st_mode))
                        unsigned.replace(path)
                        print(f'Removed embedded code signature: {relative}', flush=True)

    for path in metadata:
        if path.is_symlink() or path.is_file():
            path.unlink()
        elif path.is_dir() and path.resolve().is_relative_to(root):
            shutil.rmtree(path)
        else:
            raise ValueError(f'unexpected signing metadata path: {path.relative_to(root)}')


def verify(ipa):
    with zipfile.ZipFile(ipa) as archive:
        info = plistlib.loads(archive.read(str(APP / 'Info.plist')))
        if info.get('CFBundleSupportedPlatforms') != ['iPhoneOS']:
            raise ValueError('expected a physical iOS device build, not a simulator app')
        executable = info.get('CFBundleExecutable')
        if not executable or '/' in executable or not archive.getinfo(str(APP / executable)).file_size:
            raise ValueError('IPA is missing its app executable')

        residues = []
        for entry in archive.infolist():
            path = PurePosixPath(entry.filename)
            if not path.is_relative_to(APP):
                continue
            if is_signature_metadata(path):
                residues.append(f'{path}: signing metadata')
            elif not entry.is_dir():
                with archive.open(entry) as stream:
                    try:
                        if has_code_signature(stream, entry.file_size):
                            residues.append(f'{path}: LC_CODE_SIGNATURE')
                    except ValueError as exc:
                        raise ValueError(f'{path}: {exc}') from exc
        if residues:
            raise ValueError('signing data remains in the IPA:\n' + '\n'.join(residues))
        if bad_entry := archive.testzip():
            raise ValueError(f'corrupt IPA entry: {bad_entry}')
    print('Verified device IPA: no embedded code signatures, signature resources or profiles.')


if __name__ == '__main__':
    actions = {'strip': strip_signing_data, 'verify': verify}
    if len(sys.argv) != 3 or sys.argv[1] not in actions:
        sys.exit('Usage: ios-unsigned.py (strip STAGED_APP | verify IPA)')
    try:
        actions[sys.argv[1]](sys.argv[2])
    except (KeyError, ValueError, OSError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        sys.exit(str(error))

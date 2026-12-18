import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

import verify_runtime


MPV = 'Mpv.framework/Mpv'
SCALE = 'Swscale.framework/Swscale'
OVERLAY = '@rpath/SwiftCoreMedia.framework/SwiftCoreMedia'
SYSTEM = '/System/Library/Frameworks/CoreMedia.framework/CoreMedia'
IPA_PREFIX = 'Payload/Runner.app/Frameworks/'
DSP_MARKERS = (b'-bloomee-dsp4\0bloomee-dsp\0Bloomee PCM effects (DSP ABI 4)\0'
               b'crossfeed\0differential\0viper\0')


def arm64_dylib(*loads):
    commands = bytearray()
    for command, name in loads:
        name = name.encode() + b'\0'
        name += b'\0' * (-len(name) % 8)
        commands += struct.pack('<6I', command, 24 + len(name), 24, 0, 0, 0) + name
    return (struct.pack('<8I', 0xFEEDFACF, 0x0100000C, 0, 6, len(loads), len(commands), 0, 0)
            + commands + DSP_MARKERS)


def binaries(overlay_command):
    extra = ((overlay_command, OVERLAY),) if overlay_command else ()
    return {
        MPV: arm64_dylib((0xC, '@rpath/' + SCALE)),
        SCALE: arm64_dylib((0xC, SYSTEM), *extra),
    }


class IosRuntimeTest(unittest.TestCase):
    def setUp(self):
        instance = tempfile.TemporaryDirectory()
        self.addCleanup(instance.cleanup)
        self.root = Path(instance.name)

    def write_xcframeworks(self, items):
        for entry, payload in items.items():
            framework, executable = entry.split('/')
            target = self.root / f'{executable}.xcframework' / 'ios-arm64' / framework / executable
            target.parent.mkdir(parents=True)
            target.write_bytes(payload)

    def write_ipa(self, items):
        path = self.root / 'app.ipa'
        with zipfile.ZipFile(path, 'w') as archive:
            for name, payload in items.items():
                archive.writestr(IPA_PREFIX + name, payload)
        return path

    def test_staging_rejects_unbundled_transitive_framework(self):
        self.write_xcframeworks(binaries(0xC))
        with self.assertRaisesRegex(SystemExit, r'Swscale.*Library not loaded: @rpath/SwiftCoreMedia'):
            verify_runtime.verify_ios_runtime(self.root)

    def test_accepts_system_and_optional_dependencies(self):
        items = binaries(verify_runtime.LC_LOAD_WEAK_DYLIB)
        self.write_xcframeworks(items)
        verify_runtime.verify_ios_runtime(self.root)
        verify_runtime.verify_ipa(self.write_ipa(items))

    def test_export_rejects_unbundled_transitive_framework(self):
        path = self.write_ipa(binaries(0xC))
        with self.assertRaisesRegex(SystemExit, r'Swscale.*Library not loaded: @rpath/SwiftCoreMedia'):
            verify_runtime.verify_ipa(path)


if __name__ == '__main__':
    unittest.main()

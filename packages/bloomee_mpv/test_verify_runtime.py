import struct
import subprocess
import sys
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
               b'crossfeed\0differential\0viper\0bloomee-spectrum\0')
VIPER3_MARKERS = DSP_MARKERS.replace(b'-bloomee-dsp4\0', b'-bloomee-dsp4-viper3\0')
STEAM_MARKERS = (DSP_MARKERS.replace(b'-bloomee-dsp4\0', b'-bloomee-dsp4-viper3-steam-audio1\0')
                 + b'source-distance-cm\0stereo-angle\0sofa-file\0bloomee-steam-audio\0')
ABI = 'arm64-v8a'
ANDROID_MPV = f'lib/{ABI}/libmpv.so'
ANDROID_PHONON = f'lib/{ABI}/libphonon.so'
PHONON_SYMBOLS = (b'iplHRTFCreate\0iplBinauralEffectApply\0'
                  b'iplAmbisonicsBinauralEffectApply\0iplDirectEffectApply\0'
                  b'iplAirAbsorptionCalculate\0')


class RuntimeMarkerTest(unittest.TestCase):
    def test_catalog_advertisement_requires_the_option_and_both_libraries(self):
        partial = STEAM_MARKERS.replace(b'-viper3-steam', b'-viper3-catalog1-steam')
        with self.assertRaisesRegex(SystemExit, 'incomplete native effect catalog'):
            verify_runtime.verify(partial, 'partial catalog', require_expanded=True)
        complete = partial + b'catalog\0airwindows.purestconsole4\0daisysp.autowah\0'
        self.assertTrue(verify_runtime.verify(complete, 'catalog with Steam Audio',
                                             require_expanded=True, require_steam_audio=True))
        self.assertTrue(verify_runtime.verify(
            partial + b'catalog\0', 'external DSP library', require_expanded=True,
            catalog_library=b'airwindows.purestconsole4\0daisysp.autowah\0'))

    def test_packaging_requires_viper_oversampling_support(self):
        v2 = DSP_MARKERS.replace(b'-bloomee-dsp4\0', b'-bloomee-dsp4-viper2\0')
        verify_runtime.verify(v2, 'older runtime')
        with self.assertRaisesRegex(SystemExit, 'missing ViPER oversampling runtime marker'):
            verify_runtime.verify(v2, 'old package', require_expanded=True)
        verify_runtime.verify(VIPER3_MARKERS, 'current package', require_expanded=True)

    def test_release_runtime_requires_the_output_tap_not_just_the_version(self):
        previous = STEAM_MARKERS.replace(b'bloomee-spectrum\0', b'')
        with self.assertRaisesRegex(SystemExit, 'missing bloomee-spectrum'):
            verify_runtime.verify(previous, 'stale runtime', require_expanded=True,
                                  require_steam_audio=True)

    def test_requires_both_steam_version_and_registered_filter(self):
        self.assertTrue(verify_runtime.verify(STEAM_MARKERS, 'preview', require_expanded=True,
                                             require_steam_audio=True))
        for markers in (VIPER3_MARKERS, STEAM_MARKERS.removesuffix(b'bloomee-steam-audio\0')):
            with self.assertRaisesRegex(SystemExit, 'missing Steam Audio runtime marker or native filter'):
                verify_runtime.verify(markers, 'preview', require_steam_audio=True)

    def test_release_rejects_basic_steam_audio_without_advanced_options(self):
        basic = STEAM_MARKERS.replace(b'source-distance-cm\0', b'')
        self.assertTrue(verify_runtime.verify(basic, 'older runtime'))
        with self.assertRaisesRegex(SystemExit, 'missing Steam Audio advanced options'):
            verify_runtime.verify(basic, 'stale runtime', require_steam_audio=True)

    def test_release_requires_both_stereo_sources_and_sofa(self):
        for option in (b'stereo-angle\0', b'sofa-file\0'):
            old = STEAM_MARKERS.replace(option, b'')
            self.assertTrue(verify_runtime.verify(old, 'previous runtime'))
            with self.assertRaisesRegex(SystemExit, 'stereo sources or SOFA HRTF'):
                verify_runtime.verify(old, 'stale runtime', require_steam_audio=True)


def elf(machine, data=b''):
    ident = b'\x7fELF\x02\x01\x01' + b'\0' * 9
    return ident + struct.pack('<HH', 3, machine) + b'\0' * 44 + data


class AndroidRuntimeTest(unittest.TestCase):
    def setUp(self):
        instance = tempfile.TemporaryDirectory()
        self.addCleanup(instance.cleanup)
        self.root = Path(instance.name)
        self.steam_mpv = elf(183, STEAM_MARKERS + b'libphonon.so\0')
        self.phonon = elf(183, PHONON_SYMBOLS)

    def archive(self, items, name='app.apk'):
        path = self.root / name
        with zipfile.ZipFile(path, 'w') as bundle:
            for entry, payload in items.items():
                bundle.writestr(entry, payload)
        return path

    def test_replacement_keeps_stock_jni_helpers_and_includes_the_matching_sdk(self):
        helper = f'lib/{ABI}/libhelper.so'
        stock = self.archive({ANDROID_MPV: elf(183), helper: b'keep this'}, 'stock.jar')
        library, phonon = self.root / 'libmpv.so', self.root / 'libphonon.so'
        library.write_bytes(self.steam_mpv)
        phonon.write_bytes(self.phonon)
        output = self.root / 'staged.jar'
        verify_runtime.replace_jar(stock, library, ABI, output, steam_library=phonon)
        with zipfile.ZipFile(output) as bundle:
            self.assertEqual(bundle.read(helper), b'keep this')
            self.assertEqual(bundle.read(ANDROID_PHONON), self.phonon)
        verify_runtime.verify_apk(output, (ABI,), require_steam_audio=True)
        with self.assertRaisesRegex(SystemExit, 'requires libphonon.so'):
            verify_runtime.replace_jar(stock, library, ABI, output)

    def test_verify_apk_rejects_a_missing_or_wrong_abi_sdk(self):
        missing_decoder = PHONON_SYMBOLS.replace(b'iplAmbisonicsBinauralEffectApply\0', b'')
        for phonon, error in ((None, 'expected 1'), (elf(62, PHONON_SYMBOLS), 'not arm64-v8a'),
                              (elf(183, missing_decoder), 'missing Steam Audio SDK symbols'),
                              (elf(183), 'missing Steam Audio SDK symbols')):
            with self.subTest(error=error):
                entries = {ANDROID_MPV: self.steam_mpv}
                if phonon is not None:
                    entries[ANDROID_PHONON] = phonon
                with self.assertRaisesRegex(SystemExit, error):
                    verify_runtime.verify_apk(self.archive(entries), (ABI,), require_steam_audio=True)

    def test_rejects_a_marker_without_linkage_and_unexpected_preview_libraries(self):
        no_link = {ANDROID_MPV: elf(183, STEAM_MARKERS), ANDROID_PHONON: self.phonon}
        with self.assertRaisesRegex(SystemExit, 'marker and libphonon.so link disagree'):
            verify_runtime.verify_apk(self.archive(no_link), (ABI,), require_steam_audio=True)
        base = {ANDROID_MPV: elf(183, VIPER3_MARKERS)}
        verify_runtime.verify_apk(self.archive(base), (ABI,))
        with self.assertRaisesRegex(SystemExit, 'missing Steam Audio'):
            verify_runtime.verify_apk(self.archive(base), (ABI,), require_steam_audio=True)
        with self.assertRaisesRegex(SystemExit, 'unexpected libphonon.so entries'):
            verify_runtime.verify_apk(self.archive({**base, 'lib/x86_64/libphonon.so': b'stale'}), (ABI,))

    def test_release_apk_command_requires_steam_audio(self):
        command = [sys.executable, verify_runtime.__file__, 'apk']
        apk = self.archive({ANDROID_MPV: elf(183, VIPER3_MARKERS)})
        missing = subprocess.run([*command, str(apk), ABI], capture_output=True, text=True)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn('missing Steam Audio', missing.stderr)
        apk = self.archive({ANDROID_MPV: self.steam_mpv, ANDROID_PHONON: self.phonon})
        complete = subprocess.run([*command, str(apk), ABI], capture_output=True, text=True)
        self.assertEqual(complete.returncode, 0, complete.stderr)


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
        MPV: arm64_dylib((0xC, '@rpath/' + SCALE)) + b'AudioUnit (iOS)\0',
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
            target.parent.mkdir(parents=True, exist_ok=True)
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

    def test_staging_and_export_reject_per_deck_audio_session_deactivation(self):
        items = binaries(None)
        items[MPV] += b'setActive:withOptions:error:\0'
        self.write_xcframeworks(items)
        with self.assertRaisesRegex(SystemExit, 'deactivates the shared iOS audio session'):
            verify_runtime.verify_ios_runtime(self.root)
        with self.assertRaisesRegex(SystemExit, 'deactivates the shared iOS audio session'):
            verify_runtime.verify_ipa(self.write_ipa(items))

    def test_steam_preview_requires_capability_in_framework_and_ipa(self):
        items = binaries(None)
        items[MPV] += VIPER3_MARKERS
        self.write_xcframeworks(items)
        with self.assertRaisesRegex(SystemExit, 'missing Steam Audio'):
            verify_runtime.verify_ios_runtime(self.root, require_steam_audio=True)
        with self.assertRaisesRegex(SystemExit, 'missing Steam Audio'):
            verify_runtime.verify_ipa(self.write_ipa(items), require_steam_audio=True)
        items[MPV] += STEAM_MARKERS
        self.write_xcframeworks(items)
        verify_runtime.verify_ios_runtime(self.root, require_expanded=True, require_steam_audio=True)
        verify_runtime.verify_ipa(self.write_ipa(items), require_expanded=True, require_steam_audio=True)

    def test_release_ipa_command_requires_steam_audio(self):
        command = [sys.executable, verify_runtime.__file__, 'ipa']
        items = binaries(None)
        items[MPV] += VIPER3_MARKERS
        missing = subprocess.run([*command, str(self.write_ipa(items))], capture_output=True, text=True)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn('missing Steam Audio', missing.stderr)
        items[MPV] += STEAM_MARKERS
        complete = subprocess.run([*command, str(self.write_ipa(items))], capture_output=True, text=True)
        self.assertEqual(complete.returncode, 0, complete.stderr)


class WindowsPackagesTest(unittest.TestCase):
    def setUp(self):
        instance = tempfile.TemporaryDirectory()
        self.addCleanup(instance.cleanup)
        self.root = Path(instance.name)
        self.runtime = self.root / 'runtime'
        self.runtime.mkdir()
        self.payload = {name: self.pe() for name in (
            'bloomee.exe', 'rust_lib_bloomee.dll', 'flutter_windows.dll', 'libmpv-2.dll')}
        (self.runtime / 'libmpv-2.dll').write_bytes(self.payload['libmpv-2.dll'])

    @staticmethod
    def pe(machine=0x8664):
        image = bytearray(90)
        image[:2] = b'MZ'
        struct.pack_into('<I', image, 0x3c, 64)
        struct.pack_into('<4sH', image, 64, b'PE\0\0', machine)
        struct.pack_into('<H', image, 88, 0x20b)
        return bytes(image)

    def package(self, name, payload):
        path = self.root / name
        with zipfile.ZipFile(path, 'w') as archive:
            for entry, data in payload.items():
                archive.writestr(entry, data)
        return path

    def test_accepts_portable_zip_without_msix(self):
        portable = self.package('app.zip', self.payload)
        result = subprocess.run([sys.executable, verify_runtime.__file__, 'windows-packages',
                                 str(portable), str(self.runtime)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_portable_zip_with_non_x64_executable(self):
        portable = self.package('app.zip', self.payload | {'bloomee.exe': self.pe(0xaa64)})
        with self.assertRaisesRegex(SystemExit, 'expected an x64 PE image'):
            verify_runtime.verify_windows_packages(portable, self.runtime)

    def test_compares_msix_with_portable_when_requested(self):
        portable = self.package('app.zip', self.payload)
        msix = self.package('app.msix', self.payload)
        verify_runtime.verify_windows_packages(portable, self.runtime, msix_path=msix)
        msix = self.package('app.msix', self.payload | {'bloomee.exe': self.pe() + b'different'})
        with self.assertRaisesRegex(SystemExit, 'ZIP/MSIX runtime payloads differ'):
            verify_runtime.verify_windows_packages(portable, self.runtime, msix_path=msix)


if __name__ == '__main__':
    unittest.main()

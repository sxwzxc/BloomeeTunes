"""Verify that the patched libmpv sends Rust-processed samples to audio out."""

import array
import ctypes as c
import math
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import time
import wave


RATE = 48_000
VIPER = '6/25/50;7/0/20'
DSP = ('scaletempo2,bloomee-dsp=preset=4:mix=85:room=0:width=65:crossfeed=2:'
       f'bassdb=5:compress=45:response=220:viper=%{len(VIPER)}%{VIPER}')
HALL = 'scaletempo2,bloomee-dsp=preset=4:mix=100'
LIMITER = '12/0/-90/600/60;13/-30'
PRE_GAIN = 'volume=volume=-12dB:precision=float'


class DspSettingsV2(c.Structure):
    _fields_ = [('preset', c.c_uint32), ('mix', c.c_float), ('room', c.c_float),
                ('surround', c.c_uint32), ('strength', c.c_float), ('bass_db', c.c_float),
                ('compression', c.c_float), ('response_ms', c.c_uint32)]


class DspSettingsV3(c.Structure):
    _fields_ = [('base', DspSettingsV2), ('width', c.c_float),
                ('crossfeed', c.c_uint32), ('_differential', c.c_float)]


class Event(c.Structure):
    _fields_ = [('id', c.c_int), ('error', c.c_int), ('reply', c.c_uint64),
                ('data', c.c_void_p)]


class EndFile(c.Structure):
    _fields_ = [('reason', c.c_int), ('error', c.c_int)]


class LogMessage(c.Structure):
    _fields_ = [('prefix', c.c_char_p), ('level', c.c_char_p), ('text', c.c_char_p)]


def bind(lib, name, result, *args):
    function = getattr(lib, name)
    function.argtypes = args
    function.restype = result
    return function


class Mpv:
    def __init__(self, library):
        lib = c.CDLL(str(library))
        self.create = bind(lib, 'mpv_create', c.c_void_p)
        self.initialize = bind(lib, 'mpv_initialize', c.c_int, c.c_void_p)
        self.set_option = bind(lib, 'mpv_set_option_string', c.c_int, c.c_void_p,
                               c.c_char_p, c.c_char_p)
        self.command = bind(lib, 'mpv_command', c.c_int, c.c_void_p,
                            c.POINTER(c.c_char_p))
        self.wait = bind(lib, 'mpv_wait_event', c.POINTER(Event), c.c_void_p, c.c_double)
        self.logs = bind(lib, 'mpv_request_log_messages', c.c_int, c.c_void_p, c.c_char_p)
        self.get_string = bind(lib, 'mpv_get_property_string', c.c_void_p, c.c_void_p, c.c_char_p)
        self.set_string = bind(lib, 'mpv_set_property_string', c.c_int, c.c_void_p,
                               c.c_char_p, c.c_char_p)
        self.free = bind(lib, 'mpv_free', None, c.c_void_p)
        self.destroy = bind(lib, 'mpv_terminate_destroy', None, c.c_void_p)

    def property(self, handle, name):
        value = self.get_string(handle, name.encode())
        assert value, f'Cannot read {name}'
        try:
            return c.string_at(value).decode()
        finally:
            self.free(value)

    def invoke(self, handle, *args):
        argv = (c.c_char_p * (len(args) + 1))(*(os.fsencode(arg) for arg in args), None)
        return self.command(handle, argv)

    def render(self, source, destination, *, af='', speed=1.0, on_loaded=None):
        handle = self.create()
        assert handle, 'mpv_create failed'
        logs = []
        try:
            options = {
                'config': 'no', 'terminal': 'no', 'idle': 'yes', 'untimed': 'yes',
                'ao': 'pcm', 'ao-pcm-file': str(destination), 'ao-pcm-waveheader': 'no',
                'audio-format': 'float', 'audio-channels': 'stereo',
                'audio-pitch-correction': 'yes', 'speed': str(speed), 'af': af,
            }
            if on_loaded:
                options['pause'] = 'yes'
            for key, value in options.items():
                assert self.set_option(handle, key.encode(), value.encode()) >= 0, key
            assert self.initialize(handle) >= 0
            assert self.logs(handle, b'error') >= 0
            assert self.invoke(handle, 'loadfile', source) >= 0
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                event = self.wait(handle, 0.25).contents
                if event.id == 2:
                    message = c.cast(event.data, c.POINTER(LogMessage)).contents.text
                    logs.append(message.decode(errors='replace').strip())
                if event.id == 8 and on_loaded:
                    on_loaded(handle)
                    on_loaded = None
                    assert self.invoke(handle, 'set', 'pause', 'no') >= 0
                if event.id == 7:
                    end = c.cast(event.data, c.POINTER(EndFile)).contents
                    assert end.reason == 0 and not logs, (end.reason, end.error, logs)
                    break
            else:
                raise AssertionError(f'mpv did not reach EOF: {logs}')
        finally:
            self.destroy(handle)

        samples = array.array('f')
        samples.frombytes(destination.read_bytes())
        assert samples and all(math.isfinite(sample) for sample in samples)
        return samples


def write_fixture(path, pcm):
    with wave.open(str(path), 'wb') as output:
        output.setparams((2, 2, RATE, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())


def direct_dsp(library, dry, *, viper=VIPER, active=True, catalog=None):
    lib = c.CDLL(str(library))
    create = bind(lib, 'bloomee_dsp_create', c.c_void_p, c.c_uint32)
    configure = bind(lib, 'bloomee_dsp_configure_v4', c.c_int32, c.c_void_p,
                     c.POINTER(DspSettingsV3), c.c_char_p)
    version = bind(lib, 'bloomee_dsp_abi_version', c.c_uint32)
    viper_version = bind(lib, 'bloomee_dsp_viper_version', c.c_uint32)
    reset = bind(lib, 'bloomee_dsp_reset', c.c_int32, c.c_void_p)
    process = bind(lib, 'bloomee_dsp_process', c.c_int32, c.c_void_p,
                   c.POINTER(c.c_float), c.c_size_t)
    destroy = bind(lib, 'bloomee_dsp_destroy', None, c.c_void_p)
    handle = create(RATE)
    assert handle and version() == 4 and viper_version() >= 3
    try:
        settings = DspSettingsV3(DspSettingsV2(4, 0.85, 0, 0, 0, 5, 0.45, 220),
                                 0.65, 2, 0)
        if not active:
            settings = DspSettingsV3(DspSettingsV2(0, 0, 0, 0, 0, 0, 0, 220),
                                     0.5, 0, 0)
        assert configure(handle, c.byref(settings), viper.encode('ascii')) == 0
        assert reset(handle) == 0
        if catalog is not None:
            rack = bind(lib, 'bloomee_dsp_configure_catalog', c.c_int32, c.c_void_p, c.c_char_p)
            assert rack(handle, catalog.encode('ascii')) == 0
        samples = (c.c_float * len(dry)).from_buffer_copy(dry)
        assert process(handle, samples, len(samples) // 2) == 0
        return samples
    finally:
        destroy(handle)


def verify_spectrum(mpv, work):
    # Two timed null outputs exercise the real queue without using audio hardware.
    source = work / 'spectrum.wav'

    def tone(hz, seconds):
        cycle = array.array('h', (round(16384 * math.sin(math.tau * hz * (n // 2) / RATE))
                                  for n in range(2 * RATE)))
        return cycle * seconds

    write_fixture(source, tone(440, 10) + tone(2400, 3) + tone(440, 7))
    dry, wet = mpv.create(), mpv.create()
    assert dry and wet

    def read(deck):
        return mpv.property(deck, 'bloomee-spectrum')

    def steady(deck, *, treble=False):
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            value = read(deck)
            if value != 'v1':
                assert value.startswith('v1:') and len(value) == 355, value
                frame = bytes.fromhex(value[3:])
                assert frame.hex() == value[3:]
                bands = frame[:48]
                if max(bands) > 170 and (bands.index(max(bands)) > 20) == treble:
                    return max(abs(x - 128) for x in frame[48:])
            time.sleep(0.025)
        raise AssertionError(f'Missing spectrum for treble={treble}: {value}')

    try:
        front = f'lavfi=graph=%{len(PRE_GAIN)}%{PRE_GAIN}'
        for deck, fmt, af in ((dry, 's16', ''), (wet, 'floatp', front)):
            opts = {'config': 'no', 'terminal': 'no', 'idle': 'yes', 'ao': 'null',
                    'volume': '30', 'speed': '1.5', 'audio-pitch-correction': 'no',
                    'audio-buffer': '0.4', 'audio-format': fmt, 'af': af}
            for key, value in opts.items():
                assert mpv.set_option(deck, key.encode(), value.encode()) >= 0, key
            assert mpv.initialize(deck) >= 0
            assert read(deck) == 'v1'
            assert mpv.set_string(deck, b'bloomee-spectrum', b'v1') < 0
            assert mpv.invoke(deck, 'loadfile', source) >= 0
            # The volume fader is not applied here; -12 dB in the graph is.
            peak = steady(deck)
            assert mpv.property(deck, 'audio-out-params/format') == fmt
            assert abs(peak - (16 if af else 64)) <= 2, (fmt, peak)

        assert mpv.invoke(wet, 'seek', '11', 'absolute+exact') >= 0
        steady(wet, treble=True)
        # The tone drops back to 440 Hz at 13 s. It must follow the audible
        # position at 1.5x, not the end of the >400 ms output queue.
        steady(wet)
        position = float(mpv.property(wet, 'audio-pts'))
        assert 12.9 <= position < 13.25, position
        steady(dry)  # The other deck has independent history.
        for key in (b'pause', b'mute'):
            assert mpv.set_string(dry, key, b'yes') >= 0
            assert read(dry) == 'v1'
            assert mpv.set_string(dry, key, b'no') >= 0
            steady(dry)
        time.sleep(0.9)
        assert read(dry) == 'v1'  # Expired leases must never replay stale audio.
        steady(dry)
        assert mpv.invoke(dry, 'stop') >= 0
        assert read(dry) == 'v1'
        # This entire clip fits in the output queue before playback begins.
        # A visible canvas must receive the first audio, not just later writes.
        short = work / 'start.wav'
        write_fixture(short, tone(110, 1)[:int(RATE * 0.6)])
        assert mpv.set_string(dry, b'gapless-audio', b'no') >= 0
        assert mpv.set_string(dry, b'speed', b'1') >= 0
        assert read(dry) == 'v1'
        assert mpv.invoke(dry, 'loadfile', short) >= 0
        steady(dry)
        assert mpv.invoke(dry, 'stop') >= 0
        assert read(dry) == 'v1'
        # Keep the actual output 5.1. A center-only passage and an LFE-only
        # passage must both be detected without inserting a stereo filter.
        surround = work / 'surround.wav'
        samples = array.array('h')
        for channel, hz in ((2, 2400), (3, 80)):
            for x in tone(hz, 3)[::2]:
                frame = [0] * 6
                frame[channel] = x
                samples.extend(frame)
        with wave.open(str(surround), 'wb') as output:
            output.setparams((6, 2, RATE, 0, 'NONE', 'not compressed'))
            output.writeframes(samples.tobytes())
        assert mpv.set_string(dry, b'audio-channels', b'5.1') >= 0
        assert mpv.invoke(dry, 'loadfile', surround) >= 0
        steady(dry, treble=True)
        assert mpv.property(dry, 'audio-out-params/channel-count') == '6'
        assert mpv.invoke(dry, 'seek', '3.5', 'absolute+exact') >= 0
        steady(dry)
        print('Live output spectrum: post-effect timing, two decks, seek, pause, mute, lease, stop and 5.1 passed.')
    finally:
        mpv.destroy(dry)
        mpv.destroy(wet)


def verify(runtime):
    with os.add_dll_directory(str(runtime)), TemporaryDirectory() as temp:
        mpv = Mpv(runtime / 'libmpv-2.dll')
        work = Path(temp)
        verify_spectrum(mpv, work)
        impulse = work / 'impulse.wav'
        pcm = array.array('h', (0 for _ in range(2 * RATE)))
        pcm[2_400] = 16_384
        write_fixture(impulse, pcm)

        dry = mpv.render(impulse, work / 'dry.raw')
        hall = mpv.render(impulse, work / 'hall.raw', af=HALL)
        assert hall[2400] == dry[2400] == 0.5
        assert sum(x * x for x in hall[7_200:]) > 0.001
        wet = mpv.render(impulse, work / 'wet.raw', af=DSP)
        assert len(dry) == len(wet) == len(pcm)
        assert sum(abs(x) for x in dry) == 0.5
        assert sum(x * x for x in wet[3_000:]) > 1e-5
        expected = direct_dsp(runtime / 'bloomee_dsp.dll', dry)
        assert max(abs(a - b) for a, b in zip(wet, expected)) < 1e-6
        limited = mpv.render(impulse, work / 'limited.raw',
                             af=f'scaletempo2,bloomee-dsp=viper=%{len(LIMITER)}%{LIMITER}')
        expected = direct_dsp(runtime / 'bloomee_dsp.dll', dry, viper=LIMITER, active=False)
        assert max(abs(a - b) for a, b in zip(limited, expected)) < 1e-6
        assert abs(max(limited) - 10 ** (-12 / 20)) < 1e-6

        front = f'lavfi=graph=%{len(PRE_GAIN)}%{PRE_GAIN}'
        trimmed = mpv.render(impulse, work / 'pre-gain.raw', af=front)
        assert abs(max(trimmed) - 0.12559432) < 1e-6
        protected = mpv.render(impulse, work / 'pre-gain-limited.raw',
                               af=f'{front},scaletempo2,bloomee-dsp=viper=%{len(LIMITER)}%{LIMITER}')
        # -12 dB input, +6 dB output gain and -3 dB fine volume; no limiting.
        assert abs(max(protected) - 0.1774067) < 1e-6
        print('Global input gain attenuates the PCM before the Rust limiter.')

        oversampling = '10/150;9/2;34/4'
        viper_af = f'bloomee-dsp=viper=%{len(oversampling)}%{oversampling}'
        bandlimited = mpv.render(impulse, work / 'oversampled.raw', af=viper_af)
        expected = direct_dsp(runtime / 'bloomee_dsp.dll', dry,
                              viper=oversampling, active=False)
        baseline = direct_dsp(runtime / 'bloomee_dsp.dll', dry,
                              viper='10/150;9/2', active=False)
        assert len(dry) == len(bandlimited)
        assert max(abs(a - b) for a, b in zip(bandlimited, expected)) < 1e-6
        assert max(abs(a - b) for a, b in zip(baseline, expected)) > 1e-3
        print('4x tube/analog PCM matches the independent Rust processor.')

        dsp_library = runtime / 'bloomee_dsp.dll'
        if hasattr(c.CDLL(str(dsp_library)), 'bloomee_dsp_configure_catalog'):
            rack = 'airwindows.bitshiftgain=0.46875;daisysp.delayline=0/0/1'
            options = f'bloomee-dsp=catalog=%{len(rack)}%{rack}'
            effects = mpv.render(impulse, work / 'catalog.raw', af=options)
            expected = direct_dsp(dsp_library, dry, viper='', active=False, catalog=rack)
            assert len(effects) == len(dry)
            assert max(abs(a - b) for a, b in zip(effects, expected)) < 1e-6
            assert effects[2400] == 0 and 0.05 < max(effects) < 0.5
            print('An Airwindows + DaisySP rack matches the native PCM output.')

        eq_source = work / 'near-full-scale.wav'
        signal = array.array('h', (round(23593 * math.sin(math.tau * 1000 * (n // 2) / RATE))
                                   for n in range(2 * RATE)))
        write_fixture(eq_source, signal)
        eq = 'equalizer=f=1000:t=o:w=1.25:g=12.00'
        compensate = '12/2/-1/600/-120'  # Bypass the limiter and undo the EQ gain.
        af = (f'format=format=floatp,lavfi=graph=%{len(eq)}%{eq},'
              f'bloomee-dsp=viper=%{len(compensate)}%{compensate}')
        eq_pcm = mpv.render(eq_source, work / 'float-eq.raw', af=af)
        # A 16-bit EQ clipped this fixture before compensation, to about 0.25.
        assert len(eq_pcm) == len(signal)
        assert abs(max(eq_pcm[RATE:]) - 0.72) < 0.001
        print('Float32 input prevents integer clipping inside the built-in EQ.')

        if ffmpeg := shutil.which('ffmpeg'):
            lossless = work / 'impulse.flac'
            subprocess.run([ffmpeg, '-v', 'error', '-i', str(impulse), str(lossless)], check=True)
            flac_hall = mpv.render(lossless, work / 'flac-hall.raw', af=HALL)
            assert flac_hall == hall
            flac_limited = mpv.render(lossless, work / 'flac-limited.raw',
                                     af=f'scaletempo2,bloomee-dsp=viper=%{len(LIMITER)}%{LIMITER}')
            assert flac_limited == limited
            print('FLAC and WAV produce the same processed PCM.')

        tone = work / 'tone.wav'
        tone_pcm = array.array('h', (int(6000 * math.sin(2 * math.pi * 440 * (n // 2) / RATE))
                                     for n in range(3 * len(pcm))))
        write_fixture(tone, tone_pcm)
        for speed in (0.75, 1.5):
            adjusted = mpv.render(tone, work / f'speed-{speed}.raw', af=DSP, speed=speed)
            assert abs(len(adjusted) / len(tone_pcm) - 1 / speed) < 0.07
            middle = adjusted[RATE:2 * RATE:2]
            crossings = sum(a <= 0 < b for a, b in zip(middle, middle[1:]))
            assert abs(crossings * 2 - 440) < 15, (speed, crossings)
        print('PCM matches the Rust ABI; direct level, tail, dynamics, length and pitch passed.')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python test_windows_pcm.py RUNTIME_DIRECTORY')
    verify(Path(sys.argv[1]).resolve(strict=True))

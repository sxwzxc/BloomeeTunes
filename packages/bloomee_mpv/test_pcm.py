"""Verify that the patched libmpv sends Rust-processed samples to audio out."""

import array
from contextlib import nullcontext
import ctypes as c
import math
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import time
import wave


RATE = 48_000
DSP = 'bloomee-dsp=mix=85:room=70:surround=2:strength=60'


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
        self.destroy = bind(lib, 'mpv_terminate_destroy', None, c.c_void_p)

    def render(self, source, destination, *, af='', speed=1.0):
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
            for key, value in options.items():
                assert self.set_option(handle, key.encode(), value.encode()) >= 0, key
            assert self.initialize(handle) >= 0
            assert self.logs(handle, b'error') >= 0
            args = (c.c_char_p * 3)(b'loadfile', os.fsencode(source), None)
            assert self.command(handle, args) >= 0
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                event = self.wait(handle, 0.25).contents
                if event.id == 2:
                    message = c.cast(event.data, c.POINTER(LogMessage)).contents.text
                    logs.append(message.decode(errors='replace').strip())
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


def direct_dsp(library, dry):
    lib = c.CDLL(str(library))
    create = bind(lib, 'bloomee_dsp_create', c.c_void_p, c.c_uint32)
    configure = bind(lib, 'bloomee_dsp_configure', c.c_int32, c.c_void_p,
                     c.c_float, c.c_float, c.c_uint32, c.c_float)
    reset = bind(lib, 'bloomee_dsp_reset', c.c_int32, c.c_void_p)
    process = bind(lib, 'bloomee_dsp_process', c.c_int32, c.c_void_p,
                   c.POINTER(c.c_float), c.c_size_t)
    destroy = bind(lib, 'bloomee_dsp_destroy', None, c.c_void_p)
    handle = create(RATE)
    assert handle
    try:
        assert configure(handle, 0.85, 0.70, 2, 0.60) == 0
        assert reset(handle) == 0
        samples = (c.c_float * len(dry)).from_buffer_copy(dry)
        assert process(handle, samples, len(samples) // 2) == 0
        return samples
    finally:
        destroy(handle)


def verify(runtime):
    windows = sys.platform == 'win32'
    library = 'libmpv-2.dll' if windows else 'libmpv.so.2'
    reference = 'bloomee_dsp.dll' if windows else 'libbloomee_dsp.so'
    dll_path = os.add_dll_directory(str(runtime)) if windows else nullcontext()
    with dll_path, TemporaryDirectory() as temp:
        mpv = Mpv(runtime / library)
        work = Path(temp)
        impulse = work / 'impulse.wav'
        pcm = array.array('h', (0 for _ in range(2 * RATE)))
        pcm[2_400] = 16_384
        write_fixture(impulse, pcm)

        dry = mpv.render(impulse, work / 'dry.raw')
        wet = mpv.render(impulse, work / 'wet.raw', af=DSP)
        # Older ao_pcm versions can pad the last device block. Only accept
        # trailing digital silence, never missing samples or a shifted impulse.
        count = len(pcm)
        for name, rendered in (('bypass', dry), ('processed', wet)):
            assert len(rendered) >= count, (name, len(rendered), count)
            assert not any(rendered[count:]), (name, 'nonzero padding', len(rendered))
        dry, wet = dry[:count], wet[:count]
        assert sum(abs(x) for x in dry) == 0.5
        assert sum(x * x for x in wet[3_000:]) > 1e-5
        expected = direct_dsp(runtime / reference, dry)
        assert max(abs(a - b) for a, b in zip(wet, expected)) < 1e-6

        tone = work / 'tone.wav'
        tone_pcm = array.array('h', (int(6000 * math.sin(2 * math.pi * 440 * (n // 2) / RATE))
                                     for n in range(3 * len(pcm))))
        write_fixture(tone, tone_pcm)
        for speed in (0.75, 1.5):
            adjusted = mpv.render(tone, work / f'speed-{speed}.raw',
                                  af=f'scaletempo2,{DSP}', speed=speed)
            assert abs(len(adjusted) / len(tone_pcm) - 1 / speed) < 0.07, (speed, len(adjusted))
            middle = adjusted[RATE:2 * RATE:2]
            crossings = sum(a <= 0 < b for a, b in zip(middle, middle[1:]))
            assert abs(crossings * 2 - 440) < 15, (speed, crossings)
        print('PCM matches the Rust ABI; decay, output length and pitch checks passed.')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python test_pcm.py RUNTIME_DIRECTORY')
    verify(Path(sys.argv[1]).resolve(strict=True))

"""Render fixtures through the staged libmpv and Valve's actual HRTF library."""

import array
import math
import os
from pathlib import Path
import random
import sys
from tempfile import TemporaryDirectory
import wave

from test_windows_pcm import Mpv


def fixture(path, rate, level=12000):
    rng = random.Random(2026)
    pcm = array.array('h')
    for _ in range(4 * rate + 73):
        sample = rng.randint(-level, level)
        pcm.extend((sample, sample // 2))
    with wave.open(str(path), 'wb') as output:
        output.setparams((2, 2, rate, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())
    return len(pcm)


def steam(points, period=4):
    return f'bloomee-steam-audio=period={period}:points=%{len(points)}%{points}'


def powers(samples, rate, second):
    return tuple(sum(x * x for x in samples[2 * int(rate * (second - 0.12)) + ear:
                                            2 * int(rate * (second + 0.12)):2])
                 for ear in (0, 1))


def verify_clockwise_motion(mpv, work, rate, period):
    block = 256
    rng = random.Random(918273)
    motif = [rng.randint(-1100, 1100) for _ in range(block)]
    repeat = array.array('h', (x for x in motif for _ in range(2)))
    pcm = repeat * ((rate * period * 2 + block - 1) // block)
    source = work / 'repeated.wav'
    with wave.open(str(source), 'wb') as output:
        output.setparams((2, 2, rate, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())
    tempo = mpv.render(source, work / 'repeated-tempo.raw', af='scaletempo2')
    orbit = steam('0/0;90/0;180/0;-90/0', period)
    samples = mpv.render(source, work / 'clockwise.raw', af=f'scaletempo2,{orbit}')
    assert len(samples) == len(tempo)

    # The input is identical from block to block, so changes reflect the HRTF.
    stride = 2 * block
    start = rate // (4 * block) * stride
    worst, at = 0.0, 0
    for offset in range(start, len(samples) - stride + 1, stride):
        previous = samples[offset - stride:offset]
        current = samples[offset:offset + stride]
        delta = math.sqrt(sum((a - b)**2 for a, b in zip(current, previous)) /
                          sum(x*x for x in previous))
        if delta > worst:
            worst, at = delta, offset // 2
    seconds = (at + block / 2) / rate
    case = f'clockwise motion at {rate} Hz, {period}s per lap'
    assert worst < 0.25, f'{case}: HRTF changed by {worst:.3f} at {seconds:.3f}s'
    print(f'Steam Audio: {case}, maximum block change over two laps {worst:.3f}.')


def verify(runtime):
    with os.add_dll_directory(str(runtime)), TemporaryDirectory() as tmp:
        work = Path(tmp)
        mpv = Mpv(runtime / 'libmpv-2.dll')
        rate = 48000
        source = work / 'stereo.wav'
        samples = fixture(source, rate)

        def render(name, points=None):
            return mpv.render(source, work / f'{name}.raw', af=steam(points) if points else '')

        dry = render('off')
        left = render('left', '-90/0')
        right = render('right', '90/0')
        orbit = render('orbit', '0/0;90/0;180/0;-90/0')
        elevated = render('custom', '0/0;90/45;180/30;-90/-15')
        assert all(len(x) == samples for x in (dry, left, right, orbit, elevated))
        left_a, right_a = powers(left, rate, 1)
        left_b, right_b = powers(right, rate, 1)
        assert left_a > right_a * 1.2, (left_a, right_a)
        assert right_b > left_b * 1.2, (left_b, right_b)
        l1, r1 = powers(orbit, rate, 1)
        l3, r3 = powers(orbit, rate, 3)
        assert r1 > l1 * 1.2 and l3 > r3 * 1.2, (l1, r1, l3, r3)
        assert dry != orbit and elevated != orbit
        assert max(abs(x) for x in orbit) < 1.0
        print('Steam Audio: fixed directions, orbit, elevation and exact frame count passed.')
        verify_clockwise_motion(mpv, work, 48000, 8)
        verify_clockwise_motion(mpv, work, 44100, 3)

        def move_source(handle):
            assert mpv.invoke(handle, 'af-command', 'bloomee-steam-preview',
                              'point', '90/0') >= 0
            assert mpv.invoke(handle, 'af-command', 'bloomee-steam-preview',
                              'point', '-90/0;90/0') < 0

        preview = mpv.render(source, work / 'preview.raw',
                             af=f"@bloomee-steam-preview:{steam('-90/0')}:preview=yes",
                             on_loaded=move_source)
        assert len(preview) == samples
        left_preview, right_preview = powers(preview, rate, 2)
        assert right_preview > left_preview * 1.2, (left_preview, right_preview)
        print('Steam Audio: preview moved to the right ear without replacing the filter.')

        tempo_only = mpv.render(source, work / 'tempo.raw', af='scaletempo2')
        with_tempo = mpv.render(source, work / 'with-tempo.raw',
                               af=f"scaletempo2,{steam('90/0')}")
        assert len(with_tempo) == len(tempo_only)
        fixture(source, rate, level=31000)
        hot = render('near-full-scale', '90/0')
        assert 0.95 < max(abs(x) for x in hot) <= 0.980001
        print('Steam Audio: no additional samples lost after tempo, with stereo peak protection.')

        for other_rate in (44100, 96000):
            count = fixture(source, other_rate)
            result = render(f'orbit-{other_rate}', '0/0;90/0;180/0;-90/0')
            expected_rate = min(other_rate, 48000)
            assert abs(len(result) - count * expected_rate / other_rate) < 4
            l1, r1 = powers(result, expected_rate, 1)
            assert r1 > l1 * 1.2, (other_rate, l1, r1)
        print('Steam Audio: native 44.1 kHz and resampled 96 kHz passed.')


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('Usage: python test_steam_audio_pcm.py RUNTIME_DIRECTORY')
    verify(Path(sys.argv[1]).resolve(strict=True))

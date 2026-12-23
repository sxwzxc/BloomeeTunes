"""Render fixtures through the staged libmpv and Valve's actual HRTF library."""

import array
import math
import os
from pathlib import Path
import random
import shutil
import sys
from tempfile import TemporaryDirectory
import time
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


def repeated_signal(work, motif, rate, seconds):
    repeat = array.array('h', (x for x in motif for _ in range(2)))
    pcm = repeat * math.ceil(rate * seconds / len(motif))
    source = work / 'repeated.wav'
    with wave.open(str(source), 'wb') as output:
        output.setparams((2, 2, rate, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())
    return source


def verify_motion(mpv, work, rate, period, points, options=''):
    block = 256
    rng = random.Random(918273)
    motif = [rng.randint(-1100, 1100) for _ in range(block)]
    source = repeated_signal(work, motif, rate, 2 * period)
    tempo = mpv.render(source, work / 'repeated-tempo.raw', af='scaletempo2')
    samples = mpv.render(source, work / 'motion.raw', af=f'scaletempo2,{steam(points, period)}{options}')
    assert len(samples) == len(tempo)

    # Identical input blocks expose both jumps and a stuck direction, including
    # across the loop seam. Ignore only the startup transient and partial tail.
    stride = 2 * block
    worst, at = 0.0, 0
    stalled = longest = 0
    for offset in range(4 * stride, len(samples) - stride + 1, stride):
        previous = samples[offset - stride:offset]
        current = samples[offset:offset + stride]
        delta = math.sqrt(sum((a - b)**2 for a, b in zip(current, previous)) /
                          sum(x*x for x in previous))
        stalled = stalled + block if delta < 1e-5 else 0
        longest = max(longest, stalled)
        if delta > worst:
            worst, at = delta, offset // 2
    case = f'{points}{options} at {rate} Hz, {period}s per lap'
    assert longest < 0.03 * rate, f'{case}: motion stalled for {1000 * longest / rate:.1f} ms'
    assert worst < 0.07, f'{case}: block change {worst:.3f} at {at / rate:.3f}s'
    print(f'Steam Audio: {case}, max change {worst:.4f}, longest stall {1000 * longest / rate:.1f} ms.')


def verify_custom_route(mpv, work):
    # At 48 kHz this eight-second route has exactly 125 blocks per leg.
    rate, block = 48000, 256
    rng = random.Random(918273)
    source = repeated_signal(work, [rng.randint(-1100, 1100) for _ in range(block)], rate, 8)
    points = '170/0;-170/0;90/0;90/0;0/0;-90/0;0/90;0/-90;0/0;90/0;180/0;180/0'
    samples = mpv.render(source, work / 'custom-route.raw', af=steam(points, 8))
    stride = 2 * block

    def middle(leg):
        i = (125 * leg + 62) * stride
        return samples[i:i + stride]

    # Crossing +180/-180 must pass behind, not sweep through the front.
    crossing, back = middle(0), middle(10)
    assert sum((x-y)**2 for x, y in zip(crossing, back)) < 0.001 * sum(x*x for x in back)
    # Repeated waypoints request a real hold, even when entering and leaving it.
    hold = samples[270*stride:350*stride]
    assert max(abs(x-y) for x, y in zip(hold, hold[stride:])) < 1e-6
    assert sum(x*x for x in hold[1::2]) > 2 * sum(x*x for x in hold[::2])
    print('Steam Audio: 12 waypoints, short rear crossing and intentional hold passed.')


def verify_steady_tone(mpv, work):
    rate, block = 48000, 256
    omega = math.tau * 4500 / rate
    motif = [round(8192 * math.cos(omega * i)) for i in range(block)]
    source = repeated_signal(work, motif, rate, 8)
    samples = mpv.render(source, work / 'tone.raw', af=steam('0/0;90/0;180/0;-90/0', 8))
    stride = 2 * block
    levels = [10 * math.log10(sum(x*x for x in samples[i:i + stride]))
              for i in range(4 * stride, len(samples) - stride + 1, stride)]
    # A steady note should not cancel halfway through a 100 ms direction change.
    gap = round(0.05 * rate / block)
    dip = max(min(levels[i-gap], levels[i+gap]) - levels[i]
              for i in range(gap, len(levels) - gap))
    assert dip < 1.0, f'4.5 kHz tone dipped by {dip:.2f} dB within 100 ms'

    # For a sinusoid, the two adjacent samples sum to 2*cos(omega)*x[n].
    # A step inside a block can be hidden by a small block-to-block RMS change.
    coefficient = 2 * math.cos(omega)
    error = max(abs(samples[i-2] + samples[i+2] - coefficient * samples[i])
                for i in range(4 * stride, len(samples) - 2)) / max(map(abs, samples))
    assert error < 0.001, f'4.5 kHz tone discontinuity: {error:.6f} of peak'
    print(f'Steam Audio: 4.5 kHz tone, max dip {dip:.2f} dB, peak residual {error:.6f}.')


def verify_loudness(mpv, work, source, dry):
    def power(pcm):
        return sum(x*x for x in pcm[4800:-2048])

    wide = work / 'wide.wav'
    rng = random.Random(2026)
    pcm = array.array('h', (rng.randint(-12000, 12000) for _ in dry))
    with wave.open(str(wide), 'wb') as output:
        output.setparams((2, 2, 48000, 0, 'NONE', 'not compressed'))
        output.writeframes(pcm.tobytes())
    wide_dry = mpv.render(wide, work / 'wide-dry.raw')
    for label, path, reference, af in [
        ('fixed front', source, dry, steam('0/0')),
        ('live preview', source, dry, steam('0/0') + ':preview=yes'),
        ('clockwise', source, dry, steam('0/0;90/0;180/0;-90/0')),
        ('wide stereo clockwise', wide, wide_dry, steam('0/0;90/0;180/0;-90/0')),
    ]:
        wet = mpv.render(path, work / 'level.raw', af=af)
        assert len(wet) == len(reference)
        db = 10 * math.log10(power(wet) / power(reference))
        assert -2.5 < db < 2, f'{label}: level changed by {db:.2f} dB'
        print(f'Steam Audio: {label} level {db:+.2f} dB relative to bypass.')


def verify_live_preview(mpv, work, distance=False):
    rate, block = 48000, 256
    rng = random.Random(918273)
    source = repeated_signal(work, [rng.randint(-1100, 1100) for _ in range(block)], rate, 4)

    def move_source(handle):
        # Wait for MPV_EVENT_PLAYBACK_RESTART while paused. FILE_LOADED alone
        # can still be before the very first sample, so no transition is tested.
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            if mpv.wait(handle, 0.1).contents.id == 21:
                break
        else:
            raise AssertionError('preview never buffered the initial point')
        target = '90/0/400' if distance else '90/0'
        assert mpv.invoke(handle, 'af-command', 'bloomee-steam-preview', 'point', target) >= 0
        assert mpv.invoke(handle, 'af-command', 'bloomee-steam-preview', 'point', '-90/0;90/0') < 0
        assert mpv.invoke(handle, 'af-command', 'bloomee-steam-preview', 'point', '90/0/0') < 0

    options = ':distance-attenuation=yes' if distance else ''
    preview = mpv.render(source, work / 'preview.raw',
                         af=f"@bloomee-steam-preview:{steam('-90/0')}:preview=yes{options}",
                         on_loaded=move_source)
    assert len(preview) == 2 * rate * 4
    stride = 2 * block
    balance = []
    for i in range(4 * stride, len(preview) - stride + 1, stride):
        left, right = (sum(x*x for x in preview[i+ear:i+stride:2]) for ear in (0, 1))
        balance.append(10 * math.log10(right / left))
    assert balance[0] < -6 and balance[-1] > 6, (balance[0], balance[-1])
    step = max(abs(a - b) for a, b in zip(balance, balance[1:]))
    assert step < 6, f'live preview jumped {step:.2f} dB in one block'
    if distance:
        settled = preview[-stride:]
        reference = mpv.render(source, work / 'settled-preview.raw',
                               af=steam('90/0') + ':preview=yes')[-stride:]
        assert abs(relative_db(settled, reference) + 12.04) < 0.05
    print(f'Steam Audio: live preview crossed sides, largest balance step {step:.2f} dB.')


def relative_db(result, reference):
    return 10 * math.log10(sum(v*v for v in result) / sum(v*v for v in reference))


def verify_rendering(mpv, work):
    rate = 48000
    source = work / 'advanced.wav'
    fixture(source, rate, level=3000)

    def render(af):
        return mpv.render(source, work / 'advanced.raw', af=af)

    def verify_db(result, reference, db):
        difference = relative_db(result[rate:-512], reference[rate:-512])
        assert abs(difference - db) < 0.05, (difference, db)

    fixed = steam('90/0')
    dry, wet = render(''), render(fixed)
    assert render(fixed + ':mix=0:gain-db=12') == dry
    half = render(fixed + ':mix=50')
    assert len(half) == len(wet) == len(dry)
    assert max(abs(x - (y + z) / 2) for x, y, z in zip(half, dry, wet)) < 2e-6
    verify_db(render(fixed + ':gain-db=6'), wet, 6)
    verify_db(render(fixed + ':gain-db=-12'), wet, -12)

    distance = fixed + ':distance-attenuation=yes:source-distance-cm=400'
    verify_db(render(distance), wet, -12.04)
    verify_db(render(distance + ':reference-cm=200'), wet, -6.02)
    verify_db(render(distance + ':reference-cm=800'), wet, 0)
    verify_db(render(steam('90/0/200') + ':distance-attenuation=yes:source-distance-cm=400'), wet, -6.02)
    radial = render(steam('0/0/100;0/0/400') + ':distance-attenuation=yes')
    near, far = (sum(powers(radial, rate, t)) for t in (0.2, 2.0))
    assert near > 8 * far, (near, far)

    narrow = render(fixed + ':spread=15')
    wide = render(fixed + ':spread=120')
    nl, nr = powers(narrow, rate, 1)
    wl, wr = powers(wide, rate, 1)
    assert nr / nl > 1.5 * wr / wl, (nr / nl, wr / wl)
    assert render(steam('-90/0') + ':spread=180') == render(fixed + ':spread=180')
    first = render(fixed + ':spread=15:order=1')
    second = render(fixed + ':spread=15:order=2')
    assert first != second and second != narrow
    assert all(len(signal) == len(dry) for signal in (radial, first, second, narrow, wide))
    print('Steam Audio: distance, reference, radial path, spread, order, mix and trim passed.')

    for hz in (375, 15000):
        source = repeated_signal(work, [round(2000 * math.sin(math.tau * hz * i / rate))
                                        for i in range(256)], rate, 1)
        ref = render(fixed)
        air = fixed + ':source-distance-cm=4000:air-absorption='
        half = relative_db(render(air + '50')[4096:-512], ref[4096:-512])
        full = relative_db(render(air + '100')[4096:-512], ref[4096:-512])
        if hz == 375:
            assert -1 < full < 0, full
        else:
            assert full < half < -1 and full < -3, (half, full)
        print(f'Steam Audio: air absorption at 40 m, {hz} Hz: {half:.2f}/{full:.2f} dB.')

    source = work / 'loud-advanced.wav'
    fixture(source, rate, level=31000)
    hot = render(fixed + ':gain-db=12:mix=70')
    assert 0.95 < max(map(abs, hot)) <= 0.980001


def verify_stereo_sources(mpv, work):
    rate = 48000
    rng = random.Random(48160)
    signal = [rng.randint(-2500, 2500) for _ in range(2 * rate)]

    def channel(name, samples):
        path = work / f'{name}.wav'
        pcm = array.array('h', (sample for pair in samples for sample in pair))
        with wave.open(str(path), 'wb') as output:
            output.setparams((2, 2, rate, 0, 'NONE', 'not compressed'))
            output.writeframes(pcm.tobytes())
        return path

    left = channel('only-left', ((s, 0) for s in signal))
    right = channel('only-right', ((0, s) for s in signal))
    side = channel('antiphase', ((s, -s) for s in signal))

    def render(path, pos='0/0', options=''):
        result = mpv.render(path, work / 'stereo-source.raw', af=steam(pos) + options)
        assert len(result) == 2 * len(signal)
        return result

    def balance(signal):
        l, r = powers(signal, rate, 1)
        return 10 * math.log10(r / l)

    assert render(left) == render(right)
    wide = ':stereo-angle=120'
    l, r = render(left, options=wide), render(right, options=wide)
    assert balance(l) < -4 and balance(r) > 4, (balance(l), balance(r))
    assert balance(render(left, options=':stereo-angle=20')) > balance(l) + 3
    assert balance(render(left, pos='180/0', options=wide)) > 4
    assert max(map(abs, render(side))) == 0
    assert max(map(abs, render(side, options=wide))) > .005

    far = render(left, options=wide + ':distance-attenuation=yes:source-distance-cm=400')
    db = relative_db(far[rate:], l[rate:])
    assert abs(db + 12.04) < 0.05, db
    verify_motion(mpv, work, rate, 4, '0/0;90/0;180/0;-90/0', options=wide)
    print(f'Steam Audio: left/right-only balance {balance(l):+.1f}/{balance(r):+.1f} dB; '
          'stereo angle, antiphase preservation and shared distance passed.')


def verify_sofa(mpv, work, sofa_path):
    # Exercise mpv's UTF-8 byte-count quoting and the Windows wide fopen path.
    sofa = work / 'SOFA \u8033\u673a, reference %.sofa'
    shutil.copyfile(sofa_path, sofa)
    source = work / 'hrtf-test.wav'
    fixture(source, 48000, level=4500)

    def option(path):
        return f':sofa-file=%{len(os.fsencode(path))}%{path}'

    for mode in [steam('75/0'), steam('0/0;90/0;180/0;-90/0') + ':stereo-angle=60']:
        default = mpv.render(source, work / 'default-hrtf.raw', af=mode)
        imported = mpv.render(source, work / 'imported-hrtf.raw', af=mode + option(sofa))
        assert len(default) == len(imported)
        difference = math.sqrt(sum((a - b)**2 for a, b in zip(default, imported)) /
                               sum(x*x for x in default))
        assert difference > 0.1 and max(map(abs, imported)) > .01, difference
        print(f'Steam Audio: SOFA {mode} changes PCM (relative error {difference:.2f}).')

    invalid = work / 'invalid.sofa'
    invalid.write_bytes(b'\x89HDF\r\n\x1a\n' + bytes(64))
    try:
        mpv.render(source, work / 'invalid-hrtf.raw', af=steam('0/0') + option(invalid))
    except AssertionError as error:
        assert 'Could not load the selected Steam Audio SOFA' in str(error), error
    else:
        raise AssertionError('invalid SOFA silently passed the render probe')


def verify_bundled_hrtf(mpv, work):
    folder = Path(__file__).resolve().parents[2] / 'assets' / 'audio' / 'hrtf'
    profiles = [folder / name for name in ('mit_kemar_normal_pinna.sofa',
                                            'mit_kemar_large_pinna.sofa', 'sadie_ii_ku100.sofa')]

    def difference(a, b):
        return math.sqrt(sum((x - y)**2 for x, y in zip(a, b)) / sum(x*x for x in a))

    for rate in (24000, 44100, 48000):
        source = work / 'bundled-hrtf.wav'
        count = fixture(source, rate, level=4500)
        orbit = steam('0/0;90/0;180/0;-90/0') + ':stereo-angle=30'
        boosted = orbit + ':gain-db=3'
        baseline = mpv.render(source, work / 'base.raw', af=orbit)
        default = mpv.render(source, work / 'default.raw', af=boosted)
        gain = relative_db(default, baseline)
        assert abs(gain - 3) < 0.05, (rate, gain)
        signals = [default]
        for path in profiles:
            option = f':sofa-file=%{len(os.fsencode(path))}%{path}'
            wave = mpv.render(source, work / 'bundled.raw', af=boosted + option)
            assert len(wave) == count and .01 < max(map(abs, wave)) <= .980001
            assert all(difference(previous, wave) > .1 for previous in signals)
            signals.append(wave)
        print(f'Steam Audio: all three bundled profiles sound distinct at {rate} Hz, +3 dB applied.')

    fixture(source, 48000, level=31000)
    hot = mpv.render(source, work / 'hot-default.raw', af=boosted)
    assert .95 < max(map(abs, hot)) <= .980001


def verify(runtime, sofa_path=None):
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
        reverse = render('reverse', '0/0;-90/0;180/0;90/0')
        elevated = render('custom', '0/0;90/45;180/30;-90/-15')
        assert all(len(x) == samples for x in (dry, left, right, orbit, reverse, elevated))
        left_a, right_a = powers(left, rate, 1)
        left_b, right_b = powers(right, rate, 1)
        assert left_a > right_a * 1.2, (left_a, right_a)
        assert right_b > left_b * 1.2, (left_b, right_b)
        l1, r1 = powers(orbit, rate, 1)
        l3, r3 = powers(orbit, rate, 3)
        assert r1 > l1 * 1.2 and l3 > r3 * 1.2, (l1, r1, l3, r3)
        l1, r1 = powers(reverse, rate, 1)
        l3, r3 = powers(reverse, rate, 3)
        assert l1 > r1 * 1.2 and r3 > l3 * 1.2, (l1, r1, l3, r3)
        assert dry != orbit and elevated != orbit
        assert max(abs(x) for x in orbit) < 1.0
        print('Steam Audio: fixed directions, both orbits, elevation and exact frame count passed.')
        verify_loudness(mpv, work, source, dry)
        verify_motion(mpv, work, 48000, 8, '0/0;90/0;180/0;-90/0')
        verify_motion(mpv, work, 44100, 3, '0/0;90/0;180/0;-90/0')
        verify_motion(mpv, work, 24000, 3, '0/0;90/20;180/65;-90/25')
        verify_motion(mpv, work, 48000, 3, '-90/0;90/0')
        verify_custom_route(mpv, work)
        verify_steady_tone(mpv, work)
        verify_live_preview(mpv, work)
        verify_live_preview(mpv, work, distance=True)
        verify_rendering(mpv, work)
        verify_stereo_sources(mpv, work)
        verify_bundled_hrtf(mpv, work)
        if sofa_path:
            verify_sofa(mpv, work, sofa_path)

        tempo_only = mpv.render(source, work / 'tempo.raw', af='scaletempo2')
        with_tempo = mpv.render(source, work / 'with-tempo.raw',
                               af=f"scaletempo2,{steam('90/0')}")
        assert len(with_tempo) == len(tempo_only)
        fixture(source, rate, level=31000)
        hot = render('near-full-scale', '90/0')
        hot_orbit = render('near-full-scale-orbit', '0/0;90/0;180/0;-90/0')
        for signal in (hot, hot_orbit):
            assert 0.95 < max(abs(x) for x in signal) <= 0.980001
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
    if len(sys.argv) not in (2, 3):
        raise SystemExit('Usage: python test_steam_audio_pcm.py RUNTIME_DIRECTORY [SOFA_FIXTURE]')
    verify(Path(sys.argv[1]).resolve(strict=True),
           Path(sys.argv[2]).resolve(strict=True) if len(sys.argv) == 3 else None)

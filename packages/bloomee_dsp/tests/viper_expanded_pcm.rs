use bloomee_dsp::{Error, Settings, StereoDsp, ViperEffect as Fx, ViperSettings};
use std::f32::consts::TAU;

const RATE: u32 = 48_000;

fn deck(rate: u32, configure: impl FnOnce(&mut ViperSettings)) -> StereoDsp {
    let mut settings = Settings::default();
    configure(&mut settings.viper);
    let mut dsp = StereoDsp::new(rate).unwrap();
    dsp.configure(settings).unwrap();
    dsp
}

fn render(rate: u32, dry: &[f32], effect: Fx, values: &[i32]) -> Vec<f32> {
    let mut dsp = deck(rate, |s| s.set(effect, values).unwrap());
    let mut wet = dry.to_vec();
    dsp.process(&mut wet).unwrap();
    wet
}

fn tone(rate: u32, frames: usize, f: f32, a: f32) -> Vec<f32> {
    (0..frames)
        .flat_map(|i| [a * (TAU * f * i as f32 / rate as f32).sin(); 2])
        .collect()
}

fn rms(input: &[f32]) -> f32 {
    (input.iter().map(|x| x * x).sum::<f32>() / input.len() as f32).sqrt()
}

fn amplitude(samples: impl Iterator<Item = f32>, frames: usize, hz: f32) -> f32 {
    let (mut sin, mut cos) = (0.0, 0.0);
    for (i, s) in samples.take(frames).enumerate() {
        let (im, re) = (TAU * hz * i as f32 / RATE as f32).sin_cos();
        sin += s * im;
        cos += s * re;
    }
    2.0 * f32::hypot(sin, cos) / frames as f32
}

#[test]
fn peak_limiter_links_channels_and_applies_post_gain_before_ceiling() {
    let wet = render(
        RATE,
        &[0.8, -0.4, 0.2, -0.1],
        Fx::Limiter,
        &[0, -60, 600, 120],
    );
    let ceiling = 10.0_f32.powf(-6.0 / 20.0);
    assert!((wet[0] - ceiling).abs() < 1e-6);
    assert_eq!(wet[0], -2.0 * wet[1]);
    assert_eq!(wet[2], -2.0 * wet[3]);
    assert!(wet[2] < 0.15, "release did not retain gain reduction");
    let mut dry = [0.1, 0.05].repeat(1000);
    dry[..2].copy_from_slice(&[0.8, 0.4]);
    let fast = render(RATE, &dry, Fx::Limiter, &[0, -60, 15, 0]);
    let slow = render(RATE, &dry, Fx::Limiter, &[0, -60, 5000, 0]);
    assert!(fast[800] > 0.099 && slow[800] < 0.09);
}

#[test]
fn classic_limit_delays_255_frames_and_reset_clears_both_channels() {
    let mut dsp = deck(RATE, |s| s.set(Fx::Limiter, &[3, -60, 600, 0]).unwrap());
    let mut pcm = [0.0; 1024];
    pcm[..2].copy_from_slice(&[0.9, -0.3]);
    dsp.process(&mut pcm).unwrap();
    assert!(pcm[..510].iter().all(|&x| x == 0.0));
    assert!((0.49..=0.502).contains(&pcm[510]));
    assert!((pcm[510] + 3.0 * pcm[511]).abs() < 1e-6);
    assert!(pcm[512..].iter().all(|&x| x == 0.0));
    dsp.process(&mut [0.5, 0.3]).unwrap();
    dsp.reset();
    pcm.fill(0.0);
    dsp.process(&mut pcm).unwrap();
    assert!(pcm.iter().all(|&x| x == 0.0));
}

#[test]
fn soft_and_off_modes_are_explicit_and_volume_follows_the_limiter() {
    let dry = [0.9, -0.3];
    let soft = render(RATE, &dry, Fx::Limiter, &[1, -100, 600, 0]);
    assert!(soft[0] > 0.29 && soft[0] < 0.317 && soft[1] > -0.3);
    assert_eq!(render(RATE, &dry, Fx::Limiter, &[2, -100, 600, 0]), dry);
    assert!(render(RATE, &dry, Fx::Limiter, &[2, -100, 600, 60])[0] > 1.0);

    let mut dsp = deck(RATE, |s| {
        s.set(Fx::Limiter, &[0, -100, 600, 0]).unwrap();
        s.set(Fx::FineVolume, &[-60]).unwrap();
    });
    let mut pcm = dry;
    dsp.process(&mut pcm).unwrap();
    assert!((pcm[0] - 10.0_f32.powf(-16.0 / 20.0)).abs() < 1e-6);
}

#[test]
fn agc_boosts_quiet_material_while_fet_and_lufs_cut_loud_material() {
    let frames = RATE as usize * 6;
    let quiet = tone(RATE, frames, 1000.0, 0.04);
    let loud = tone(RATE, frames, 1000.0, 0.6);
    let tail = quiet.len() - RATE as usize;
    let agc = render(RATE, &quiet, Fx::Agc, &[30, 12]);
    let fet = render(RATE, &loud, Fx::Fet, &[-240, 40, 15, 120, 0]);
    let normalized_quiet = render(RATE, &quiet, Fx::Lufs, &[-14, 6, 12, 1, 1]);
    let normalized_loud = render(RATE, &loud, Fx::Lufs, &[-14, 6, 12, 1, 1]);
    assert!((3.5..4.01).contains(&(rms(&agc[tail..]) / rms(&quiet[tail..]))));
    assert!(rms(&fet[tail..]) < 0.4 * rms(&loud[tail..]));
    assert!((1.9..2.02).contains(&(rms(&normalized_quiet[tail..]) / rms(&quiet[tail..]))));
    assert!(rms(&normalized_loud[tail..]) < 0.45 * rms(&loud[tail..]));
}

#[test]
fn dynamic_eq_reacts_to_band_level_without_removing_unrelated_frequencies() {
    let v = [
        100, 0, 1000, 18, -24, 40, 10, 150, -12, 0, 3200, 14, -26, 30, 30, 80, 0, 0, 6800, 30, -30,
        40, 10, 40, 0, 0,
    ];
    let loud = tone(RATE, RATE as usize, 1000.0, 0.4);
    let quiet = tone(RATE, RATE as usize, 1000.0, 0.025);
    let unrelated = tone(RATE, RATE as usize, 100.0, 0.4);
    let tail = RATE as usize;
    let ratio =
        |dry: &[f32]| rms(&render(RATE, dry, Fx::DynamicEq, &v)[tail..]) / rms(&dry[tail..]);
    assert!(ratio(&loud) < 0.5);
    assert!((ratio(&quiet) - 1.0).abs() < 0.001);
    assert!((ratio(&unrelated) - 1.0).abs() < 0.01);
}

#[test]
fn echo_repeats_across_stereo_channels_and_vinyl_resets_its_rng() {
    let echo = [
        100, 10, 0, 2, 0, 50, 6000, 0, 3, 100, 24, 8, 0, 0, 0, 0, 0, 0, 0, 100, 100,
    ];
    let mut dry = [0.0; 3000];
    dry[0] = 0.25;
    let wet = render(RATE, &dry, Fx::Echo, &echo);
    assert_eq!(wet[0], 0.25);
    assert_eq!(wet[2 * 480], 0.25);
    assert_eq!(wet[2 * 480 + 1], 0.0);
    assert!((wet[2 * 960 + 1] - 0.1225).abs() < 1e-6);
    assert_eq!(wet[2 * 960], 0.0);

    let vinyl = [30, 35, 30, 12, 10, 0, 15, 8, 20, 20, 60, 100];
    let dry = tone(RATE, 20_000, 330.0, 0.25);
    let mut dsp = deck(RATE, |s| s.set(Fx::Vinyl, &vinyl).unwrap());
    let mut full = dry.clone();
    dsp.process(&mut full).unwrap();
    assert_ne!(full, dry);
    dsp.reset();
    let mut split = dry;
    for b in split.chunks_mut(578) {
        dsp.process(b).unwrap();
    }
    assert_eq!(full, split);
}

#[test]
fn subharmonic_generates_the_requested_divisor_below_the_track() {
    let f = 180.0;
    let dry = tone(RATE, RATE as usize * 2, f, 0.25);
    let mut v = [0; 12];
    v[1] = 100; // f/3, not the third harmonic of f/2.
    v[9..].copy_from_slice(&[240, 100, 0]);
    let out = render(RATE, &dry, Fx::SubHarmonic, &v);
    let tail = |hz| {
        amplitude(
            out[RATE as usize * 2..].iter().step_by(2).copied(),
            RATE as usize,
            hz,
        )
    };
    assert!(tail(60.0) > 0.04, "measured splitter output {}", tail(60.0));
    assert!(tail(90.0) < 0.004 && tail(270.0) < 0.004);
    assert!((tail(180.0) - 0.25).abs() < 0.002);
}

#[test]
fn new_tonal_and_spatial_stages_are_audible_and_finite_at_multiple_rates() {
    let cases: &[(Fx, &[i32])] = &[
        (Fx::Impact, &[200, 3000, 45, -20, 30, -15, 0, 0, 9, 100]),
        (Fx::Imaging, &[120, 250, 1500, 6000, 100, 115, 160, 100]),
        (Fx::Balance, &[30, 30, 1]),
        (
            Fx::Loudness,
            &[-20, 0, 0, 100, 75, 52, 55, 10000, 90, 225, 0],
        ),
        (Fx::BassExciter, &[100, 40, 50, 1, 60, 40, 40]),
        (Fx::Exciter, &[150, 900, 4500, 30, 12, 18, 35, 3, 60, 100]),
        (Fx::Tape, &[25, 30, 35, -20, 30, 100]),
        (
            Fx::Multiband,
            &[7, 250, 4000, 25, 20, 15, 40, 0, 0, 35, 12, 100],
        ),
        (Fx::LowEnd, &[30, 90, 30, 300, -25, 100]),
    ];
    for rate in [8000, 44100, 48000, 192000] {
        let mut dry = tone(rate, rate as usize / 4, 70.0, 0.25);
        for (i, frame) in dry.chunks_exact_mut(2).enumerate() {
            if i > rate as usize / 20 {
                frame[0] += 0.2 * (TAU * 1010.0 * i as f32 / rate as f32).sin();
                frame[1] -= 0.4 * frame[0];
            }
        }
        dry[14] = f32::NAN;
        dry[19] = f32::INFINITY;
        for &(effect, v) in cases {
            let out = render(rate, &dry, effect, v);
            assert!(
                out.iter().all(|v| v.is_finite() && v.abs() <= 0.989),
                "{effect:?}"
            );
            assert!(
                out.iter().zip(&dry).any(|(a, b)| (a - b).abs() > 0.005),
                "{effect:?} at {rate}"
            );
        }
    }
}

#[test]
fn maximizer_bounded_output_does_not_feed_the_next_track_after_reset() {
    let mut dsp = deck(192_000, |s| {
        s.set(Fx::Maximizer, &[2, 180, -30, 230, 80, 0, 100, 1, 2, 2])
            .unwrap()
    });
    let mut dry = tone(192_000, 3840, 12340.0, 0.5);
    dsp.process(&mut dry).unwrap();
    let max = dry.iter().map(|x| x.abs()).fold(0.0, f32::max);
    assert!((0.65..=0.708).contains(&max), "output peak {max}");
    dsp.reset();
    dry.fill(0.0);
    dsp.process(&mut dry).unwrap();
    assert!(dry.iter().all(|&x| x == 0.0));
}

#[test]
fn peq_filters_the_selected_ear_and_ddc_selects_its_sample_rate_bank() {
    let mut dsp = deck(RATE, |s| {
        s.set_parametric_eq(&[0, 0, 1000, -120, 150, 1]).unwrap()
    });
    let mut pcm = tone(RATE, RATE as usize, 1000.0, 0.3);
    dsp.process(&mut pcm).unwrap();
    let [left, right] = [0, 1].map(|c| {
        amplitude(
            pcm[RATE as usize + c..].iter().step_by(2).copied(),
            RATE as usize / 2,
            1000.0,
        )
    });
    assert!((left / right - 0.25119).abs() < 0.003);
    assert!((right - 0.3).abs() < 0.003);

    let vdc = [
        25_000_000, 0, 0, 50_000_000, 0, 30_000_000, 0, 0, 60_000_000, 0,
    ];
    for (rate, exact_first, steady) in [
        (44100, 0.125, 0.25),
        (48000, 0.15, 0.375),
        (96000, 0.0, 0.375),
    ] {
        let mut dsp = deck(rate, |s| s.set_ddc(&vdc).unwrap());
        let mut dry = [0.5, 0.0].repeat(1024);
        dsp.process(&mut dry).unwrap();
        if exact_first != 0.0 {
            assert_eq!(dry[0], exact_first);
        }
        assert!((dry[2046] - steady).abs() < 1e-5);
        assert!(dry.iter().skip(1).step_by(2).all(|&x| x == 0.0));
    }
    let mut cfg = ViperSettings::default();
    assert_eq!(
        cfg.set_ddc(&[0, 0, 0, 200_000_000, 0, 0, 0, 0, 0, 0]),
        Err(Error::Settings)
    );
    assert_eq!(
        cfg.set_parametric_eq(&[0, 5, 1000, -120, 150, 1]),
        Err(Error::Settings)
    );
    assert_eq!(cfg, ViperSettings::default());
}

#[test]
fn spectral_shaper_chases_resonance_preserving_other_bands_and_block_alignment() {
    let params = [120, 100, 80, 1, 2000, 10000, 0, 1, 0];
    let mut dry = tone(RATE, RATE as usize * 2, 3000.0, 0.28);
    for (i, frame) in dry.chunks_exact_mut(2).enumerate() {
        let y = 0.16 * (TAU * 250.0 * i as f32 / RATE as f32).sin();
        frame[0] += y;
        frame[1] += y;
    }
    let mut ds = deck(RATE, |s| s.set(Fx::SpectralShaper, &params).unwrap());
    let mut full = dry.clone();
    ds.process(&mut full).unwrap();
    let tail = |hz| {
        amplitude(
            full[(RATE as usize + 1023) * 2..]
                .iter()
                .step_by(2)
                .copied(),
            RATE as usize / 2,
            hz,
        )
    };
    assert!(
        tail(3000.0) < 0.14,
        "3 kHz peak after shaping {}",
        tail(3000.0)
    );
    assert!(
        (tail(250.0) - 0.16).abs() < 0.004,
        "out-of-band changed {}",
        tail(250.0)
    );
    let protected = render(
        RATE,
        &dry,
        Fx::SpectralShaper,
        &[120, 100, 80, 1, 2000, 10000, 0, 0, 0],
    );
    let pk = amplitude(
        protected[(RATE as usize + 1023) * 2..]
            .iter()
            .step_by(2)
            .copied(),
        RATE as usize / 2,
        3000.0,
    );
    assert!(pk > 0.24, "steady tone was not protected: {pk}");
    ds.reset();
    for b in dry.chunks_mut(766) {
        ds.process(b).unwrap();
    }
    assert_eq!(full, dry);
}

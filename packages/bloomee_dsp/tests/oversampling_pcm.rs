use bloomee_dsp::{Oversampling, Settings, StereoDsp, ViperEffect as Fx, ViperSettings};
use std::f64::consts::TAU;

fn deck(rate: u32, mode: Oversampling, effects: &[(Fx, &[i32])]) -> StereoDsp {
    let mut viper = ViperSettings::default();
    viper.set_oversampling(mode);
    for (effect, args) in effects {
        viper.set(*effect, args).unwrap();
    }
    let mut dsp = StereoDsp::new(rate).unwrap();
    dsp.configure(Settings {
        viper,
        ..Settings::default()
    })
    .unwrap();
    dsp
}

fn render(rate: u32, mode: Oversampling, effects: &[(Fx, &[i32])], input: &[f32]) -> Vec<f32> {
    let mut pcm = input.to_vec();
    deck(rate, mode, effects).process(&mut pcm).unwrap();
    pcm
}

fn sine(rate: u32, hz: f64, frames: usize, amplitude: f64) -> Vec<f32> {
    (0..frames)
        .flat_map(|n| [(amplitude * (TAU * hz * n as f64 / f64::from(rate)).sin()) as f32; 2])
        .collect()
}

fn magnitude(pcm: &[f32], hz: f64) -> f64 {
    let samples = pcm.chunks_exact(2);
    let count = samples.len();
    let (re, im) = samples
        .enumerate()
        .fold((0.0, 0.0), |(re, im), (n, frame)| {
            let (s, c) = (TAU * hz * n as f64 / 48000.0).sin_cos();
            (re + c * f64::from(frame[0]), im + s * f64::from(frame[0]))
        });
    2.0 * re.hypot(im) / count as f64
}

#[test]
fn soft_clip_oversampling_suppresses_folded_harmonics_and_keeps_the_ceiling() {
    let input = sine(48000, 15000.0, 12288, 0.35);
    let effects: &[(Fx, &[i32])] = &[(Fx::Limiter, &[1, -60, 600, 150])];
    let [base, x2, x4] = [Oversampling::Off, Oversampling::X2, Oversampling::X4].map(|mode| {
        let out = render(48000, mode, effects, &input);
        assert_eq!(out.len(), input.len());
        assert!(out.iter().all(|x| x.is_finite() && x.abs() <= 0.501_188));
        let stable = &out[2 * 4096..];
        let fund = magnitude(stable, 15000.0);
        assert!(fund > 0.3, "{mode:?}: unexpectedly attenuated {fund}");
        [
            magnitude(stable, 3000.0) / fund,
            magnitude(stable, 21000.0) / fund,
        ]
    });
    assert!(
        base[0] > 0.1,
        "fixture must produce audible folding: {base:?}"
    );
    assert!(x2[0] < base[0] * 0.08, "base {base:?}, 2x {x2:?}");
    assert!(x4[1] < x2[1] * 0.12, "2x {x2:?}, 4x {x4:?}");
}

#[test]
fn time_domain_effects_and_intentional_bitcrushing_stay_at_native_rate() {
    let mut input = sine(48000, 3100.0, 4800, 0.25);
    for (i, frame) in input.chunks_exact_mut(2).enumerate() {
        frame[1] = 0.3 * frame[0] + 0.2 * (TAU * i as f64 / 480.0).sin() as f32;
    }
    let effects: &[(Fx, &[i32])] = &[
        (Fx::Fet, &[-180, 40, 50, 120, 0]),
        (Fx::Bass, &[0, 76, 6]),
        (Fx::Differential, &[0, 100]),
        (
            Fx::Reverb,
            &[1, 50, 50, 100, 20, 45, 70, 30, 50, 50, 65, 100],
        ),
        (Fx::Tape, &[25, 30, 0, -20, 30, 100]),
        (
            Fx::Multiband,
            &[7, 250, 4000, 25, 20, 15, 40, 0, 0, 35, 12, 100],
        ),
        (Fx::Limiter, &[3, -10, 600, 0]),
    ];
    assert_eq!(
        render(48000, Oversampling::X4, effects, &input),
        render(48000, Oversampling::Off, effects, &input)
    );
    assert_eq!(render(48000, Oversampling::X4, &[], &input), input);
}

#[test]
fn internal_rate_ceiling_reduces_the_factor_at_high_input_rates() {
    let effects: &[(Fx, &[i32])] = &[(Fx::Limiter, &[1, -10, 600, 15]), (Fx::Tube, &[75])];
    let input = sine(96000, 10000.0, 8192, 0.28);
    let capped = render(96000, Oversampling::X4, effects, &input);
    assert_eq!(capped, render(96000, Oversampling::X2, effects, &input));
    assert_ne!(capped, render(96000, Oversampling::Off, effects, &input));
    assert_eq!(
        render(192000, Oversampling::X4, effects, &input),
        render(192000, Oversampling::Off, effects, &input)
    );
}

#[test]
fn echo_compensates_the_feedback_delay_and_very_short_echoes_stay_native() {
    let echo = [
        100, 10, 0, 2, 0, 50, 6000, 0, 3, 100, 24, 8, 0, 0, 0, 0, 1, 20, 0, 100, 0,
    ];
    let mut input = vec![0.0; 3 * 480 * 2];
    input[0] = 0.1;
    for mode in [Oversampling::Off, Oversampling::X2, Oversampling::X4] {
        let out = render(48000, mode, &[(Fx::Echo, &echo)], &input);
        let peak_at = |c: usize, start: usize, end: usize| {
            (start..end)
                .max_by(|a, b| out[2 * a + c].abs().total_cmp(&out[2 * b + c].abs()))
                .unwrap()
        };
        assert_eq!(peak_at(0, 400, 560), 480, "{mode:?}");
        assert_eq!(peak_at(1, 880, 1040), 960, "{mode:?}");
    }
    let mut short = echo;
    short[1] = 1;
    let effects: &[(Fx, &[i32])] = &[(Fx::Echo, &short)];
    assert_eq!(
        render(8000, Oversampling::X4, effects, &input),
        render(8000, Oversampling::Off, effects, &input)
    );
}

#[test]
fn maximizer_preserves_its_ceiling_with_oversampled_wave_shaping() {
    let input = sine(48000, 15000.0, 14400, 0.42);
    let effects: &[(Fx, &[i32])] = &[(Fx::Maximizer, &[3, 200, -60, 200, 70, 0, 100, 1, 2, 1])];
    for mode in [Oversampling::X2, Oversampling::X4] {
        let out = render(48000, mode, effects, &input);
        assert!(out.iter().all(|x| x.is_finite() && x.abs() <= 0.501_188));
        assert!(out.iter().any(|x| x.abs() > 0.22));
    }
}

use bloomee_dsp::{Error, Settings, StereoDsp, ViperEffect as Effect, ViperSettings};
use std::f32::consts::TAU;

const CASES: &[(Effect, &[i32])] = &[
    (
        Effect::Reverb,
        &[0, 50, 50, 100, 20, 45, 70, 30, 50, 50, 65, 100],
    ),
    (Effect::Bass, &[1, 76, 6]),
    (Effect::Clarity, &[0, 60]),
    (Effect::DynamicBass, &[10, 33, 1000, 6200, 50, 90, 30, 10]),
    (Effect::Headphone, &[60, 30]),
    (Effect::Cure, &[0]),
    (Effect::Field, &[30, 50]),
    (Effect::Differential, &[0, 100]),
    (Effect::Spectrum, &[7600, 45]),
    (Effect::Analog, &[1]),
    (Effect::Tube, &[80]),
    (Effect::Speaker, &[60]),
];

fn deck(rate: u32, effects: &[(Effect, &[i32])]) -> StereoDsp {
    let mut viper = ViperSettings::default();
    for (effect, parameters) in effects {
        viper.set(*effect, parameters).unwrap();
    }
    let mut dsp = StereoDsp::new(rate).unwrap();
    dsp.configure(Settings {
        viper,
        ..Settings::default()
    })
    .unwrap();
    dsp
}

fn music(rate: u32, frames: usize) -> Vec<f32> {
    (0..frames)
        .flat_map(|i| {
            let time = i as f32 / rate as f32;
            let tone = |hz: f32| (TAU * time * hz.min(rate as f32 * 0.24)).sin();
            [
                0.11 * tone(55.0) + 0.06 * tone(3500.0) + 0.07 * tone(1200.0),
                0.08 * tone(62.0) - 0.07 * tone(4500.0) + 0.05 * tone(1000.0),
            ]
        })
        .collect()
}

#[test]
fn viper_differential_delays_the_entire_selected_channel_not_just_the_side() {
    let mut pcm = vec![0.0; 2 * 3000];
    pcm[..2].fill(0.25);
    let mut viper = deck(48_000, &[(Effect::Differential, &[0, 100])]);
    viper.process(&mut pcm).unwrap();
    assert_eq!(pcm[..2], [0.25, 0.0]);
    assert_eq!(pcm[2 * 480 + 1], 0.25);
    assert_eq!(pcm.iter().filter(|&&x| x != 0.0).count(), 2);

    let mut old = StereoDsp::new(48_000).unwrap();
    old.configure(Settings {
        differential_strength: 1.0,
        ..Settings::default()
    })
    .unwrap();
    let mut mono = [0.25, 0.25, 0.0, 0.0];
    old.process(&mut mono).unwrap();
    assert_eq!(mono, [0.25, 0.25, 0.0, 0.0]);
}

#[test]
fn viper_differential_works_at_max_rate_and_resets_pending_audio() {
    let mut dsp = deck(192_000, &[(Effect::Differential, &[500, 0])]);
    let mut pcm = vec![0.0; 2 * 10_000];
    pcm[..2].copy_from_slice(&[0.25, -0.5]);
    dsp.process(&mut pcm).unwrap();
    assert_eq!(pcm[1], -0.5);
    assert_eq!(pcm[2 * 9600], 0.25);
    dsp.process(&mut [0.25, 0.0]).unwrap();
    dsp.reset();
    pcm.fill(0.0);
    dsp.process(&mut pcm).unwrap();
    assert!(pcm.iter().all(|x| *x == 0.0));
}

#[test]
fn each_viper_effect_changes_pcm_without_exceeding_the_limiter() {
    for rate in [8_000, 44_100, 48_000, 192_000] {
        let dry = music(rate, rate as usize / 9);
        for &(effect, params) in CASES {
            let mut processor = deck(rate, &[(effect, params)]);
            let mut wet = dry.clone();
            processor.process(&mut wet).unwrap();
            let diff = wet
                .iter()
                .zip(&dry)
                .fold(0.0_f32, |peak, (a, b)| peak.max((a - b).abs()));
            assert!(diff > 1e-3, "{effect:?} at {rate}");
            assert!(
                wet.iter().all(|x| x.is_finite() && x.abs() <= 0.989),
                "{effect:?} at {rate}"
            );
        }
    }
}

#[test]
fn six_reverb_models_preserve_direct_sound_and_have_distinct_tails() {
    let mut responses = Vec::new();
    for model in 0..6 {
        let args = [model, 65, 40, 100, 10, 45, 70, 50, 50, 65, 75, 100];
        let mut reverb = deck(48_000, &[(Effect::Reverb, &args)]);
        let mut pcm = vec![0.0; 2 * 48_000];
        pcm[..2].fill(0.4);
        reverb.process(&mut pcm).unwrap();
        assert_eq!(pcm[..2], [0.4, 0.4]);
        let late = &pcm[4800..];
        let energy: f32 = late.iter().map(|x| x * x).sum();
        assert!(energy > 1e-6, "{model}: {energy}");
        assert!(pcm.chunks_exact(2).any(|f| (f[0] - f[1]).abs() > 1e-5));
        assert!(responses.iter().all(|previous| previous != &pcm));
        responses.push(pcm);
    }
}

#[test]
fn stacked_viper_effects_are_block_independent_and_reset_exactly() {
    let input = music(48_000, 7200);
    let mut dsp = deck(48_000, CASES);
    let mut full = input.clone();
    dsp.process(&mut full).unwrap();
    dsp.reset();
    let mut split = input;
    for chunk in split.chunks_mut(582) {
        dsp.process(chunk).unwrap();
    }
    assert_eq!(full, split);
    assert!(split.iter().all(|v| v.is_finite() && v.abs() <= 0.989));
}

#[test]
fn rejects_bad_parameter_sets_without_enabling_them() {
    let mut viper = ViperSettings::default();
    assert_eq!(
        viper.set(Effect::Differential, &[0, 501]),
        Err(Error::Settings)
    );
    assert_eq!(
        viper.set(Effect::Headphone, &[-1, 50]),
        Err(Error::Settings)
    );
    assert_eq!(viper.set(Effect::Reverb, &[0, 50]), Err(Error::Settings));
    assert_eq!(viper, ViperSettings::default());
}

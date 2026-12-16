use super::adaptive::{self, Bands, Dynamics};
use super::{AnalysisStyle, Analyzer, Band, Frame, Score};
use crate::haptics::{RenderProfile, CRISP_TAP};
use std::f32::consts::TAU;
use std::sync::atomic::AtomicBool;

fn profile(sensitivity: u32) -> RenderProfile {
    RenderProfile {
        melody: 0,
        linear: 0,
        strength: 100,
        sensitivity,
        length: 100,
        offset: 0,
    }
}

fn analyze(pcm: &[f32]) -> Score {
    let mut analyzer = Analyzer::new(16_000, Band::new(0, 0, 0)).unwrap();
    let canceled = AtomicBool::new(false);
    for chunk in pcm.chunks(731) {
        assert!(analyzer.push(chunk, 1, &canceled));
    }
    analyzer.finish().unwrap()
}

fn at_48_khz(pcm: &[f32], enhanced: bool) -> Score {
    at_48_khz_with_style(
        pcm,
        if enhanced {
            AnalysisStyle::Enhanced
        } else {
            AnalysisStyle::Original
        },
    )
}

fn at_48_khz_with_style(pcm: &[f32], style: AnalysisStyle) -> Score {
    let mut analyzer = Analyzer::with_style(48_000, Band::new(0, 0, 0), style).unwrap();
    let canceled = AtomicBool::new(false);
    for chunk in pcm.chunks(773) {
        assert!(analyzer.push(chunk, 1, &canceled));
    }
    analyzer.finish().unwrap()
}

#[test]
fn crisp_hits_render_as_single_taps_at_drum_and_cymbal_attacks() {
    let kicks = [127, 1151, 2179, 3203];
    let snares = [463, 1489, 2513, 3539];
    let hats = [798, 1827, 2852, 3877];
    let mut pcm: Vec<_> = (0..48 * 4200)
        .map(|i| 0.11 * (TAU * 233.0 * i as f32 / 48_000.0).sin())
        .collect();
    for start in kicks {
        for (i, sample) in pcm[start * 48..][..4800].iter_mut().enumerate() {
            let t = i as f32 / 48_000.0;
            *sample += 0.29 * (TAU * 64.0 * t).sin() * (-t / 0.036).exp();
        }
    }
    let mut seed = 1189u32;
    for (starts, decay, gain, smoothing) in
        [(snares, 0.028f32, 0.56, 0.36), (hats, 0.009, 0.42, 0.65)]
    {
        for start in starts {
            // A loud snare accent gets a continuous tail in the original
            // engine; quieter hats already use discrete pulses.
            let gain = if start == snares[1] {
                gain * 1.85
            } else {
                gain
            };
            let mut band = 0.0;
            let mut low = 0.0;
            for (i, sample) in pcm[start * 48..][..3600].iter_mut().enumerate() {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                let noise = seed as f32 / (u32::MAX as f32 / 2.0) - 1.0;
                band += smoothing * (noise - band);
                low += 0.08 * (band - low);
                *sample += gain * (band - low) * (-(i as f32) / (48_000.0 * decay)).exp();
            }
        }
    }
    let original = at_48_khz_with_style(&pcm, AnalysisStyle::Original);
    let crisp = at_48_khz_with_style(&pcm, AnalysisStyle::shared(false));
    assert_eq!(crisp.melody, original.melody);
    assert_eq!(crisp.beats.len(), original.beats.len());
    assert!(
        original.beats.iter().any(|beat| {
            beat.texture == 1 && snares.iter().any(|&ms| beat.ms.abs_diff(ms as u32) < 28)
        }),
        "expected a snare tail in the original: {:?}",
        original
            .beats
            .iter()
            .map(|b| (b.ms, b.texture, b.intensity))
            .collect::<Vec<_>>()
    );
    let mut events = Vec::new();
    let mut config = profile(85);
    config.length = 175;
    crisp.render(config, 0, crisp.duration, |event| events.push(event));
    let hits_near = |ms: u32, tolerance| {
        events
            .iter()
            .filter(move |event| event.start.abs_diff(ms) <= tolerance)
    };
    for ms in snares.into_iter().chain(hats).map(|ms| ms as u32) {
        let taps: Vec<_> = hits_near(ms, 5).collect();
        assert_eq!(
            taps.len(),
            1,
            "at {ms}: {:?}",
            hits_near(ms, 20).collect::<Vec<_>>()
        );
        assert_eq!(taps[0].texture, 0, "expected a single transient at {ms}");
        assert!(taps[0].sharpness >= 0.72);
        assert!(!events.iter().any(|e| e.start > ms + 5 && e.start < ms + 70));
    }
    for ms in kicks.map(|ms| ms as u32) {
        let base = original
            .beats
            .iter()
            .find(|p| p.ms.abs_diff(ms) < 28)
            .unwrap();
        assert_eq!(base.texture, 1);
        assert!(crisp.beats.contains(base), "changed the kick at {ms}");
    }
    let enhanced = at_48_khz_with_style(&pcm, AnalysisStyle::shared(true));
    for ms in snares.into_iter().chain(hats).map(|ms| ms as u32) {
        assert!(
            enhanced
                .beats
                .iter()
                .any(|beat| { beat.texture == CRISP_TAP && beat.ms.abs_diff(ms) <= 5 }),
            "enhanced missed the crisp tap at {ms}"
        );
    }
}

#[test]
fn crisp_hits_do_not_turn_bright_sustained_tones_into_taps() {
    let pcm: Vec<_> = (0..96_000)
        .map(|n| {
            let t = n as f32 / 48_000.0;
            let hz = if n < 48_000 { 3330.0 } else { 4670.0 };
            if !(0.25..1.75).contains(&t) {
                0.0
            } else {
                0.3 * (TAU * hz * t).sin()
            }
        })
        .collect();
    let original = at_48_khz_with_style(&pcm, AnalysisStyle::Original);
    assert!(!original.beats.is_empty());
    assert_eq!(
        at_48_khz_with_style(&pcm, AnalysisStyle::Standard),
        original
    );
}

#[test]
fn enhanced_beats_refine_off_grid_impulses_without_losing_hits() {
    let starts: Vec<usize> = (0..16).map(|i| 10_240 + i * (20_480 + 31)).collect();
    let mut pcm = vec![0.0; starts.last().unwrap() + 9000];
    for &start in &starts {
        pcm[start] = 0.8;
    }
    let original = at_48_khz(&pcm, false);
    let improved = at_48_khz(&pcm, true);
    assert_eq!(original.beats.len(), starts.len());
    assert_eq!(improved.beats.len(), starts.len());
    for (hit, start) in improved.beats.iter().zip(starts) {
        let ground_truth = start as f32 * 1000.0 / 48_000.0;
        assert!(
            (hit.ms as f32 - ground_truth).abs() <= 3.0,
            "{} vs {ground_truth}",
            hit.ms
        );
    }
}

#[test]
fn enhanced_melody_distinguishes_low_notes_under_the_same_held_high_note() {
    let pcm: Vec<f32> = (0..96_000)
        .map(|i| {
            let t = i as f32 / 48_000.0;
            let hz = if t < 1.0 { 55.0 } else { 138.0 };
            0.28 * (TAU * hz * t).sin() + 0.10 * (TAU * 700.0 * t).sin()
        })
        .collect();
    let score = at_48_khz(&pcm, true);
    let mut config = profile(85);
    config.melody = 1;
    config.linear = 1;
    let sample = |at| {
        let mut result = None;
        score.render(config, at, at + 1, |event| result = Some(event));
        result.unwrap_or_else(|| panic!("missing sustained low melody at {at} ms"))
    };
    let low = sample(500);
    let high = sample(1500);
    assert!(low.intensity > 0.35 && high.intensity > 0.35);
    assert!(
        high.sharpness - low.sharpness > 0.10,
        "{} vs {}",
        low.sharpness,
        high.sharpness
    );
}

fn meter_example(pattern: &[(usize, f32)], beats: usize, enhanced: bool) -> Vec<super::Pulse> {
    let mut frames = vec![Bands::default(); beats * 32];
    for (i, block) in frames.chunks_mut(32).enumerate() {
        let (band, amplitude) = pattern[i % pattern.len()];
        block[10].energy[band] = amplitude;
        block[10].flux[band] = amplitude;
    }
    let clock = super::onset::Onsets::new(16_000);
    adaptive::beats(
        &frames,
        256,
        16_000,
        frames.len() as u32 * 16,
        &Dynamics::default(),
        enhanced.then_some(&clock),
        None,
    )
}

#[test]
fn enhanced_meter_reinforces_confirmed_downbeats_and_backbeats_without_moving_hits() {
    let pattern = [(0, 0.38), (2, 0.22), (0, 0.16), (2, 0.22)];
    let original = meter_example(&pattern, 20, false);
    let enhanced = meter_example(&pattern, 20, true);
    assert_eq!(enhanced.len(), 20);
    assert!(enhanced
        .iter()
        .zip(&original)
        .all(|(b, a)| a.ms == b.ms && a.duration == b.duration));
    for i in [8, 12] {
        assert!(enhanced[i].intensity > original[i].intensity + 0.02);
        assert!(enhanced[i + 1].intensity > original[i + 1].intensity + 0.01);
        assert_eq!(enhanced[i + 2], original[i + 2]);
        assert!(enhanced[i + 3].intensity > original[i + 3].intensity + 0.01);
    }
}

#[test]
fn enhanced_meter_leaves_even_beats_and_three_beat_patterns_alone() {
    for pattern in [vec![(0, 0.25)], vec![(0, 0.39), (2, 0.22), (2, 0.22)]] {
        assert_eq!(
            meter_example(&pattern, 24, true),
            meter_example(&pattern, 24, false)
        );
    }
}

#[test]
fn a_quieter_master_keeps_the_same_rhythm_at_default_sensitivity() {
    // Impulses have exactly known onset times and no trailing note to detect.
    let mut pcm = vec![0.0; 8 * 8192];
    for (i, block) in pcm.chunks_mut(8192).enumerate() {
        block[4096] = if i % 2 == 0 { 0.65 } else { 0.24 };
    }
    let original = analyze(&pcm);
    pcm.iter_mut().for_each(|x| *x *= 0.125);
    let quiet = analyze(&pcm);
    let onsets = |score: &Score, sensitivity| {
        let mut result = Vec::new();
        score.render(profile(sensitivity), 0, score.duration, |e| {
            if e.onset != 0 {
                result.push((e.start, e.intensity));
            }
        });
        result
    };
    let a = onsets(&original, 85);
    let b = onsets(&quiet, 85);
    assert_eq!(a.len(), 8, "{a:?}");
    assert_eq!(a.len(), b.len());
    for (i, ((time, drive), (other_time, other_drive))) in a.iter().zip(&b).enumerate() {
        assert!(time.abs_diff(256 + i as u32 * 512) <= 16);
        assert_eq!(time, other_time);
        assert!((drive - other_drive).abs() < 0.03);
    }
    let strict = onsets(&original, 40);
    assert!(!strict.is_empty() && strict.len() < a.len());
    assert!(strict.iter().all(|event| a.contains(event)));
}

// Isolate calibration from the FFT: one short bass attack every 512 ms
// against a constant midrange backing. The backing has no positive flux.
fn rhythm(amplitudes: &[f32]) -> Vec<f32> {
    let mut frames = vec![Bands::default(); amplitudes.len() * 32];
    for frame in &mut frames {
        frame.energy[2] = 0.20;
    }
    for (block, &amplitude) in frames.chunks_mut(32).zip(amplitudes) {
        block[16].energy[0] = amplitude;
        block[16].flux[0] = amplitude;
    }
    let beats = adaptive::beats(
        &frames,
        256,
        16_000,
        frames.len() as u32 * 16,
        &Dynamics::default(),
        None,
        None,
    );
    assert!(beats
        .windows(2)
        .all(|w| w[0].ms + u32::from(w[0].duration) + 18 <= w[1].ms));
    beats
        .iter()
        .filter(|p| p.ms >= 128 && p.intensity >= profile(85).threshold())
        .map(|p| p.intensity)
        .collect()
}

#[test]
fn a_single_drop_does_not_erase_the_rest_of_the_song() {
    let mut hits = [0.035; 16];
    let baseline = rhythm(&hits);
    hits[8] = 0.95;
    let with_drop = rhythm(&hits);
    assert_eq!(baseline.len(), hits.len());
    assert_eq!(with_drop.len(), hits.len());
    assert!(with_drop[8] > baseline[8] + 0.10);
    for i in 0..hits.len() {
        if i != 8 {
            assert!((baseline[i] - with_drop[i]).abs() < 0.10);
        }
    }
}

#[test]
fn compressed_accents_stand_out_but_an_even_train_stays_even() {
    let accents = rhythm(&[0.20, 0.14].repeat(8));
    assert_eq!(accents.len(), 16);
    for pair in accents.chunks_exact(2) {
        assert!(pair[0] - pair[1] > 0.14, "{pair:?}");
    }
    let even = rhythm(&[0.20; 16]);
    assert_eq!(even.len(), 16);
    assert!(even.windows(2).all(|w| (w[0] - w[1]).abs() < 0.08));
}

#[test]
fn quiet_verse_is_still_present_but_weaker_than_the_chorus() {
    let mut hits = [0.25; 24];
    hits[..12].fill(0.015);
    let drive = rhythm(&hits);
    assert_eq!(drive.len(), hits.len());
    assert!(drive[4] > profile(85).threshold());
    assert!(drive[16] - drive[4] > 0.25);
}

#[test]
fn a_fast_hat_roll_retains_its_timing_without_turning_into_heavy_punches() {
    let hats = |spacing: usize| {
        let mut frames = vec![Bands::default(); spacing * 24];
        for block in frames.chunks_mut(spacing) {
            block[spacing / 2].energy[3] = 0.2;
            block[spacing / 2].flux[3] = 0.2;
        }
        adaptive::beats(
            &frames,
            256,
            16_000,
            frames.len() as u32 * 16,
            &Dynamics::default(),
            None,
            None,
        )
    };
    let sparse = hats(32);
    let roll = hats(8);
    assert_eq!(sparse.len(), 24);
    assert_eq!(roll.len(), 24);
    assert!(roll.windows(2).all(|w| w[1].ms - w[0].ms == 128));
    assert!(sparse[12].intensity - roll[12].intensity > 0.16);
    assert_eq!(roll[12].texture, 0);
}

#[test]
fn silence_and_sub_noise_floor_input_are_not_normalized_into_music() {
    for gain in [0.0, 0.00001] {
        let samples: Vec<_> = (0..16_000)
            .map(|i| gain * (i as f32 * 0.12).sin())
            .collect();
        let score = analyze(&samples);
        assert!(score.beats.is_empty() && score.melody.is_empty());
    }
}

#[test]
fn melody_prefers_a_sustained_note_over_a_stationary_broadband_bed() {
    let frame = Frame {
        energy: 0.1,
        tonal_share: 0.01,
        ..Frame::default()
    };
    let mut contour = vec![frame; 120];
    for f in &mut contour[40..80] {
        f.tonal_share = 0.55;
    }
    Dynamics::measure(&contour).shape_contour(&mut contour);
    assert!(contour[30].energy < profile(85).threshold());
    assert!(contour[60].energy > 0.65);
    assert!(contour[100].energy < profile(85).threshold());
}

#[test]
fn a_new_partial_under_a_held_chord_is_not_confused_with_pitch_drift() {
    let mut detector = super::tonal::Detector::default();
    let mut previous = [0.0; 160];
    previous[15] = 0.8;
    previous[24] = 0.4;
    let mut current = previous;
    current[24] = 0.0;
    current[25] = 0.4;
    let mut frame = Frame::default();
    let drift = detector.measure(&current, &previous, 20.0, 1.0, &mut frame);
    assert_eq!(drift.rise, 0.0);

    // Same total energy, same loudest partial, but the second voice changes.
    current[25] = 0.0;
    current[50] = 0.4;
    let key = detector.measure(&current, &previous, 20.0, 1.0, &mut frame);
    assert!((key.level - drift.level).abs() < 1e-5);
    assert!(key.rise > 0.35);
    assert!(key.sharpness > drift.sharpness + 0.20);
}

#[test]
fn holding_a_chord_does_not_generate_repeated_strikes_or_duck_the_body() {
    // Repeat an exact period so that any movement after the first strike
    // would be from the analysis, not beating between the two voices.
    let pcm: Vec<_> = (0..3 * 16_000)
        .map(|i| {
            let phase = TAU * (i % 64) as f32 / 64.0;
            0.2 * (2.0 * phase).sin() + 0.15 * (3.0 * phase).sin()
        })
        .collect();
    let score = analyze(&pcm);
    assert_eq!(score.beats.len(), 1);
    let mut config = profile(85);
    config.melody = 1;
    config.linear = 1;
    let mut held = Vec::new();
    score.render(config, 500, 2500, |e| held.push(e.intensity));
    assert_eq!(held.len(), 80);
    assert!(held.iter().all(|&x| x > 0.7 && (x - held[0]).abs() < 0.03));
}

#[test]
fn quiet_overlapping_keys_keep_their_attack_and_release_before_a_loud_chorus() {
    // A constant two-note accompaniment, keys with overlapping decays, then
    // a chorus well above the intro. No silence to help segment the notes.
    let keys = [500.0, 750.0, 562.5, 875.0, 625.0, 1000.0, 500.0, 750.0];
    let mut pcm: Vec<f32> = (0..6 * 16_000)
        .map(|sample| {
            let t = sample as f32 / 16_000.0;
            if t >= 4.0 {
                return 0.5 * (TAU * 500.0 * t).sin();
            }
            let mut x = 0.075 * (TAU * 250.0 * t).sin() + 0.03 * (TAU * 375.0 * t).sin();
            for (i, &hz) in keys.iter().enumerate() {
                let age = (t - 0.5 - 0.4 * i as f32).max(0.0);
                let phase = TAU * hz * age;
                let level = 0.075 * (age / 0.006).min(1.0) * (-age / 0.32).exp();
                x += level * (phase.sin() + 0.25 * (2.0 * phase).sin());
            }
            x
        })
        .collect();
    let score = analyze(&pcm);
    pcm.iter_mut().for_each(|x| *x *= 0.25);
    let quiet = analyze(&pcm);
    let peak = |score: &Score, from, to| {
        let mut config = profile(85);
        config.melody = 1;
        config.linear = 1;
        let mut value = 0.0f32;
        score.render(config, from, to, |e| {
            value = value.max(e.intensity).max(e.end_intensity);
        });
        value
    };
    let chorus = peak(&score, 4500, 5500);
    for i in 0..keys.len() as u32 {
        let ms = 500 + i * 400;
        let strike = peak(&score, ms - 25, ms + 75);
        let tail = peak(&score, ms + 225, ms + 300);
        assert!(strike > tail + 0.14, "{ms} ms: {strike} vs {tail}");
        assert!(chorus > strike + 0.15);
        assert!((peak(&quiet, ms - 25, ms + 75) - strike).abs() < 0.04);
    }
    // Both pitches are in the very same beat band. Neither should collapse
    // to a hat click, and the octave should change the tactile color.
    let key = |ms| {
        score
            .beats
            .iter()
            .find(|p| p.ms.abs_diff(ms) < 40 && p.intensity >= profile(85).threshold())
            .unwrap_or_else(|| panic!("missing key at {ms} ms"))
    };
    let low = key(500);
    let high = key(2500);
    assert!(low.duration > 50 && high.duration > 50);
    assert!(high.sharpness > low.sharpness + 0.10);
}

#[test]
fn sensitivity_gates_inside_a_phrase_without_losing_a_peak_on_seek() {
    let mut score = analyze(&vec![0.0; 16_000]);
    let mut analyzer = Analyzer::new(16_000, score.band).unwrap();
    analyzer.contour = vec![
        Frame {
            energy: 0.1,
            ..Frame::default()
        };
        40
    ];
    analyzer.contour[12].energy = 0.9;
    score.melody = analyzer.phrases(1000, 0.04, |frame| frame.energy);
    let render = |sensitivity| {
        let mut config = profile(sensitivity);
        config.melody = 1;
        let mut events = Vec::new();
        score.render(config, 113, 410, |event| events.push(event));
        events
    };
    let events = render(85);
    assert_eq!(events.len(), 2);
    assert_eq!(events[0].start, 275);
    assert_eq!(events[1].start, 300);
    assert!(events[1].intensity > 0.8);
    assert!(events.iter().all(|e| e.onset == 0));
    assert!(render(100).len() > events.len());
}

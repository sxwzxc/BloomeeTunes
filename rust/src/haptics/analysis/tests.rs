use super::adaptive::{self, Bands};
use super::{Analyzer, Band, Frame, Score};
use crate::haptics::RenderProfile;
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
    let beats = adaptive::beats(&frames, 256, 16_000, frames.len() as u32 * 16);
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
        adaptive::beats(&frames, 256, 16_000, frames.len() as u32 * 16)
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
    adaptive::shape_contour(&mut contour);
    assert!(contour[30].energy < profile(85).threshold());
    assert!(contour[60].energy > 0.65);
    assert!(contour[100].energy < profile(85).threshold());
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

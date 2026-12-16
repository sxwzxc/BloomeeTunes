use super::{
    cache, decode,
    reaccent::{Reaccent, ReaccentOutput},
    AnalysisStyle, Band, Pulse, Score, CRISP_TAP, CRISP_TAP_MS,
};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;

#[test]
#[ignore = "set HAPTIC_CLIPS_DIR to a directory of comparison WAV clips"]
fn haptics_export_comparison_scores() {
    let dir = PathBuf::from(std::env::var_os("HAPTIC_CLIPS_DIR").expect("HAPTIC_CLIPS_DIR"));
    let mut clips: Vec<_> = fs::read_dir(&dir)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "wav"))
        .collect();
    clips.sort();
    assert!(!clips.is_empty(), "No comparison WAV clips found");
    let canceled = AtomicBool::new(false);
    for clip in clips {
        let score = decode(
            &clip,
            Band::new(0, 0, 0),
            &canceled,
            AnalysisStyle::Standard,
        )
        .unwrap_or_else(|| panic!("Could not analyze {clip:?}"));
        fs::write(clip.with_extension("bh2"), cache::encode(&score)).unwrap();
        let enhanced = decode(
            &clip,
            Band::new(0, 0, 0),
            &canceled,
            AnalysisStyle::Enhanced,
        )
        .unwrap_or_else(|| panic!("Could not analyze {clip:?} with Rust Enhanced"));
        fs::write(
            clip.with_extension("enhanced.bh2"),
            cache::encode(&enhanced),
        )
        .unwrap();
    }
    let pulse = |ms| Pulse {
        ms,
        duration: 142,
        intensity: 1.0,
        sharpness: 0.4,
        attack: 0.65,
        decay: 0.65,
        texture: 1,
        level: 32,
        points: Vec::new(),
    };
    let tap = Score {
        band: Band::new(0, 0, 0),
        duration: 500,
        beats: vec![Pulse {
            duration: CRISP_TAP_MS,
            texture: CRISP_TAP,
            ..pulse(123)
        }],
        melody: Vec::new(),
        spectrum: Vec::new(),
        spectrum_high_hz: 8000,
    };
    fs::write(dir.join("crisp-hit.bh2"), cache::encode(&tap)).unwrap();
    let base = cache::encode(&Score {
        band: Band::new(0, 0, 0),
        duration: 500,
        // Match Auto's pre-existing 18 ms release, rather than only an overlap.
        beats: vec![
            Pulse {
                duration: 102,
                ..pulse(100)
            },
            pulse(220),
        ],
        melody: Vec::new(),
        spectrum: Vec::new(),
        spectrum_high_hz: 8000,
    });
    let reaccent = Reaccent {
        length: 100,
        sensitivity: 85,
        strength: 100,
        timing: 0,
        output: ReaccentOutput::AndroidEnvelope,
    };
    fs::write(dir.join("overlapping-beats.bh2"), &base).unwrap();
    fs::write(
        dir.join("overlapping-beats-reaccent.bh2"),
        reaccent.apply(&base).unwrap(),
    )
    .unwrap();
}

use super::{cache, decode, Band};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;

#[test]
#[ignore = "set HAPTIC_CLIPS_DIR to a directory of comparison WAV clips"]
fn haptics_export_comparison_scores() {
    let dir = PathBuf::from(std::env::var_os("HAPTIC_CLIPS_DIR").expect("HAPTIC_CLIPS_DIR"));
    let mut clips: Vec<_> = fs::read_dir(dir)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "wav"))
        .collect();
    clips.sort();
    assert!(!clips.is_empty(), "No comparison WAV clips found");
    let canceled = AtomicBool::new(false);
    for clip in clips {
        let score = decode(&clip, Band::new(0, 0, 0), &canceled)
            .unwrap_or_else(|| panic!("Could not analyze {clip:?}"));
        fs::write(clip.with_extension("bh2"), cache::encode(&score)).unwrap();
    }
}

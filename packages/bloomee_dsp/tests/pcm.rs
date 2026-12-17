use bloomee_dsp::{Error, Settings, StereoDsp, Surround};

const RATE: u32 = 48_000;

fn reverb(room: f32) -> Settings {
    Settings {
        reverb_mix: 1.0,
        room,
        ..Settings::default()
    }
}

fn impulse(frames: usize) -> Vec<f32> {
    let mut pcm = vec![0.0; frames * 2];
    pcm[..2].fill(0.5);
    pcm
}

fn energy(samples: &[f32]) -> f32 {
    samples.iter().map(|sample| sample * sample).sum()
}

#[test]
fn default_is_exact_bypass_and_rejects_partial_frames() {
    let mut processor = StereoDsp::new(RATE).unwrap();
    let mut pcm = [-0.0, 0.2, -0.4, 1.0];
    let bits = pcm.map(f32::to_bits);
    processor.process(&mut pcm).unwrap();
    assert_eq!(pcm.map(f32::to_bits), bits);
    assert_eq!(
        processor.process(&mut pcm[..3]),
        Err(Error::IncompleteFrame)
    );
    assert_eq!(processor.configure(reverb(f32::NAN)), Err(Error::Settings));
    assert!(matches!(StereoDsp::new(0), Err(Error::SampleRate)));
}

#[test]
fn room_has_a_tail_and_reset_clears_it_without_changing_settings() {
    for rate in [8_000, 44_100, 48_000, 96_000, 192_000] {
        let mut processor = StereoDsp::new(rate).unwrap();
        processor.configure(reverb(0.8)).unwrap();
        processor.reset();
        let mut pcm = impulse(rate as usize / 2);
        processor.process(&mut pcm).unwrap();
        assert!(energy(&pcm[2..]) > 0.001, "rate={rate}");
        assert!(pcm.chunks_exact(2).any(|frame| frame[0] != frame[1]));
        let mut still_ringing = [0.0; 4096];
        processor.process(&mut still_ringing).unwrap();
        assert!(energy(&still_ringing) > 0.0);
        processor.reset();
        let mut silence = [0.0; 4096];
        processor.process(&mut silence).unwrap();
        assert_eq!(energy(&silence), 0.0);
        let mut again = impulse(rate as usize / 2);
        processor.process(&mut again).unwrap();
        assert_eq!(pcm, again);
    }
}

#[test]
fn larger_room_sustains_more_late_energy() {
    let render = |room| {
        let mut processor = StereoDsp::new(RATE).unwrap();
        processor.configure(reverb(room)).unwrap();
        processor.reset();
        let mut pcm = impulse(RATE as usize);
        processor.process(&mut pcm).unwrap();
        energy(&pcm[RATE as usize..])
    };
    assert!(render(0.9) > 10.0 * render(0.15));
}

#[test]
fn widening_boosts_side_without_moving_center_and_headphones_add_delay() {
    let mut processor = StereoDsp::new(RATE).unwrap();
    let mut settings = Settings {
        surround: Surround::Wide,
        surround_strength: 1.0,
        ..Settings::default()
    };
    processor.configure(settings).unwrap();
    processor.reset();
    let mut frames = [0.25, 0.25, 0.25, -0.25, 1.0, -1.0];
    processor.process(&mut frames).unwrap();
    assert_eq!(frames[..2], [0.25, 0.25]);
    assert!(frames[2] > 0.25 && frames[3] == -frames[2]);
    assert_eq!(frames[4..], [1.0, -1.0]);

    settings.surround = Surround::Headphones;
    processor.configure(settings).unwrap();
    processor.reset();
    let mut pcm = impulse(1024);
    pcm[1] = 0.0;
    processor.process(&mut pcm).unwrap();
    assert_eq!(pcm[0], 0.5);
    assert!(pcm[2 * 384 + 1] > 0.07);
}

#[test]
fn rendering_is_independent_of_block_size_and_deck_state() {
    let settings = Settings {
        surround: Surround::Headphones,
        surround_strength: 1.0,
        ..reverb(0.8)
    };
    let mut deck_a = StereoDsp::new(RATE).unwrap();
    let mut deck_b = StereoDsp::new(RATE).unwrap();
    deck_a.configure(settings).unwrap();
    deck_b.configure(settings).unwrap();
    let mut contiguous = impulse(8000);
    let mut blocks = contiguous.clone();
    deck_a.process(&mut contiguous).unwrap();
    for block in blocks.chunks_mut(226) {
        deck_b.process(block).unwrap();
    }
    assert_eq!(contiguous, blocks);
}

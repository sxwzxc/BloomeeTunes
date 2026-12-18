use bloomee_dsp::{CrossfeedPreset, Error, RoomPreset, Settings, StereoDsp, Surround};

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
fn hall_preserves_direct_transient_and_adds_audible_tail() {
    let mut processor = StereoDsp::new(RATE).unwrap();
    processor
        .configure(Settings {
            reverb_preset: RoomPreset::MediumHall2,
            reverb_mix: 0.30,
            room: 0.55,
            ..Settings::default()
        })
        .unwrap();
    processor.reset();
    let mut pcm = impulse(RATE as usize);
    processor.process(&mut pcm).unwrap();
    let dry_peak = pcm[0];
    let tail_energy = energy(&pcm[(RATE as usize / 5)..]);
    assert!(
        dry_peak >= 0.485 && tail_energy >= 0.0005,
        "0.5 input: direct peak={dry_peak}, late energy={tail_energy}"
    );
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
        // The modulation clock also advances through silent frames.
        processor.reset();
        let mut again = impulse(rate as usize / 2);
        processor.process(&mut again).unwrap();
        assert!(pcm == again, "reset changed the response at {rate} Hz");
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
    processor.configure(settings.clone()).unwrap();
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
fn soundstage_controls_side_energy_and_preserves_channel_symmetry() {
    for rate in [8_000, 44_100, 48_000, 96_000, 192_000] {
        let mut processor = StereoDsp::new(rate).unwrap();
        let dry = (0..2048)
            .flat_map(|i| {
                let x = 0.2 * (std::f32::consts::TAU * 440.0 * i as f32 / rate as f32).sin();
                [x, -x]
            })
            .collect::<Vec<_>>();
        let mut render = |width| {
            processor
                .configure(Settings {
                    stereo_width: width,
                    ..Settings::default()
                })
                .unwrap();
            processor.reset();
            let mut pcm = dry.clone();
            processor.process(&mut pcm).unwrap();
            assert!(pcm
                .chunks_exact(2)
                .all(|f| f[0].is_finite() && f[0] == -f[1]));
            pcm
        };
        assert!(
            energy(&render(0.75)) > 2.0 * energy(&render(0.30)),
            "rate={rate}"
        );
        assert_eq!(render(0.50), dry);
    }
}

#[test]
fn bs2b_presets_feed_the_other_channel_and_have_distinct_responses() {
    let render = |preset| {
        let mut processor = StereoDsp::new(RATE).unwrap();
        processor
            .configure(Settings {
                crossfeed: preset,
                ..Settings::default()
            })
            .unwrap();
        let mut pcm = impulse(256);
        pcm[1] = 0.0;
        processor.process(&mut pcm).unwrap();
        assert!(pcm[1] > pcm[3] && pcm[3] > 0.0);
        processor.reset();
        let mut mirrored = impulse(256);
        mirrored[0] = 0.0;
        processor.process(&mut mirrored).unwrap();
        for (left, right) in pcm.chunks_exact(2).zip(mirrored.chunks_exact(2)) {
            assert_eq!(left, &[right[1], right[0]]);
        }
        pcm
    };
    let weak = render(CrossfeedPreset::Bs2bWeak);
    let strong = render(CrossfeedPreset::Bs2bStrong);
    assert!((weak[1] - strong[1]).abs() > 0.001);
}

#[test]
fn differential_surround_delays_only_the_side_and_clears_it_on_reset() {
    let mut processor = StereoDsp::new(RATE).unwrap();
    processor
        .configure(Settings {
            differential_strength: 1.0,
            ..Settings::default()
        })
        .unwrap();
    let delay = 576;
    let dry = impulse(2 * delay);
    let mut centered = dry.clone();
    processor.process(&mut centered).unwrap();
    assert_eq!(centered, dry);

    let mut pcm = vec![0.0; 4 * delay];
    pcm[0] = 0.5;
    processor.process(&mut pcm).unwrap();
    assert_eq!(&pcm[..2], &[0.5, 0.0]);
    assert!(pcm[2..2 * delay].iter().all(|&x| x == 0.0));
    assert!(pcm[2 * delay] > 0.02);
    assert!(pcm[2 * delay..].chunks_exact(2).all(|f| f[0] == -f[1]));

    let mut pending = [0.2, -0.2];
    processor.process(&mut pending).unwrap();
    processor.reset();
    pcm.fill(0.0);
    processor.process(&mut pcm).unwrap();
    assert!(pcm.iter().all(|&x| x == 0.0));
}

#[test]
fn rendering_is_independent_of_block_size_and_deck_state() {
    let settings = Settings {
        stereo_width: 0.65,
        crossfeed: CrossfeedPreset::Bs2bWeak,
        differential_strength: 0.6,
        bass_gain_db: 8.0,
        compression: 0.4,
        ..reverb(0.8)
    };
    let mut deck_a = StereoDsp::new(RATE).unwrap();
    let mut deck_b = StereoDsp::new(RATE).unwrap();
    deck_a.configure(settings.clone()).unwrap();
    deck_b.configure(settings).unwrap();
    let mut contiguous = impulse(8000);
    let mut blocks = contiguous.clone();
    deck_a.process(&mut contiguous).unwrap();
    for block in blocks.chunks_mut(226) {
        deck_b.process(block).unwrap();
    }
    assert!(
        contiguous == blocks,
        "combined effects changed with block size"
    );
}

#[test]
fn bass_follows_the_dominant_low_frequency_without_boosting_the_treble() {
    let ratio = |hz: f32| {
        let mut pcm = (0..RATE * 2)
            .flat_map(|i| [0.12 * (std::f32::consts::TAU * hz * i as f32 / RATE as f32).sin(); 2])
            .collect::<Vec<_>>();
        let dry = energy(&pcm[2 * RATE as usize..]);
        let mut dsp = StereoDsp::new(RATE).unwrap();
        dsp.configure(Settings {
            bass_gain_db: 9.0,
            ..Settings::default()
        })
        .unwrap();
        dsp.process(&mut pcm).unwrap();
        (energy(&pcm[2 * RATE as usize..]) / dry).sqrt()
    };
    assert!(ratio(62.5) > 1.7);
    assert!(ratio(156.25) > 1.6);
    assert!((ratio(1000.0) - 1.0).abs() < 0.08);
}

#[test]
fn compander_reduces_a_loud_burst_and_recovers_during_steady_audio() {
    let begin = RATE as usize / 2;
    let dry = (0..RATE as usize * 2)
        .flat_map(|i| {
            let level = if i < begin { 0.015 } else { 0.45 };
            let x = level * (std::f32::consts::TAU * 441.0 * i as f32 / RATE as f32).sin();
            [x, x * 0.5]
        })
        .collect::<Vec<_>>();
    let mut pcm = dry.clone();
    let mut dsp = StereoDsp::new(RATE).unwrap();
    dsp.configure(Settings {
        compression: 0.55,
        ..Settings::default()
    })
    .unwrap();
    dsp.process(&mut pcm).unwrap();
    let range = (begin + 480) * 2..(begin + 2400) * 2;
    let ratio = (energy(&pcm[range.clone()]) / energy(&dry[range])).sqrt();
    assert!(ratio < 0.75, "initial level ratio={ratio}");
    let late = RATE as usize * 3..;
    assert!(energy(&pcm[late.clone()]) > 0.75 * energy(&dry[late]));
    assert!(pcm
        .chunks_exact(2)
        .all(|frame| (frame[0] * 0.5 - frame[1]).abs() < 1e-6));
}

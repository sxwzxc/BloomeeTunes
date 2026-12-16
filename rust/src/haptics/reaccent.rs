#[cfg(any(target_os = "android", test))]
use super::cache;
use super::{scaled_pulse_duration, Pulse, RenderProfile, CRISP_TAP};

const STRONG: f32 = 0.72;
const DIRECT_PAUSE_MS: u32 = 36;
// Android's continuous renderer takes peaks over 28 ms buckets, including
// both edges. Allow at least one full silent bucket when spacing permits.
#[cfg(any(target_os = "android", test))]
const ENVELOPE_PAUSE_MS: u32 = 70;
const MIN_BODY_MS: u32 = 26;
const MAX_TAIL_MS: u32 = 540;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum ReaccentOutput {
    #[cfg(any(target_os = "android", test))]
    AndroidDirect,
    #[cfg(any(target_os = "android", test))]
    AndroidEnvelope,
    CoreHaptics,
}

#[derive(PartialEq, Eq)]
pub(super) struct Reaccent {
    pub length: u32,
    pub sensitivity: u32,
    pub strength: u32,
    pub timing: i32,
    pub output: ReaccentOutput,
}

impl Reaccent {
    pub(super) fn core_haptics(profile: RenderProfile) -> Self {
        Self {
            length: profile.length.clamp(50, 175),
            sensitivity: profile.sensitivity.min(100),
            strength: 100,
            timing: profile.offset.clamp(-200, 1000),
            output: ReaccentOutput::CoreHaptics,
        }
    }

    #[cfg(any(target_os = "android", test))]
    pub(super) fn apply(&self, bytes: &[u8]) -> Option<Vec<u8>> {
        let mut score = cache::decode(bytes)?;
        self.shape(&mut score.beats);
        Some(cache::encode(&score))
    }

    pub(super) fn shape(&self, beats: &mut [Pulse]) {
        let threshold = 0.92 - 0.88 * self.sensitivity.min(100) as f32 / 100.0;
        let strong = STRONG.max(threshold);
        let timing = self.timing.clamp(-200, 1000);
        let start = |pulse: &Pulse| pulse.ms.saturating_add_signed(timing);
        let pause = match self.output {
            #[cfg(any(target_os = "android", test))]
            ReaccentOutput::AndroidEnvelope => ENVELOPE_PAUSE_MS,
            _ => DIRECT_PAUSE_MS,
        };
        // A crisp hit can trigger reaccent, but has no tail to trim. Ordinary
        // Core Haptics transients likewise have no adjustable duration.
        let has_tail = |pulse: &Pulse| {
            pulse.texture != CRISP_TAP
                && (self.output != ReaccentOutput::CoreHaptics
                    || (pulse.texture != 0 && pulse.points.is_empty()))
        };

        for index in 1..beats.len() {
            let (earlier, current) = beats.split_at_mut(index);
            let incoming = &current[0];
            if incoming.intensity < strong {
                continue;
            }
            let at = start(incoming);
            let gap_start = at.saturating_sub(pause);
            let relevant = earlier.partition_point(|pulse| start(pulse) + MAX_TAIL_MS < gap_start);
            let earlier = &mut earlier[relevant..];
            // Auto can already leave a short release gap. Treat a strong
            // tail entering the desired pause just like an overlapping hit.
            if !earlier.iter().any(|pulse| {
                let began = start(pulse);
                has_tail(pulse)
                    && pulse.intensity >= strong
                    && began < at
                    && began + self.duration(pulse.duration) > gap_start
            }) {
                continue;
            }

            for pulse in earlier {
                let elapsed = at - start(pulse);
                if !has_tail(pulse) || pulse.intensity < threshold || elapsed <= MIN_BODY_MS {
                    continue;
                }
                let budget = elapsed.saturating_sub(pause).max(MIN_BODY_MS);
                if self.duration(pulse.duration) <= budget {
                    continue;
                }
                // Preserve the attack and all user strength settings; only
                // reduce the stored tail length that the device will scale.
                let (mut lo, mut hi) = (1, pulse.duration);
                while lo < hi {
                    let middle = lo + (hi - lo).div_ceil(2);
                    if self.duration(middle) <= budget {
                        lo = middle;
                    } else {
                        hi = middle - 1;
                    }
                }
                pulse.duration = lo;
            }
        }
    }

    fn duration(&self, nominal: u16) -> u32 {
        let scaled = scaled_pulse_duration(nominal, self.length);
        #[cfg(any(target_os = "android", test))]
        if self.output == ReaccentOutput::AndroidDirect {
            // The Android device may stretch a hit by up to 18% at 200% strength.
            let overdrive = self.strength.clamp(100, 200) - 100;
            return (scaled * (10_000 + 18 * overdrive))
                .div_ceil(10_000)
                .max(24);
        }
        scaled
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::haptics::{Band, Score, CRISP_TAP_MS};

    fn beat(ms: u32, duration: u16, intensity: f32) -> Pulse {
        Pulse {
            ms,
            duration,
            intensity,
            sharpness: 0.4,
            attack: 0.7,
            decay: 0.65,
            texture: 1,
            level: 30,
            points: Vec::new(),
        }
    }

    fn score(beats: Vec<Pulse>) -> Score {
        Score {
            band: Band::new(0, 0, 0),
            duration: 1200,
            beats,
            melody: vec![Pulse {
                texture: 2,
                points: vec![
                    crate::haptics::Point {
                        ms: 0,
                        intensity: 0.8,
                        sharpness: 0.4,
                    },
                    crate::haptics::Point {
                        ms: 750,
                        intensity: 0.7,
                        sharpness: 0.4,
                    },
                ],
                ..beat(0, 750, 0.8)
            }],
            spectrum: vec![[12; 24]; 4],
            spectrum_high_hz: 8000,
        }
    }

    fn profile() -> Reaccent {
        Reaccent {
            length: 100,
            sensitivity: 85,
            strength: 100,
            timing: 0,
            output: ReaccentOutput::AndroidDirect,
        }
    }

    #[test]
    fn inserts_a_pause_before_the_new_strong_beat_without_moving_it() {
        let original = score(vec![beat(100, 142, 1.0), beat(196, 131, 0.9)]);
        let bytes = cache::encode(&original);
        let changed = cache::decode(&profile().apply(&bytes).unwrap()).unwrap();
        assert_eq!(
            changed.beats,
            vec![beat(100, 60, 1.0), original.beats[1].clone()]
        );
        assert_eq!(changed.melody, original.melody);
        assert_eq!(changed.spectrum, original.spectrum);
        assert_eq!(cache::decode(&bytes).unwrap(), original);
    }

    #[test]
    fn continuous_output_gets_a_longer_pause_when_there_is_room() {
        let original = score(vec![beat(100, 142, 1.0), beat(220, 131, 0.9)]);
        let config = Reaccent {
            output: ReaccentOutput::AndroidEnvelope,
            ..profile()
        };
        let changed = cache::decode(&config.apply(&cache::encode(&original)).unwrap()).unwrap();
        assert_eq!(
            changed.beats,
            vec![beat(100, 50, 1.0), original.beats[1].clone()]
        );
    }

    #[test]
    fn a_strong_crisp_tap_triggers_reaccent_without_being_stretched_or_trimmed() {
        let tap = Pulse {
            texture: CRISP_TAP,
            ..beat(220, CRISP_TAP_MS, 0.9)
        };
        let base = score(vec![beat(100, 142, 1.0), tap.clone(), beat(265, 142, 0.95)]);
        for (output, duration) in [
            (ReaccentOutput::CoreHaptics, 84),
            (ReaccentOutput::AndroidDirect, 84),
            (ReaccentOutput::AndroidEnvelope, 50),
        ] {
            let config = Reaccent {
                output,
                ..profile()
            };
            let result = cache::decode(&config.apply(&cache::encode(&base)).unwrap()).unwrap();
            assert_eq!(
                result.beats,
                [beat(100, duration, 1.0), tap.clone(), base.beats[2].clone()]
            );
        }
    }

    #[test]
    fn expands_the_existing_auto_release_gap_before_a_strong_beat() {
        // Auto already leaves 18 ms: 100 + 102 = 202, second onset 220.
        let base = score(vec![beat(100, 102, 0.90), beat(220, 100, 0.84)]);
        let changed = cache::decode(&profile().apply(&cache::encode(&base)).unwrap()).unwrap();
        assert_eq!(
            changed.beats,
            vec![beat(100, 84, 0.90), base.beats[1].clone()]
        );
    }

    #[test]
    fn leaves_weak_already_separated_and_muted_hits_untouched() {
        for beats in [
            vec![beat(100, 142, 1.0), beat(196, 100, 0.50)],
            vec![beat(100, 142, 0.70), beat(196, 135, 0.95)],
            vec![beat(100, 142, 1.0), beat(400, 135, 0.95)],
            vec![beat(100, 142, 1.0), beat(196, 100, 0.80)],
        ]
        .into_iter()
        .enumerate()
        {
            let (index, beats) = beats;
            let config = Reaccent {
                sensitivity: if index == 3 { 0 } else { 85 },
                ..profile()
            };
            let bytes = cache::encode(&score(beats));
            assert_eq!(config.apply(&bytes).unwrap(), bytes);
        }
    }

    #[test]
    fn accounts_for_length_overdrive_and_preserves_the_previous_attack() {
        let original = score(vec![beat(100, 142, 1.0), beat(180, 140, 0.99)]);
        let bytes = cache::encode(&original);
        for config in [
            Reaccent {
                length: 175,
                strength: 200,
                ..profile()
            },
            Reaccent {
                length: 175,
                output: ReaccentOutput::AndroidEnvelope,
                ..profile()
            },
        ] {
            let changed = cache::decode(&config.apply(&bytes).unwrap()).unwrap();
            let previous = config.duration(changed.beats[0].duration);
            if config.output == ReaccentOutput::AndroidEnvelope {
                assert_eq!(previous, 26);
            } else {
                assert!((24..=44).contains(&previous), "{previous}");
            }
            assert_eq!(changed.beats[1], original.beats[1]);
        }
    }
}

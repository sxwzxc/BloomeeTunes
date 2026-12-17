mod ffi;
mod reverb;

use reverb::{Delay, Reverb};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Surround {
    #[default]
    Off,
    Wide,
    Headphones,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Settings {
    pub reverb_mix: f32,
    pub room: f32,
    pub surround: Surround,
    pub surround_strength: f32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    SampleRate,
    Settings,
    IncompleteFrame,
}

#[derive(Clone, Copy)]
struct Gains {
    wet: f32,
    feedback: f32,
    width: f32,
    headphones: f32,
}

impl From<Settings> for Gains {
    fn from(settings: Settings) -> Self {
        Self {
            wet: 0.6 * settings.reverb_mix,
            feedback: 0.30 + 0.58 * settings.room,
            width: if settings.surround == Surround::Wide {
                0.8 * settings.surround_strength
            } else {
                0.0
            },
            headphones: if settings.surround == Surround::Headphones {
                settings.surround_strength
            } else {
                0.0
            },
        }
    }
}

impl Gains {
    fn approach(&mut self, target: Self, coefficient: f32) {
        fn ramp(value: &mut f32, target: f32, coefficient: f32) {
            let delta = target - *value;
            *value += if delta.abs() < 1e-5 {
                delta
            } else {
                delta * coefficient
            };
        }

        ramp(&mut self.wet, target.wet, coefficient);
        ramp(&mut self.feedback, target.feedback, coefficient);
        ramp(&mut self.width, target.width, coefficient);
        ramp(&mut self.headphones, target.headphones, coefficient);
    }
}

/// One realtime-safe processor per stereo playback deck. Create/reset it
/// outside of the output callback; configure only at a block boundary.
pub struct StereoDsp {
    reverb: [Reverb; 2],
    headphone_delay: [Delay; 2],
    current: Gains,
    target: Gains,
    slew: f32,
}

impl StereoDsp {
    pub fn new(sample_rate: u32) -> Result<Self, Error> {
        if !(8_000..=192_000).contains(&sample_rate) {
            return Err(Error::SampleRate);
        }
        let sample_rate = sample_rate as f32;
        let defaults = Gains::from(Settings::default());
        Ok(Self {
            reverb: [Reverb::new(sample_rate, 0.0), Reverb::new(sample_rate, 0.9)],
            headphone_delay: [Delay::new(sample_rate, 8.0), Delay::new(sample_rate, 11.0)],
            current: defaults,
            target: defaults,
            slew: 1.0 - (-1.0 / (0.010 * sample_rate)).exp(),
        })
    }

    pub fn configure(&mut self, settings: Settings) -> Result<(), Error> {
        if ![
            settings.reverb_mix,
            settings.room,
            settings.surround_strength,
        ]
        .into_iter()
        .all(|value| (0.0..=1.0).contains(&value))
        {
            return Err(Error::Settings);
        }
        self.target = Gains::from(settings);
        Ok(())
    }

    pub fn reset(&mut self) {
        self.reverb.iter_mut().for_each(Reverb::reset);
        self.headphone_delay.iter_mut().for_each(Delay::reset);
        self.current = self.target;
    }

    pub fn process(&mut self, pcm: &mut [f32]) -> Result<(), Error> {
        if !pcm.chunks_exact(2).remainder().is_empty() {
            return Err(Error::IncompleteFrame);
        }

        for frame in pcm.chunks_exact_mut(2) {
            self.current.approach(self.target, self.slew);
            let gains = self.current;
            let (left, right) = (frame[0], frame[1]);

            // Feed both channels into decorrelated reverb tanks. Always
            // advance state so bypassing and re-enabling does not replay old sound.
            let wet_l = self.reverb[0].process(0.8 * left + 0.2 * right, gains.feedback);
            let wet_r = self.reverb[1].process(0.8 * right + 0.2 * left, gains.feedback);
            let l = left + gains.wet * (wet_l - left);
            let r = right + gains.wet * (wet_r - right);
            let delayed_l = self.headphone_delay[0].push(l);
            let delayed_r = self.headphone_delay[1].push(r);

            if gains.wet == 0.0 && gains.width == 0.0 && gains.headphones == 0.0 {
                continue; // Bit-exact bypass.
            }
            let side_boost = 0.5 * gains.width * (l - r);
            frame[0] = (l + side_boost + gains.headphones * (0.15 * delayed_r - 0.08 * r))
                .clamp(-1.0, 1.0);
            frame[1] = (r - side_boost + gains.headphones * (0.15 * delayed_l - 0.08 * l))
                .clamp(-1.0, 1.0);
        }
        Ok(())
    }
}

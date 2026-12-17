mod bass;
mod compander;
mod ffi;
mod reverb;
mod spatial;
mod viper;

use bass::DynamicBass;
use compander::Compander;
pub use reverb::RoomPreset;
use reverb::{Delay, RoomReverb};
pub use spatial::CrossfeedPreset;
use spatial::SpatialDsp;
use viper::ViperDsp;
pub use viper::{ViperEffect, ViperSettings};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Surround {
    #[default]
    Off,
    Wide,
    Headphones,
}

#[derive(Clone, Copy, Debug)]
pub struct Settings {
    pub reverb_preset: RoomPreset,
    pub reverb_mix: f32,
    pub room: f32,
    pub surround: Surround,
    pub surround_strength: f32,
    pub bass_gain_db: f32,
    pub compression: f32,
    pub compression_time_ms: u32,
    pub stereo_width: f32,
    pub crossfeed: CrossfeedPreset,
    pub differential_strength: f32,
    pub viper: ViperSettings,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            reverb_preset: RoomPreset::Custom,
            reverb_mix: 0.0,
            room: 0.0,
            surround: Surround::Off,
            surround_strength: 0.0,
            bass_gain_db: 0.0,
            compression: 0.0,
            compression_time_ms: 220,
            stereo_width: 0.5,
            crossfeed: CrossfeedPreset::Off,
            differential_strength: 0.0,
            viper: ViperSettings::default(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    SampleRate,
    Settings,
    IncompleteFrame,
    Allocation,
}

#[derive(Clone, Copy)]
struct Gains {
    wet: f32,
    width: f32,
    headphones: f32,
}

impl From<Settings> for Gains {
    fn from(settings: Settings) -> Self {
        Self {
            wet: settings.reverb_mix,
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
        ramp(&mut self.width, target.width, coefficient);
        ramp(&mut self.headphones, target.headphones, coefficient);
    }
}

/// One realtime-safe processor per stereo playback deck. Create/reset it
/// outside of the output callback; configure only at a block boundary.
pub struct StereoDsp {
    rate: u32,
    reverb: Option<RoomReverb>,
    bass: DynamicBass,
    bass_gain_db: f32,
    compander: Compander,
    compression: bool,
    spatial: SpatialDsp,
    viper: ViperDsp,
    limiter_envelope: f32,
    limiter_release: f32,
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
        let rate = sample_rate as f32;
        let defaults = Gains::from(Settings::default());
        Ok(Self {
            rate: sample_rate,
            reverb: None,
            bass: DynamicBass::new(rate),
            bass_gain_db: 0.0,
            compander: Compander::new(rate),
            compression: false,
            spatial: SpatialDsp::new(sample_rate),
            viper: ViperDsp::default(),
            limiter_envelope: 0.0,
            limiter_release: (-1.0 / (0.060 * rate)).exp(),
            headphone_delay: [Delay::new(rate, 8.0), Delay::new(rate, 11.0)],
            current: defaults,
            target: defaults,
            slew: 1.0 - (-1.0 / (0.010 * rate)).exp(),
        })
    }

    pub fn configure(&mut self, settings: Settings) -> Result<(), Error> {
        if ![
            settings.reverb_mix,
            settings.room,
            settings.surround_strength,
            settings.compression,
            settings.differential_strength,
        ]
        .into_iter()
        .all(|value| (0.0..=1.0).contains(&value))
            || !(0.0..=15.0).contains(&settings.bass_gain_db)
            || !(60..=300).contains(&settings.compression_time_ms)
            || !(0.30..=0.75).contains(&settings.stereo_width)
        {
            return Err(Error::Settings);
        }
        if settings.reverb_mix > 0.0 {
            if let Some(reverb) = &mut self.reverb {
                reverb.configure(
                    settings.reverb_preset,
                    settings.room,
                    self.target.wet == 0.0,
                );
            } else {
                self.reverb = Some(
                    RoomReverb::new(self.rate, settings.reverb_preset, settings.room)
                        .ok_or(Error::Allocation)?,
                );
            }
        }
        if self.bass_gain_db == 0.0 && settings.bass_gain_db > 0.0 {
            self.bass.reset();
        }
        if settings.compression > 0.0 && !self.compression {
            self.compander.reset();
        }
        self.bass_gain_db = settings.bass_gain_db;
        self.compression = settings.compression > 0.0;
        self.compander
            .configure(settings.compression, settings.compression_time_ms);
        self.spatial.configure(
            settings.stereo_width,
            settings.crossfeed,
            settings.differential_strength,
        );
        self.viper.configure(self.rate, settings.viper);
        self.target = Gains::from(settings);
        Ok(())
    }

    pub fn reset(&mut self) {
        if let Some(reverb) = &mut self.reverb {
            reverb.reset();
        }
        self.bass.reset();
        self.compander.reset();
        self.spatial.reset();
        self.viper.reset();
        self.limiter_envelope = 0.0;
        self.headphone_delay.iter_mut().for_each(Delay::reset);
        self.current = self.target;
    }

    pub fn process(&mut self, pcm: &mut [f32]) -> Result<(), Error> {
        if !pcm.chunks_exact(2).remainder().is_empty() {
            return Err(Error::IncompleteFrame);
        }

        let spatial = self.spatial.enabled();
        let viper = self.viper.enabled();
        for frame in pcm.chunks_exact_mut(2) {
            self.current.approach(self.target, self.slew);
            let gains = self.current;
            let mut signal = [frame[0], frame[1]];
            if self.bass_gain_db > 0.0 {
                signal = self.bass.process(signal, self.bass_gain_db);
            }
            if self.compression {
                signal = self.compander.process(signal);
            }
            if spatial {
                signal = self.spatial.process(signal);
            }
            if let Some(reverb) = self.reverb.as_mut().filter(|_| gains.wet > 0.0) {
                let [wet_l, wet_r] = reverb.process(signal);
                signal[0] += gains.wet * wet_l;
                signal[1] += gains.wet * wet_r;
            }
            let [l, r] = signal;
            let delayed_l = self.headphone_delay[0].push(l);
            let delayed_r = self.headphone_delay[1].push(r);

            let limit =
                viper || spatial || self.bass_gain_db > 0.0 || self.compression || gains.wet > 0.0;
            if !limit && gains.width == 0.0 && gains.headphones == 0.0 {
                continue; // Bit-exact bypass.
            }
            let side_boost = 0.5 * gains.width * (l - r);
            let mut output = [
                l + side_boost + gains.headphones * (0.15 * delayed_r - 0.08 * r),
                r - side_boost + gains.headphones * (0.15 * delayed_l - 0.08 * l),
            ];
            if viper {
                output = self
                    .viper
                    .process(output.map(|x| if x.is_finite() { x } else { 0.0 }));
            }
            let output = if limit {
                // JamesDSP's stereo-linked peak limiter, with its -0.1 dBFS ceiling.
                const CEILING: f32 = 0.988_553_1;
                let peak = output[0].abs().max(output[1].abs()).max(CEILING);
                self.limiter_envelope =
                    peak.max(peak + self.limiter_release * (self.limiter_envelope - peak));
                output.map(|sample| sample * (CEILING / self.limiter_envelope))
            } else {
                self.limiter_envelope = 0.0;
                output.map(|sample| sample.clamp(-1.0, 1.0))
            };
            frame.copy_from_slice(&output);
        }
        Ok(())
    }
}

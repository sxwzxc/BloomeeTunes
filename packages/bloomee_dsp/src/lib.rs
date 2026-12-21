mod bass;
mod catalog;
mod compander;
mod ffi;
mod output;
mod oversampling;
mod reverb;
mod spatial;
mod spectrum;
mod viper;

use bass::DynamicBass;
use catalog::CatalogChain;
pub use catalog::{catalog_ids, catalog_parameters, MAX_CATALOG_STAGES};
use compander::Compander;
use output::{finite, Output};
pub use oversampling::Oversampling;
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

#[derive(Clone, Debug)]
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

impl From<&Settings> for Gains {
    fn from(settings: &Settings) -> Self {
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
    catalog: CatalogChain,
    output: Output,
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
        let defaults = Gains::from(&Settings::default());
        Ok(Self {
            rate: sample_rate,
            reverb: None,
            bass: DynamicBass::new(rate),
            bass_gain_db: 0.0,
            compander: Compander::new(rate),
            compression: false,
            spatial: SpatialDsp::new(sample_rate),
            viper: ViperDsp::default(),
            catalog: CatalogChain::default(),
            output: Output::new(rate),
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
        ]
        .into_iter()
        .all(|value| (0.0..=1.0).contains(&value))
            || !(0.0..=15.0).contains(&settings.bass_gain_db)
            || !(60..=300).contains(&settings.compression_time_ms)
            || !(0.30..=0.75).contains(&settings.stereo_width)
        {
            return Err(Error::Settings);
        }
        let oversampling = settings.viper.oversampling().at_rate(self.rate);
        self.catalog.set_oversampling(self.rate, oversampling)?;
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
        self.spatial
            .configure(settings.stereo_width, settings.crossfeed);
        self.output.configure(
            self.rate as f32,
            settings.viper.get(ViperEffect::Limiter),
            settings.viper.get(ViperEffect::FineVolume),
            oversampling,
        );
        self.target = Gains::from(&settings);
        self.viper.configure(self.rate, settings.viper);
        Ok(())
    }

    pub fn configure_catalog(&mut self, settings: &str) -> Result<(), Error> {
        self.catalog.configure(settings, self.rate)
    }

    pub fn reset(&mut self) {
        if let Some(reverb) = &mut self.reverb {
            reverb.reset();
        }
        self.bass.reset();
        self.compander.reset();
        self.spatial.reset();
        self.viper.reset();
        self.catalog.reset(self.rate);
        self.output.reset();
        self.headphone_delay.iter_mut().for_each(Delay::reset);
        self.current = self.target;
    }

    pub fn process(&mut self, pcm: &mut [f32]) -> Result<(), Error> {
        if !pcm.chunks_exact(2).remainder().is_empty() {
            return Err(Error::IncompleteFrame);
        }

        let spatial = self.spatial.enabled();
        let viper = self.viper.enabled();
        let catalog = self.catalog.active();
        if !pcm.is_empty() {
            self.output.start_block();
        }
        for frame in pcm.chunks_exact_mut(2) {
            self.current.approach(self.target, self.slew);
            let gains = self.current;
            let mut signal = [frame[0], frame[1]].map(finite);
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
            if !catalog
                && !limit
                && !self.output.enabled()
                && gains.width == 0.0
                && gains.headphones == 0.0
            {
                continue; // Bit-exact bypass.
            }
            let side_boost = 0.5 * gains.width * (l - r);
            let mut output = [
                l + side_boost + gains.headphones * (0.15 * delayed_r - 0.08 * r),
                r - side_boost + gains.headphones * (0.15 * delayed_l - 0.08 * l),
            ];
            if viper {
                output = self.viper.process(output.map(finite));
            }
            let output = if catalog {
                output
            } else {
                self.output.process(output, limit)
            };
            frame.copy_from_slice(&output);
        }
        if catalog {
            self.catalog.process(pcm);
            for frame in pcm.chunks_exact_mut(2) {
                frame.copy_from_slice(&self.output.process([frame[0], frame[1]], true));
            }
        }
        Ok(())
    }
}

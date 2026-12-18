mod color;
mod correction;
mod dynamics;
mod filters;
mod graph;
mod room;
mod spatial;
mod spectral;
mod time_color;
mod tone;

use crate::{Error, Oversampling};
use correction::{DdcProfile, ParametricProfile};
use graph::Graph;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum ViperEffect {
    Reverb,
    Bass,
    Clarity,
    DynamicBass,
    Headphone,
    Cure,
    Field,
    Differential,
    Spectrum,
    Analog,
    Tube,
    Speaker,
    Limiter,
    FineVolume,
    Agc,
    Fet,
    Impact,
    Imaging,
    Balance,
    Maximizer,
    Lufs,
    Loudness,
    BassExciter,
    SubHarmonic,
    Exciter,
    DynamicEq,
    Echo,
    Tape,
    Vinyl,
    Multiband,
    LowEnd,
    SpectralShaper,
}

const MAX_PARAMETERS: usize = 26;

impl ViperEffect {
    const ALL: [Self; 32] = [
        Self::Reverb,
        Self::Bass,
        Self::Clarity,
        Self::DynamicBass,
        Self::Headphone,
        Self::Cure,
        Self::Field,
        Self::Differential,
        Self::Spectrum,
        Self::Analog,
        Self::Tube,
        Self::Speaker,
        Self::Limiter,
        Self::FineVolume,
        Self::Agc,
        Self::Fet,
        Self::Impact,
        Self::Imaging,
        Self::Balance,
        Self::Maximizer,
        Self::Lufs,
        Self::Loudness,
        Self::BassExciter,
        Self::SubHarmonic,
        Self::Exciter,
        Self::DynamicEq,
        Self::Echo,
        Self::Tape,
        Self::Vinyl,
        Self::Multiband,
        Self::LowEnd,
        Self::SpectralShaper,
    ];

    fn bounds(self) -> &'static [(i32, i32)] {
        const PCT: (i32, i32) = (0, 100);
        const MODE: (i32, i32) = (0, 2);
        const BAND: [(i32, i32); 8] = [
            (20, 20000),
            (1, 100),
            (-80, 0),
            (10, 200),
            (1, 1000),
            (10, 1000),
            (-24, 24),
            (0, 1),
        ];
        match self {
            Self::Reverb => &[
                (0, 5),
                PCT,
                PCT,
                PCT,
                (0, 200),
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
            ],
            Self::Bass => &[MODE, (20, 200), (0, 12)],
            Self::Clarity => &[MODE, (0, 140)],
            Self::DynamicBass => &[
                (0, 19),
                PCT,
                (50, 2000),
                (2000, 8000),
                (20, 200),
                (40, 400),
                PCT,
                PCT,
            ],
            Self::Headphone | Self::Field => &[PCT, PCT],
            Self::Cure | Self::Analog => &[MODE],
            Self::Differential => &[(0, 500), (0, 500)],
            Self::Spectrum => &[(3000, 12000), (0, 60)],
            Self::Tube => &[(-30, 240)],
            Self::Speaker => &[PCT],
            Self::Limiter => &[(0, 3), (-600, -1), (15, 5000), (-150, 150)],
            Self::FineVolume => &[(-1000, 0)],
            Self::Agc => &[(10, 80), (0, 20)],
            Self::Fet => &[(-600, 0), (10, 200), (1, 1000), (10, 1000), (0, 240)],
            Self::Impact => &[
                (60, 1000),
                (1000, 12000),
                (-100, 100),
                (-100, 100),
                (-100, 100),
                (-100, 100),
                (-100, 100),
                (-100, 100),
                (0, 24),
                PCT,
            ],
            Self::Imaging => &[
                (0, 500),
                (20, 2000),
                (200, 8000),
                (1000, 16000),
                (0, 400),
                (0, 400),
                (0, 400),
                PCT,
            ],
            Self::Balance => &[(-100, 100), PCT, (0, 1)],
            Self::Maximizer => &[
                (0, 3),
                (0, 240),
                (-120, 0),
                (1, 1000),
                PCT,
                PCT,
                PCT,
                (0, 1),
                MODE,
                MODE,
            ],
            Self::Lufs => &[(-30, -5), (0, 12), (0, 24), MODE, (0, 1)],
            Self::Loudness => &[
                (-80, 0),
                (-80, 0),
                (-20, 20),
                PCT,
                (30, 250),
                (10, 100),
                (0, 90),
                (1000, 16000),
                (10, 100),
                (0, 1000),
                (0, 100),
            ],
            Self::BassExciter => &[(40, 300), PCT, PCT, (0, 1), (40, 300), PCT, PCT],
            Self::SubHarmonic => &[
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                (40, 300),
                PCT,
                (-120, 60),
            ],
            Self::Exciter => &[
                (50, 1000),
                (200, 4000),
                (1500, 12000),
                PCT,
                PCT,
                PCT,
                PCT,
                (0, 4),
                (10, 120),
                PCT,
            ],
            Self::DynamicEq => &[
                PCT, MODE, BAND[0], BAND[1], BAND[2], BAND[3], BAND[4], BAND[5], BAND[6], BAND[7],
                BAND[0], BAND[1], BAND[2], BAND[3], BAND[4], BAND[5], BAND[6], BAND[7], BAND[0],
                BAND[1], BAND[2], BAND[3], BAND[4], BAND[5], BAND[6], BAND[7],
            ],
            Self::Echo => &[
                PCT,
                (1, 2000),
                (-500, 500),
                MODE,
                PCT,
                PCT,
                (20, 16000),
                PCT,
                (0, 3),
                (1, 100),
                (2, 24),
                (1, 100),
                PCT,
                PCT,
                PCT,
                PCT,
                (0, 3),
                PCT,
                (-100, 100),
                PCT,
                PCT,
            ],
            Self::Tape => &[PCT, PCT, PCT, (-100, 100), (-60, 120), PCT],
            Self::Vinyl => &[
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                PCT,
                (0, 240),
                PCT,
                PCT,
            ],
            Self::Multiband => &[
                (0, 7),
                (40, 1500),
                (1500, 12000),
                PCT,
                PCT,
                PCT,
                PCT,
                (-100, 100),
                (-100, 100),
                (1, 100),
                (2, 24),
                PCT,
            ],
            Self::LowEnd => &[
                (0, 100),
                (40, 200),
                (-120, 120),
                (150, 800),
                (-120, 120),
                PCT,
            ],
            Self::SpectralShaper => &[
                (0, 120),
                PCT,
                PCT,
                MODE,
                (500, 8000),
                (2000, 16000),
                MODE,
                (0, 1),
                (0, 1),
            ],
        }
    }
}

/// Independently enabled ViPER effects. Parameters are integer UI units;
/// clarity/drive use tenths of a dB and the channel delays tenths of a ms.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ViperSettings {
    enabled: u64,
    params: [[i32; MAX_PARAMETERS]; ViperEffect::ALL.len()],
    peq: Option<ParametricProfile>,
    ddc: Option<DdcProfile>,
    oversampling: Oversampling,
}

impl ViperSettings {
    pub fn set_oversampling(&mut self, mode: Oversampling) {
        self.oversampling = mode;
    }

    pub(super) fn oversampling(&self) -> Oversampling {
        self.oversampling
    }

    pub fn set_parametric_eq(&mut self, values: &[i32]) -> Result<(), Error> {
        self.peq = Some(ParametricProfile::parse(values)?);
        Ok(())
    }

    pub fn set_ddc(&mut self, values: &[i32]) -> Result<(), Error> {
        self.ddc = Some(DdcProfile::parse(values)?);
        Ok(())
    }

    pub fn set(&mut self, effect: ViperEffect, values: &[i32]) -> Result<(), Error> {
        let bounds = effect.bounds();
        if values.len() != bounds.len()
            || !values
                .iter()
                .zip(bounds)
                .all(|(v, (min, max))| (*min..=*max).contains(v))
        {
            return Err(Error::Settings);
        }
        let id = effect as usize;
        self.params[id][..values.len()].copy_from_slice(values);
        self.enabled |= 1 << id;
        Ok(())
    }

    pub(super) fn get(&self, effect: ViperEffect) -> Option<&[i32]> {
        let id = effect as usize;
        (self.enabled & (1 << id) != 0).then(|| &self.params[id][..effect.bounds().len()])
    }

    pub(crate) fn parse(wire: &str) -> Result<Self, Error> {
        let mut settings = Self::default();
        if wire.is_empty() {
            return Ok(settings);
        }
        if wire.len() > 8192 {
            return Err(Error::Settings);
        }
        for row in wire.split(';') {
            let mut tokens = row.split('/');
            let id: usize = tokens
                .next()
                .and_then(|s| s.parse().ok())
                .ok_or(Error::Settings)?;
            if id == 34 {
                if settings.oversampling != Oversampling::Off {
                    return Err(Error::Settings);
                }
                let mode = match tokens.next() {
                    Some("2") => Oversampling::X2,
                    Some("4") => Oversampling::X4,
                    _ => return Err(Error::Settings),
                };
                if tokens.next().is_some() {
                    return Err(Error::Settings);
                }
                settings.set_oversampling(mode);
                continue;
            }
            if id == 32 || id == 33 {
                let maximum = if id == 32 { 161 } else { 320 };
                let values = tokens
                    .take(maximum + 1)
                    .map(|s| s.parse().map_err(|_| Error::Settings))
                    .collect::<Result<Vec<i32>, _>>()?;
                match id {
                    32 if settings.peq.is_none() => settings.set_parametric_eq(&values)?,
                    33 if settings.ddc.is_none() => settings.set_ddc(&values)?,
                    _ => return Err(Error::Settings),
                }
                continue;
            }
            let effect = *ViperEffect::ALL.get(id).ok_or(Error::Settings)?;
            if settings.get(effect).is_some() {
                return Err(Error::Settings);
            }
            let mut values = [0; MAX_PARAMETERS];
            let count = effect.bounds().len();
            for value in &mut values[..count] {
                *value = tokens
                    .next()
                    .and_then(|s| s.parse().ok())
                    .ok_or(Error::Settings)?;
            }
            if tokens.next().is_some() {
                return Err(Error::Settings);
            }
            settings.set(effect, &values[..count])?;
        }
        Ok(settings)
    }
}

#[derive(Default)]
pub(super) struct ViperDsp {
    settings: ViperSettings,
    graph: Option<Box<Graph>>,
}

impl ViperDsp {
    pub(super) fn configure(&mut self, rate: u32, next: ViperSettings) {
        if self.settings != next {
            let graph = Graph::new(rate, &next);
            self.graph = graph.enabled().then(|| Box::new(graph));
            self.settings = next;
        }
    }

    pub(super) fn enabled(&self) -> bool {
        self.graph.is_some()
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        self.graph
            .as_mut()
            .map_or(input, |graph| graph.process(input))
    }

    pub(super) fn reset(&mut self) {
        if let Some(graph) = &mut self.graph {
            graph.reset();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{ViperEffect, ViperSettings};
    use crate::{Oversampling, Settings, StereoDsp};

    #[test]
    fn accepts_app_default_rows_and_validates_profile_rows() {
        let defaults = include_str!("../../../../test/fixtures/viper_default.wire").trim();
        let base = ViperSettings::parse(defaults).unwrap();
        assert!(ViperEffect::ALL
            .iter()
            .all(|effect| base.get(*effect).is_some()));
        assert!(ViperSettings::parse(&format!(
            "{defaults};32/-10/0/2000/-40/90/1;33/25000000/0/0/50000000/0/30000000/0/0/60000000/0"
        ))
        .is_ok());
        for invalid in [
            "32/0;32/0",
            "32/0/0",
            "33/0/0/0",
            "33/0/0/0/100000000/0/0/0/0/0/0",
            "12/0/-1/5001/0",
            "34/0",
            "34/1",
            "34/3",
            "34/8",
            "34/2/4",
            "34/2;34/4",
        ] {
            assert!(ViperSettings::parse(invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn the_full_chain_survives_all_oversampling_modes_and_chunk_sizes() {
        let defaults = include_str!("../../../../test/fixtures/viper_default.wire").trim();
        for rate in [8_000, 44_100, 48_000, 96_000, 192_000] {
            for (row, mode) in [("34/2", Oversampling::X2), ("34/4", Oversampling::X4)] {
                let mut viper = ViperSettings::parse(&format!("{defaults};{row}")).unwrap();
                assert_eq!(viper.oversampling(), mode);
                viper.set_parametric_eq(&[0, 0, 1000, -10, 100, 0]).unwrap();
                viper
                    .set_ddc(&[100_000_000, 0, 0, 0, 0, 100_000_000, 0, 0, 0, 0])
                    .unwrap();
                let settings = Settings {
                    reverb_mix: 0.4,
                    bass_gain_db: 5.0,
                    compression: 0.45,
                    stereo_width: 0.65,
                    differential_strength: 0.4,
                    viper,
                    ..Settings::default()
                };
                let mut native_settings = settings.clone();
                native_settings.viper.set_oversampling(Oversampling::Off);
                let mut dsp = StereoDsp::new(rate).unwrap();
                dsp.configure(settings).unwrap();
                dsp.reset();
                let mut input: Vec<f32> = (0..10800)
                    .map(|i| {
                        let x = (i / 2) as f32 * 0.054;
                        0.3 * (x + (i % 2) as f32 * 0.3).sin() + 0.35 * (x * 13.0).cos()
                    })
                    .collect();
                input[17] = f32::NAN;
                let mut all = input.clone();
                dsp.process(&mut all).unwrap();
                assert!(all.iter().all(|s| s.is_finite() && s.abs() <= 0.989));
                let mut native = StereoDsp::new(rate).unwrap();
                native.configure(native_settings).unwrap();
                native.reset();
                let mut dry_rate = input.clone();
                native.process(&mut dry_rate).unwrap();
                let peak = |pcm: &[f32]| pcm.iter().map(|s| s.abs()).fold(0.0, f32::max);
                assert!(peak(&dry_rate) > 1e-4);
                assert!(peak(&all) > 0.1 * peak(&dry_rate), "{rate} Hz, {mode:?}");
                dsp.reset();
                for block in input.chunks_mut(382) {
                    dsp.process(block).unwrap();
                }
                assert_eq!(all, input, "{rate} Hz, {mode:?}");
            }
        }
    }

    #[test]
    fn parses_multirow_options_and_rejects_ambiguous_rows() {
        let settings = ViperSettings::parse("7/0/100;10/-30").unwrap();
        assert_eq!(
            settings.get(ViperEffect::Differential),
            Some([0, 100].as_slice())
        );
        assert_eq!(settings.get(ViperEffect::Tube), Some([-30].as_slice()));
        assert_eq!(settings.get(ViperEffect::Cure), None);
        for invalid in [
            "7/0/100;7/1/2",
            "7/0",
            "7/0/1/2",
            "99/0",
            "7/0/no",
            "7/0/501",
            "7/0/100;",
        ] {
            assert!(ViperSettings::parse(invalid).is_err(), "{invalid}");
        }
    }
}

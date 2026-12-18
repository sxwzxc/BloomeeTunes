mod color;
mod correction;
mod dynamics;
mod filters;
mod room;
mod spatial;
mod spectral;
mod time_color;
mod tone;

use crate::Error;
use color::{Analog, Bass, Clarity, DynamicBass, Speaker, Spectrum, Tube};
use correction::{Ddc, DdcProfile, ParametricEq, ParametricProfile};
use dynamics::{Agc, Balance, Fet, Imaging, Impact, Lufs, Maximizer};
use room::Reverb;
use spatial::{Cure, Differential, Field, Headphone};
use spectral::SpectralShaper;
use time_color::{Echo, Multiband, Tape, Vinyl};
use tone::{BassExciter, DynamicEq, Exciter, SubHarmonic, Tone};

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
}

impl ViperSettings {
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

struct Graph {
    headphone: Option<Headphone>,
    spectrum: Option<Spectrum>,
    field: Option<Field>,
    differential: Option<Differential>,
    reverb: Option<Reverb>,
    speaker: Option<Speaker>,
    dynamic_bass: Option<DynamicBass>,
    bass: Option<Bass>,
    clarity: Option<Clarity>,
    cure: Option<Cure>,
    tube: Option<Tube>,
    analog: Option<Analog>,
    agc: Option<Agc>,
    fet: Option<Fet>,
    impact: Option<Impact>,
    imaging: Option<Imaging>,
    balance: Option<Balance>,
    maximizer: Option<Maximizer>,
    lufs: Option<Lufs>,
    loudness: Option<Tone>,
    bass_exciter: Option<BassExciter>,
    sub_harmonic: Option<SubHarmonic>,
    exciter: Option<Exciter>,
    dynamic_eq: Option<DynamicEq>,
    echo: Option<Echo>,
    tape: Option<Tape>,
    vinyl: Option<Vinyl>,
    multiband: Option<Multiband>,
    low_end: Option<Tone>,
    peq: Option<ParametricEq>,
    ddc: Option<Ddc>,
    shaper: Option<SpectralShaper>,
}

#[cfg(test)]
mod tests {
    use super::{ViperEffect, ViperSettings};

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
        ] {
            assert!(ViperSettings::parse(invalid).is_err(), "{invalid}");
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

impl Graph {
    fn new(sample_rate: u32, settings: &ViperSettings) -> Self {
        use ViperEffect::*;
        let rate = sample_rate as f32;
        let get = |effect| settings.get(effect);
        Self {
            headphone: get(Headphone)
                .filter(|v| v[0] != 0 || v[1] != 0)
                .map(|v| spatial::Headphone::new(rate, v)),
            spectrum: get(Spectrum)
                .filter(|v| v[1] > 0)
                .map(|v| color::Spectrum::new(rate, v)),
            field: get(Field)
                .filter(|v| v[0] != 0 || v[1] != 50)
                .map(spatial::Field::new),
            differential: get(Differential)
                .filter(|v| v[0] != 0 || v[1] != 0)
                .map(|v| spatial::Differential::new(rate, v)),
            reverb: get(Reverb)
                .filter(|v| v[10] != 0 || v[11] != 100)
                .map(|v| room::Reverb::new(rate, v)),
            speaker: get(Speaker)
                .filter(|v| v[0] != 0)
                .map(|v| color::Speaker::new(rate, v[0])),
            dynamic_bass: get(DynamicBass).map(|v| color::DynamicBass::new(rate, v)),
            bass: get(Bass)
                .filter(|v| v[2] != 0)
                .map(|v| color::Bass::new(rate, v)),
            clarity: get(Clarity)
                .filter(|v| v[1] != 0)
                .map(|v| color::Clarity::new(rate, v)),
            cure: get(Cure).map(|v| spatial::Cure::new(rate, v[0])),
            tube: get(Tube).map(|v| color::Tube::new(rate, v[0] as f32 * 0.1)),
            analog: get(Analog).map(|v| color::Analog::new(rate, v[0] as usize)),
            agc: get(Agc).map(|v| dynamics::Agc::new(rate, v)),
            fet: get(Fet)
                .filter(|v| v[1] != 10 || v[4] != 0)
                .map(|v| dynamics::Fet::new(rate, v)),
            impact: get(Impact)
                .filter(|v| v[9] != 0 && v[8] != 0 && v[2..8].iter().any(|x| *x != 0))
                .map(|v| dynamics::Impact::new(rate, v)),
            imaging: get(Imaging)
                .filter(|v| v[7] != 0 && (v[0] >= 20 || v[4..7] != [100; 3]))
                .map(|v| dynamics::Imaging::new(rate, v)),
            balance: get(Balance)
                .filter(|v| v.iter().any(|x| *x != 0))
                .map(dynamics::Balance::new),
            maximizer: get(Maximizer).map(|v| dynamics::Maximizer::new(rate, v)),
            lufs: get(Lufs)
                .filter(|v| v[1] != 0 || v[2] != 0)
                .map(|v| dynamics::Lufs::new(rate, v)),
            loudness: get(Loudness)
                .filter(|v| {
                    v[10] != 0 || (v[1] - v[2] != v[0] && v[3] != 0 && (v[6] != 0 || v[9] != 0))
                })
                .map(|v| Tone::loudness(rate, v)),
            bass_exciter: get(BassExciter)
                .filter(|v| v[2] != 0 || (v[3] != 0 && v[6] != 0))
                .map(|v| tone::BassExciter::new(rate, v)),
            sub_harmonic: get(SubHarmonic)
                .filter(|v| v[11] != 0 || (v[10] != 0 && v[..9].iter().any(|x| *x != 0)))
                .map(|v| tone::SubHarmonic::new(rate, v)),
            exciter: get(Exciter)
                .filter(|v| v[9] != 0 && v[3..7].iter().any(|x| *x != 0))
                .map(|v| tone::Exciter::new(rate, v)),
            dynamic_eq: get(DynamicEq)
                .filter(|v| v[0] != 0 && v[2..].chunks_exact(8).any(|b| b[6] != 0 && b[3] != 10))
                .map(|v| tone::DynamicEq::new(rate, v)),
            echo: get(Echo)
                .filter(|v| v[20] != 100 || (v[19] != 0 && v[0] != 0))
                .map(|v| time_color::Echo::new(rate, v)),
            tape: get(Tape)
                .filter(|v| v[5] != 0 && v[..5].iter().any(|x| *x != 0))
                .map(|v| time_color::Tape::new(rate, v)),
            vinyl: get(Vinyl)
                .filter(|v| {
                    v[11] != 0 && [0, 1, 3, 4, 5, 6, 7, 8, 9].into_iter().any(|i| v[i] != 0)
                })
                .map(|v| time_color::Vinyl::new(rate, v)),
            multiband: get(Multiband)
                .filter(|v| v[11] != 0 && v[3..6].iter().any(|x| *x != 0))
                .map(|v| time_color::Multiband::new(rate, v)),
            low_end: get(LowEnd)
                .filter(|v| v[5] != 0 && (v[0] >= 10 || v[2] != 0 || v[4] != 0))
                .map(|v| Tone::low_end(rate, v)),
            peq: settings
                .peq
                .as_ref()
                .and_then(|v| ParametricEq::new(rate, v)),
            ddc: settings.ddc.as_ref().map(|v| Ddc::new(sample_rate, v)),
            shaper: get(SpectralShaper)
                .filter(|v| v[0] != 0 || v[8] != 0)
                .map(|v| spectral::SpectralShaper::new(rate, v)),
        }
    }

    fn enabled(&self) -> bool {
        self.headphone.is_some()
            || self.spectrum.is_some()
            || self.field.is_some()
            || self.differential.is_some()
            || self.reverb.is_some()
            || self.speaker.is_some()
            || self.dynamic_bass.is_some()
            || self.bass.is_some()
            || self.clarity.is_some()
            || self.cure.is_some()
            || self.tube.is_some()
            || self.analog.is_some()
            || self.agc.is_some()
            || self.fet.is_some()
            || self.impact.is_some()
            || self.imaging.is_some()
            || self.balance.is_some()
            || self.maximizer.is_some()
            || self.lufs.is_some()
            || self.loudness.is_some()
            || self.bass_exciter.is_some()
            || self.sub_harmonic.is_some()
            || self.exciter.is_some()
            || self.dynamic_eq.is_some()
            || self.echo.is_some()
            || self.tape.is_some()
            || self.vinyl.is_some()
            || self.multiband.is_some()
            || self.low_end.is_some()
            || self.peq.is_some()
            || self.ddc.is_some()
            || self.shaper.is_some()
    }

    fn process(&mut self, mut signal: [f32; 2]) -> [f32; 2] {
        macro_rules! run {
            ($($stage:ident),+) => {$(if let Some(stage) = &mut self.$stage { signal = stage.process(signal); })+};
        }
        // Preserve the order of the original stages. New synthesis precedes
        // channel delays; LUFS measures before listening trims and limiting.
        run!(
            fet,
            impact,
            sub_harmonic,
            headphone,
            spectrum,
            imaging,
            field,
            differential,
            reverb,
            echo,
            speaker,
            agc,
            dynamic_bass,
            bass,
            bass_exciter,
            low_end,
            exciter,
            peq,
            ddc,
            dynamic_eq,
            shaper,
            clarity,
            cure,
            tube,
            analog,
            multiband,
            tape,
            vinyl,
            lufs,
            loudness,
            balance,
            maximizer
        );
        signal
    }

    fn reset(&mut self) {
        macro_rules! clear {
            ($($stage:ident),+) => {$(if let Some(stage) = &mut self.$stage { stage.reset(); })+};
        }
        clear!(
            headphone,
            spectrum,
            differential,
            reverb,
            speaker,
            dynamic_bass,
            bass,
            clarity,
            cure,
            tube,
            analog,
            agc,
            fet,
            impact,
            imaging,
            maximizer,
            lufs,
            loudness,
            bass_exciter,
            sub_harmonic,
            exciter,
            dynamic_eq,
            echo,
            tape,
            vinyl,
            multiband,
            low_end,
            peq,
            ddc,
            shaper
        );
    }
}

mod color;
mod filters;
mod room;
mod spatial;

use crate::Error;
use color::{Analog, Bass, Clarity, DynamicBass, Speaker, Spectrum, Tube};
use room::Reverb;
use spatial::{Cure, Differential, Field, Headphone};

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
}

impl ViperEffect {
    const ALL: [Self; 12] = [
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
    ];

    fn bounds(self) -> &'static [(i32, i32)] {
        const PCT: (i32, i32) = (0, 100);
        const MODE: (i32, i32) = (0, 2);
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
        }
    }
}

/// Independently enabled ViPER effects. Parameters are integer UI units;
/// clarity/drive use tenths of a dB and the channel delays tenths of a ms.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ViperSettings {
    enabled: u16,
    params: [[i32; 12]; 12],
}

impl ViperSettings {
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

    fn get(&self, effect: ViperEffect) -> Option<&[i32]> {
        let id = effect as usize;
        (self.enabled & (1 << id) != 0).then(|| &self.params[id][..effect.bounds().len()])
    }

    pub(crate) fn parse(wire: &str) -> Result<Self, Error> {
        let mut settings = Self::default();
        if wire.is_empty() {
            return Ok(settings);
        }
        if wire.len() > 512 {
            return Err(Error::Settings);
        }
        for row in wire.split(';') {
            let mut tokens = row.split('/');
            let id: usize = tokens
                .next()
                .and_then(|s| s.parse().ok())
                .ok_or(Error::Settings)?;
            let effect = *ViperEffect::ALL.get(id).ok_or(Error::Settings)?;
            if settings.get(effect).is_some() {
                return Err(Error::Settings);
            }
            let mut values = [0; 12];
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
            let graph = Graph::new(rate as f32, next);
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
}

#[cfg(test)]
mod tests {
    use super::{ViperEffect, ViperSettings};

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
            "12/0",
            "7/0/no",
            "7/0/501",
            "7/0/100;",
        ] {
            assert!(ViperSettings::parse(invalid).is_err(), "{invalid}");
        }
    }
}

impl Graph {
    fn new(rate: f32, settings: ViperSettings) -> Self {
        use ViperEffect::*;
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
    }

    fn process(&mut self, mut signal: [f32; 2]) -> [f32; 2] {
        macro_rules! run {
            ($($stage:ident),+) => {$(if let Some(stage) = &mut self.$stage { signal = stage.process(signal); })+};
        }
        // ViPER's ordering for this subset. Bloomee's stereo limiter follows it.
        run!(
            headphone,
            spectrum,
            field,
            differential,
            reverb,
            speaker,
            dynamic_bass,
            bass,
            clarity,
            cure,
            tube,
            analog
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
            analog
        );
    }
}

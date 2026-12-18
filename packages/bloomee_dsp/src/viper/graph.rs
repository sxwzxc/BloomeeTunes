use super::{
    color::{Analog, Bass, Clarity, DynamicBass, Speaker, Spectrum, Tube},
    correction::{Ddc, ParametricEq},
    dynamics::{Agc, Balance, Fet, Imaging, Impact, Lufs, Maximizer},
    room::Reverb,
    spatial::{Cure, Differential, Field, Headphone},
    spectral::SpectralShaper,
    time_color::{Echo, Multiband, Tape, Vinyl},
    tone::{BassExciter, DynamicEq, Exciter, SubHarmonic, Tone},
    ViperEffect, ViperSettings,
};
use crate::{oversampling::Oversampler, Oversampling};

type Frame = [f32; 2];

trait Processor: Send {
    fn apply(&mut self, signal: Frame) -> Frame;
    fn clear(&mut self) {}
}

macro_rules! processors {
    ($($fx:ty),+ $(,)?) => {$(
        impl Processor for $fx {
            fn apply(&mut self, signal: Frame) -> Frame { self.process(signal) }
            fn clear(&mut self) { self.reset(); }
        }
    )+};
}

processors!(
    Fet,
    Impact,
    SubHarmonic,
    Headphone,
    Spectrum,
    Imaging,
    Differential,
    Reverb,
    Echo,
    Speaker,
    Agc,
    DynamicBass,
    Bass,
    BassExciter,
    Tone,
    Exciter,
    ParametricEq,
    Ddc,
    DynamicEq,
    SpectralShaper,
    Clarity,
    Cure,
    Tube,
    Analog,
    Multiband,
    Tape,
    Vinyl,
    Lufs,
    Maximizer,
);

impl Processor for Field {
    fn apply(&mut self, signal: Frame) -> Frame {
        self.process(signal)
    }
}

impl Processor for Balance {
    fn apply(&mut self, signal: Frame) -> Frame {
        self.process(signal)
    }
}

struct Run {
    mode: Oversampling,
    converter: Option<Box<Oversampler>>,
    stages: Vec<Box<dyn Processor>>,
}

#[derive(Default)]
pub(super) struct Graph(Vec<Run>);

impl Graph {
    pub(super) fn new(sample_rate: u32, settings: &ViperSettings) -> Self {
        use ViperEffect as Fx;
        let rate = sample_rate as f32;
        let mode = settings.oversampling().at_rate(sample_rate);
        let high_rate = rate * mode.factor() as f32;
        let base = Oversampling::Off;
        let get = |effect| settings.get(effect);
        let mut graph = Self::default();

        // Keep the effect order fixed. A real base-rate effect separates two
        // high-rate runs; disabled/bypassed effects do not add conversions.
        graph.add(
            base,
            get(Fx::Fet)
                .filter(|v| v[1] != 10 || v[4] != 0)
                .map(|v| Fet::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Impact)
                .filter(|v| v[9] != 0 && v[8] != 0 && v[2..8].iter().any(|x| *x != 0))
                .map(|v| Impact::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::SubHarmonic)
                .filter(|v| v[11] != 0 || (v[10] != 0 && v[..9].iter().any(|x| *x != 0)))
                .map(|v| SubHarmonic::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Headphone)
                .filter(|v| v[0] != 0 || v[1] != 0)
                .map(|v| Headphone::new(rate, v)),
        );
        graph.add(
            mode,
            get(Fx::Spectrum)
                .filter(|v| v[1] > 0)
                .map(|v| Spectrum::new(rate, high_rate, v)),
        );
        graph.add(
            base,
            get(Fx::Imaging)
                .filter(|v| v[7] != 0 && (v[0] >= 20 || v[4..7] != [100; 3]))
                .map(|v| Imaging::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Field)
                .filter(|v| v[0] != 0 || v[1] != 50)
                .map(Field::new),
        );
        graph.add(
            base,
            get(Fx::Differential)
                .filter(|v| v[0] != 0 || v[1] != 0)
                .map(|v| Differential::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Reverb)
                .filter(|v| v[10] != 0 || v[11] != 100)
                .map(|v| Reverb::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Echo)
                .filter(|v| v[20] != 100 || (v[19] != 0 && v[0] != 0))
                .map(|v| Echo::new(rate, mode, v)),
        );
        graph.add(
            base,
            get(Fx::Speaker)
                .filter(|v| v[0] != 0)
                .map(|v| Speaker::new(rate, v[0])),
        );
        graph.add(base, get(Fx::Agc).map(|v| Agc::new(rate, v)));
        graph.add(
            base,
            get(Fx::DynamicBass).map(|v| DynamicBass::new(rate, v)),
        );
        if let Some(v) = get(Fx::Bass).filter(|v| v[2] != 0) {
            let (chosen, processing_rate) = if v[0] == 1 {
                (mode, high_rate)
            } else {
                (base, rate)
            };
            graph.add(chosen, Some(Bass::new(rate, processing_rate, v)));
        }
        graph.add(
            mode,
            get(Fx::BassExciter)
                .filter(|v| v[2] != 0 || (v[3] != 0 && v[6] != 0))
                .map(|v| BassExciter::new(rate, high_rate, v)),
        );
        graph.add(
            base,
            get(Fx::LowEnd)
                .filter(|v| v[5] != 0 && (v[0] >= 10 || v[2] != 0 || v[4] != 0))
                .map(|v| Tone::low_end(rate, v)),
        );
        graph.add(
            mode,
            get(Fx::Exciter)
                .filter(|v| v[9] != 0 && v[3..7].iter().any(|x| *x != 0))
                .map(|v| Exciter::new(rate, high_rate, v)),
        );
        graph.add(
            base,
            settings
                .peq
                .as_ref()
                .and_then(|v| ParametricEq::new(rate, v)),
        );
        graph.add(
            base,
            settings.ddc.as_ref().map(|v| Ddc::new(sample_rate, v)),
        );
        graph.add(
            base,
            get(Fx::DynamicEq)
                .filter(|v| v[0] != 0 && v[2..].chunks_exact(8).any(|b| b[6] != 0 && b[3] != 10))
                .map(|v| DynamicEq::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::SpectralShaper)
                .filter(|v| v[0] != 0 || v[8] != 0)
                .map(|v| SpectralShaper::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Clarity)
                .filter(|v| v[1] != 0)
                .map(|v| Clarity::new(rate, v)),
        );
        graph.add(base, get(Fx::Cure).map(|v| Cure::new(rate, v[0])));
        graph.add(
            mode,
            get(Fx::Tube).map(|v| Tube::new(rate, high_rate, v[0] as f32 * 0.1)),
        );
        graph.add(
            mode,
            get(Fx::Analog).map(|v| Analog::new(rate, high_rate, v[0] as usize)),
        );
        if let Some(v) =
            get(Fx::Multiband).filter(|v| v[11] != 0 && v[3..6].iter().any(|x| *x != 0))
        {
            // A Bitcrusher intentionally introduces aliasing at the playback rate.
            let (chosen, processing_rate) = if v[0] == 7 {
                (base, rate)
            } else {
                (mode, high_rate)
            };
            graph.add(chosen, Some(Multiband::new(rate, processing_rate, v)));
        }
        if let Some(v) = get(Fx::Tape).filter(|v| v[5] != 0 && v[..5].iter().any(|x| *x != 0)) {
            let (chosen, processing_rate) = if v[2] != 0 {
                (mode, high_rate)
            } else {
                (base, rate)
            };
            graph.add(chosen, Some(Tape::new(processing_rate, v)));
        }
        graph.add(
            base,
            get(Fx::Vinyl)
                .filter(|v| {
                    v[11] != 0 && [0, 1, 3, 4, 5, 6, 7, 8, 9].into_iter().any(|i| v[i] != 0)
                })
                .map(|v| Vinyl::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Lufs)
                .filter(|v| v[1] != 0 || v[2] != 0)
                .map(|v| Lufs::new(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Loudness)
                .filter(|v| {
                    v[10] != 0 || (v[1] - v[2] != v[0] && v[3] != 0 && (v[6] != 0 || v[9] != 0))
                })
                .map(|v| Tone::loudness(rate, v)),
        );
        graph.add(
            base,
            get(Fx::Balance)
                .filter(|v| v.iter().any(|x| *x != 0))
                .map(Balance::new),
        );
        graph.add(
            base,
            get(Fx::Maximizer).map(|v| Maximizer::new(rate, mode, v)),
        );
        graph
    }

    fn add(&mut self, mode: Oversampling, processor: Option<impl Processor + 'static>) {
        let Some(processor) = processor else {
            return;
        };
        if self.0.last().is_none_or(|run| run.mode != mode) {
            self.0.push(Run {
                mode,
                converter: Oversampler::for_mode(mode),
                stages: Vec::new(),
            });
        }
        self.0.last_mut().unwrap().stages.push(Box::new(processor));
    }

    pub(super) fn enabled(&self) -> bool {
        !self.0.is_empty()
    }

    pub(super) fn process(&mut self, mut signal: Frame) -> Frame {
        for run in &mut self.0 {
            let stages = &mut run.stages;
            let mut apply = |mut signal: Frame| {
                for stage in &mut *stages {
                    signal = stage.apply(signal);
                }
                signal
            };
            signal = if let Some(converter) = &mut run.converter {
                converter.process(signal, apply)
            } else {
                apply(signal)
            };
        }
        signal
    }

    pub(super) fn reset(&mut self) {
        for run in &mut self.0 {
            if let Some(converter) = &mut run.converter {
                converter.reset();
            }
            for stage in &mut run.stages {
                stage.clear();
            }
        }
    }
}

//! Streaming, stereo half-band conversion for the waveshapers. Each stage
//! returns one frame per input frame and owns all its history.

use crate::output::finite;

type Frame = [f32; 2];
const MAX_INTERNAL_RATE: u32 = 192_000;
const DELAY: usize = 32;
const HISTORY: usize = DELAY * 2;

// Odd taps h[1..32] of a symmetric half-band sinc (Kaiser beta 6.5).
// The even phase contains only h[32] = 0.5. The odd taps sum to 0.25
// on each side, giving unity gain on both interpolation phases.
const TAPS: [f32; DELAY / 2] = [
    -0.000_170_371_06,
    0.000_411_992_75,
    -0.000_810_792_6,
    0.001_422_952_9,
    -0.002_315_372_7,
    0.003_567_874_7,
    -0.005_277_782_3,
    0.007_569_201,
    -0.010_611_678,
    0.014_658_434,
    -0.020_128_91,
    0.027_803_954,
    -0.039_357_86,
    0.059_168_316,
    -0.103_364_415,
    0.317_434_46,
];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(u8)]
pub enum Oversampling {
    #[default]
    Off = 1,
    X2 = 2,
    X4 = 4,
}

impl Oversampling {
    pub(crate) fn factor(self) -> u32 {
        self as u32
    }

    pub(crate) fn at_rate(self, rate: u32) -> Self {
        self.fit(|mode| rate <= MAX_INTERNAL_RATE / mode.factor())
    }

    pub(crate) fn within_delay(self, frames: usize) -> Self {
        self.fit(|mode| mode.delay() <= frames)
    }

    fn fit(self, fits: impl Fn(Self) -> bool) -> Self {
        if self == Self::X4 && fits(Self::X4) {
            Self::X4
        } else if self != Self::Off && fits(Self::X2) {
            Self::X2
        } else {
            Self::Off
        }
    }

    pub(crate) fn delay(self) -> usize {
        match self {
            Self::Off => 0,
            Self::X2 => DELAY,
            Self::X4 => DELAY + DELAY / 2,
        }
    }
}

struct History {
    frames: [Frame; HISTORY],
    head: usize,
}

impl History {
    fn new() -> Self {
        Self {
            frames: [[0.0; 2]; HISTORY],
            head: 0,
        }
    }

    #[inline]
    fn push(&mut self, value: Frame) {
        self.head = (self.head + 1) & (HISTORY - 1);
        self.frames[self.head] = value.map(finite);
    }

    #[inline]
    fn at(&self, lag: usize) -> Frame {
        self.frames[self.head.wrapping_sub(lag) & (HISTORY - 1)]
    }

    #[inline]
    fn odd_phase(&self, offset: usize) -> Frame {
        let mut sum = [0.0; 2];
        for (i, k) in TAPS.into_iter().enumerate() {
            let a = self.at(offset + i);
            let b = self.at(offset + DELAY - 1 - i);
            sum[0] += k * (a[0] + b[0]);
            sum[1] += k * (a[1] + b[1]);
        }
        sum
    }
}

struct HalfBand {
    input: History,
    even: History,
    odd: History,
}

impl HalfBand {
    fn new() -> Self {
        Self {
            input: History::new(),
            even: History::new(),
            odd: History::new(),
        }
    }

    #[inline]
    fn interpolate(&mut self, sample: Frame) -> [Frame; 2] {
        self.input.push(sample);
        [
            self.input.at(DELAY / 2),
            self.input.odd_phase(0).map(|s| 2.0 * s),
        ]
    }

    #[inline]
    fn decimate(&mut self, [even, odd]: [Frame; 2]) -> Frame {
        self.even.push(even);
        self.odd.push(odd);
        let [l, r] = self.even.at(DELAY / 2);
        // Keep the even output phase. Its odd-tap inputs precede this pair.
        let [ll, rr] = self.odd.odd_phase(1);
        [0.5 * l + ll, 0.5 * r + rr]
    }
}

pub(crate) struct Oversampler {
    outer: HalfBand,
    inner: Option<Box<HalfBand>>,
}

impl Oversampler {
    pub(crate) fn for_mode(mode: Oversampling) -> Option<Box<Self>> {
        (mode != Oversampling::Off).then(|| {
            Box::new(Self {
                outer: HalfBand::new(),
                inner: (mode == Oversampling::X4).then(|| Box::new(HalfBand::new())),
            })
        })
    }

    pub(crate) fn mode(&self) -> Oversampling {
        if self.inner.is_some() {
            Oversampling::X4
        } else {
            Oversampling::X2
        }
    }

    pub(crate) fn process(&mut self, input: Frame, mut shape: impl FnMut(Frame) -> Frame) -> Frame {
        let pair = self.outer.interpolate(input);
        let pair = if let Some(inner) = &mut self.inner {
            pair.map(|point| {
                let points = inner.interpolate(point);
                inner.decimate(points.map(&mut shape))
            })
        } else {
            pair.map(shape)
        };
        self.outer.decimate(pair)
    }

    pub(crate) fn process_block(
        &mut self,
        pcm: &mut [f32],
        scratch: &mut [Frame],
        shape: impl FnOnce(&mut [f32]),
    ) {
        let factor = self.mode().factor() as usize;
        let expanded = &mut scratch[..pcm.len() / 2 * factor];
        // Interpolation and decimation have independent histories. Separate
        // the phases to give the block-based effects contiguous PCM.
        for (input, points) in pcm.chunks_exact(2).zip(expanded.chunks_exact_mut(factor)) {
            let [a, b] = self.outer.interpolate([input[0], input[1]]);
            if let Some(inner) = &mut self.inner {
                points[..2].copy_from_slice(&inner.interpolate(a));
                points[2..].copy_from_slice(&inner.interpolate(b));
            } else {
                points.copy_from_slice(&[a, b]);
            }
        }
        shape(expanded.as_flattened_mut());
        for (points, output) in expanded.chunks_exact(factor).zip(pcm.chunks_exact_mut(2)) {
            let pair = if let Some(inner) = &mut self.inner {
                [
                    inner.decimate([points[0], points[1]]),
                    inner.decimate([points[2], points[3]]),
                ]
            } else {
                [points[0], points[1]]
            };
            output.copy_from_slice(&self.outer.decimate(pair));
        }
    }

    pub(crate) fn reset(&mut self) {
        self.outer = HalfBand::new();
        if let Some(inner) = &mut self.inner {
            **inner = HalfBand::new();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trip_has_unity_gain_and_an_integer_frame_delay() {
        for mode in [Oversampling::X2, Oversampling::X4] {
            let mut sampler = Oversampler::for_mode(mode).unwrap();
            let mut peak = 0.0;
            let mut index = 0;
            let mut sum = 0.0;
            for n in 0..256 {
                let out = sampler.process(if n == 0 { [1.0, 0.0] } else { [0.0; 2] }, |x| x);
                assert_eq!(out[1], 0.0);
                sum += out[0];
                if out[0].abs() > peak {
                    peak = out[0].abs();
                    index = n;
                }
            }
            assert!((sum - 1.0).abs() < 1e-6, "{mode:?}: {sum}");
            assert_eq!(index, mode.delay(), "{mode:?}");
        }
    }
}

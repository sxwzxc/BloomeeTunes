use std::{f32::consts::TAU, sync::Arc};

use anyhow::{ensure, Result};
use realfft::{num_complex::Complex32, ComplexToReal, RealFftPlanner, RealToComplex};

use super::{Cancel, Stereo};

pub(super) const FFT: usize = 5120;
pub(super) const HOP: usize = 1024;
pub(super) const BINS: usize = 2560;
pub(super) const TIMES: usize = 256;
pub(super) const TRIM: usize = FFT / 2;
pub(super) const SEGMENT: usize = HOP * (TIMES - 1);
pub(super) const STEP: usize = SEGMENT * 3 / 4;
pub(super) const SHAPE: [usize; 4] = [1, 4, BINS, TIMES];
const VALUES: usize = 4 * BINS * TIMES;

pub(super) struct Stft {
    forward: Arc<dyn RealToComplex<f32>>,
    inverse: Arc<dyn ComplexToReal<f32>>,
    window: Vec<f32>,
    inv_weight: Vec<f32>,
    real: Vec<f32>,
    complex: Vec<Complex32>,
    scratch: Vec<Complex32>,
}

#[inline]
fn tensor_index(part: usize, freq: usize, time: usize) -> usize {
    (part * BINS + freq) * TIMES + time
}

impl Stft {
    pub(super) fn new() -> Self {
        let mut planner = RealFftPlanner::<f32>::new();
        let forward = planner.plan_fft_forward(FFT);
        let inverse = planner.plan_fft_inverse(FFT);
        let window: Vec<_> = (0..FFT)
            .map(|i| 0.5 - 0.5 * (TAU * i as f32 / FFT as f32).cos())
            .collect();
        let mut inv_weight = vec![0.0; SEGMENT];
        for t in 0..TIMES {
            let origin = t * HOP;
            let i0 = TRIM.saturating_sub(origin);
            let i1 = FFT.min(SEGMENT + TRIM - origin);
            for i in i0..i1 {
                inv_weight[origin + i - TRIM] += window[i] * window[i];
            }
        }
        for weight in &mut inv_weight {
            *weight = (FFT as f32 * *weight).recip();
        }
        Self {
            real: forward.make_input_vec(),
            complex: forward.make_output_vec(),
            scratch: vec![
                Complex32::default();
                forward.get_scratch_len().max(inverse.get_scratch_len())
            ],
            forward,
            inverse,
            window,
            inv_weight,
        }
    }

    pub(super) fn pack(
        &mut self,
        stereo: &[Stereo],
        tensor: &mut [f32],
        cancel: &Cancel,
    ) -> Result<()> {
        ensure!(
            stereo.len() == SEGMENT && tensor.len() == VALUES,
            "Incorrect STFT buffer shape"
        );
        for ch in 0..2 {
            for t in 0..TIMES {
                cancel.check()?;
                let origin = t * HOP;
                for (i, value) in self.real.iter_mut().enumerate() {
                    let at = origin + i;
                    let x = if at < TRIM {
                        TRIM - at
                    } else if at >= SEGMENT + TRIM {
                        2 * (SEGMENT - 1) + TRIM - at
                    } else {
                        at - TRIM
                    };
                    *value = self.window[i] * stereo[x][ch];
                }
                self.forward.process_with_scratch(
                    &mut self.real,
                    &mut self.complex,
                    &mut self.scratch,
                )?;
                for f in 0..BINS {
                    // UVR deliberately suppresses the lowest three input bins.
                    let c = if f < 3 {
                        Complex32::default()
                    } else {
                        self.complex[f]
                    };
                    tensor[tensor_index(ch * 2, f, t)] = c.re;
                    tensor[tensor_index(ch * 2 + 1, f, t)] = c.im;
                }
            }
        }
        Ok(())
    }

    pub(super) fn reconstruct(
        &mut self,
        tensor: &[f32],
        out: &mut [Stereo],
        cancel: &Cancel,
    ) -> Result<()> {
        ensure!(
            out.len() == SEGMENT && tensor.len() == VALUES,
            "Incorrect iSTFT buffer shape"
        );
        out.fill([0.0; 2]);
        for ch in 0..2 {
            for t in 0..TIMES {
                cancel.check()?;
                for f in 0..BINS {
                    self.complex[f] = Complex32::new(
                        tensor[tensor_index(ch * 2, f, t)],
                        tensor[tensor_index(ch * 2 + 1, f, t)],
                    );
                }
                self.complex[0].im = 0.0;
                self.complex[BINS] = Complex32::default(); // Nyquist was cropped.
                self.inverse.process_with_scratch(
                    &mut self.complex,
                    &mut self.real,
                    &mut self.scratch,
                )?;
                let origin = t * HOP;
                let i0 = TRIM.saturating_sub(origin);
                let i1 = FFT.min(SEGMENT + TRIM - origin);
                for i in i0..i1 {
                    out[origin + i - TRIM][ch] += self.real[i] * self.window[i];
                }
            }
        }
        for (frame, inverse) in out.iter_mut().zip(&self.inv_weight) {
            for x in frame {
                *x *= inverse;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn centered_stft_preserves_stereo_alignment_and_normalization() {
        let cancel = Cancel::default();
        let mut stft = Stft::new();
        let wave: Vec<_> = (0..SEGMENT)
            .map(|i| {
                let phase = std::f64::consts::TAU * i as f64 / (SEGMENT - 1) as f64;
                [
                    (phase * 7650.0).cos() as f32 * 0.8,
                    (phase * 15963.0).cos() as f32 * 0.3,
                ]
            })
            .collect();
        let mut spectrum = vec![0.0; VALUES];
        stft.pack(&wave, &mut spectrum, &cancel).unwrap();
        assert_eq!(spectrum[tensor_index(0, 0, 50)], 0.0);
        assert!(spectrum[tensor_index(0, 150, 50)].abs() > 500.0);
        assert!(spectrum[tensor_index(2, 313, 50)].abs() > 100.0);
        let mut back = vec![[0.0; 2]; SEGMENT];
        stft.reconstruct(&spectrum, &mut back, &cancel).unwrap();
        let max = wave
            .iter()
            .zip(back)
            .flat_map(|(x, y)| [(x[0] - y[0]).abs(), (x[1] - y[1]).abs()])
            .fold(0.0, f32::max);
        assert!(max < 0.001, "worst reconstruction difference: {max}");
    }
}

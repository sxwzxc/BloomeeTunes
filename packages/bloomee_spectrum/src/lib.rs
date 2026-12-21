//! Shared between the mpv output tap and the seekable-file readers. The output
//! thread only copies samples; transforms are done on demand, never in push().
use realfft::{num_complex::Complex32, RealFftPlanner, RealToComplex};
use std::{f32::consts::TAU, sync::Arc};

pub const BANDS: usize = 48;
pub const WAVE: usize = 128;
pub const FRAME_BYTES: usize = BANDS + WAVE;

pub struct Analyzer {
    history: Vec<[f32; 2]>,
    cursor: usize,
    filled: usize,
    fft: Arc<dyn RealToComplex<f32>>,
    window: Vec<f32>,
    input: Vec<f32>,
    output: Vec<Complex32>,
    scratch: Vec<Complex32>,
    edges: [usize; BANDS + 1],
    stride: usize,
}

impl Analyzer {
    pub fn new(rate: u32) -> Option<Self> {
        if !(8_000..=384_000).contains(&rate) {
            return None;
        }
        let rate = rate as usize;
        let n = (rate / 23).next_power_of_two();
        let fft = RealFftPlanner::new().plan_fft_forward(n);
        let window = (0..n)
            .map(|i| 0.5 - 0.5 * (TAU * i as f32 / n as f32).cos())
            .collect();
        // A small linear component keeps the lowest bands distinct even at
        // 48 kHz. Keep the same frequency scale for low-rate files (quiet top).
        let mut edges = [0; BANDS + 1];
        for (i, edge) in edges.iter_mut().enumerate() {
            let hz = 200.0 * 91.0_f32.powf(i as f32 / BANDS as f32) - 180.0;
            *edge = (hz * n as f32 / rate as f32).ceil() as usize;
            *edge = (*edge).clamp(1, n / 2 + 1);
        }
        Some(Self {
            history: vec![[0.0; 2]; rate * 2 + n],
            cursor: 0,
            filled: 0,
            window,
            input: fft.make_input_vec(),
            output: fft.make_output_vec(),
            scratch: fft.make_scratch_vec(),
            fft,
            edges,
            stride: (rate / 12000).max(1),
        })
    }

    pub fn reset(&mut self) {
        self.cursor = 0;
        self.filled = 0;
    }

    #[inline]
    pub fn push(&mut self, left: f32, right: f32) {
        fn clean(v: f32) -> f32 {
            if v.is_finite() {
                v.clamp(-8.0, 8.0)
            } else {
                0.0
            }
        }
        self.history[self.cursor] = [clean(left), clean(right)];
        self.cursor += 1;
        if self.cursor == self.history.len() {
            self.cursor = 0;
        }
        self.filled = (self.filled + 1).min(self.history.len());
    }

    /// End the measurement at the audible sample, not at the end of mpv's
    /// look-ahead buffer. Delay is in output frames, not source time.
    pub fn snapshot(&mut self, delay_frames: usize) -> Option<[u8; FRAME_BYTES]> {
        if delay_frames >= self.filled {
            return None;
        }
        let n = self.window.len();
        let len = self.history.len();
        let count = n.min(self.filled - delay_frames);
        let start = (self.cursor + len - delay_frames - count) % len;
        let (head, tail) = self.history.split_at(start);
        let samples = || tail.iter().chain(head).take(count);
        let mut energy = [0.0f32; BANDS];
        let mut channel_power = [0.0; 2];
        // Sum channel powers, not samples: out-of-phase stereo is not silence.
        for (channel, power) in channel_power.iter_mut().enumerate() {
            self.input[..n - count].fill(0.0);
            for ((x, w), pair) in self.input[n - count..]
                .iter_mut()
                .zip(&self.window[n - count..])
                .zip(samples())
            {
                *x = pair[channel] * w;
                *power += *x * *x;
            }
            self.fft
                .process_with_scratch(&mut self.input, &mut self.output, &mut self.scratch)
                .ok()?;
            for (level, range) in energy.iter_mut().zip(self.edges.windows(2)) {
                for bin in &self.output[range[0]..range[1]] {
                    *level += bin.norm_sqr();
                }
            }
        }
        let mut frame = [0; FRAME_BYTES];
        // One-sided power, averaged over two channels, corrected for Hann RMS.
        let scale = 8.0 / (3.0 * (n * n) as f32);
        for (byte, power) in frame.iter_mut().zip(energy) {
            let db = 10.0 * (power * scale).log10();
            *byte = ((db + 84.0) * (255.0 / 84.0)).round() as u8;
        }

        // Trigger near the last rising zero crossing to steady periodic waves.
        let channel = usize::from(channel_power[1] > channel_power[0]);
        let width = WAVE * self.stride;
        let sample = |i: usize| self.history[(start + i) % len][channel];
        let end = (width..count)
            .rev()
            .take(width)
            .find(|&i| sample(i - 1) <= 0.0 && sample(i) > 0.0)
            .unwrap_or(count);
        for (i, byte) in frame[BANDS..].iter_mut().enumerate() {
            let Some(at) = (end + i * self.stride).checked_sub(width) else {
                *byte = 128;
                continue;
            };
            let sum: f32 = (at..at + self.stride).map(sample).sum();
            *byte = (128.0 + 127.0 * sum / self.stride as f32).round() as u8;
        }
        Some(frame)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(a: &mut Analyzer, rate: usize, freq: f32, gain: f32) {
        for i in 0..rate / 8 {
            let x = gain * (TAU * freq * i as f32 / rate as f32).sin();
            a.push(x, -x);
        }
    }

    fn peak(frame: &[u8]) -> usize {
        (0..BANDS).max_by_key(|&i| frame[i]).unwrap()
    }

    #[test]
    fn anti_phase_tones_have_a_waveform_and_ordered_peaks() {
        for rate in [8000, 44100, 48000, 96000, 192000, 384000] {
            let mut a = Analyzer::new(rate).unwrap();
            let mut last = None;
            for freq in [63., 250., 1000., 3000., 8000., 15000.] {
                if freq >= rate as f32 * 0.5 {
                    break;
                }
                tone(&mut a, rate as usize, freq, 0.8);
                let frame = a.snapshot(0).unwrap();
                let bin = peak(&frame);
                assert!(frame[bin] > 215);
                if let Some(previous) = last {
                    assert!(bin > previous);
                }
                last = Some(bin);
                if freq <= 3000. {
                    assert!(frame[BANDS..].iter().any(|&v| v > 154));
                }
            }
        }
    }

    #[test]
    fn output_delay_wrap_seek_and_silence() {
        let mut a = Analyzer::new(48000).unwrap();
        assert!(a.snapshot(0).is_none());
        for _ in 0..17 {
            tone(&mut a, 48000, 80., 0.8);
        }
        tone(&mut a, 48000, 7500., 0.8);
        assert!(peak(&a.snapshot(6000).unwrap()) < 6);
        assert!(peak(&a.snapshot(0).unwrap()) > 36);
        assert!(a.snapshot(usize::MAX).is_none());
        a.reset();
        a.push(f32::NAN, f32::INFINITY);
        assert!(a.snapshot(1).is_none());
        let quiet = a.snapshot(0).unwrap();
        assert_eq!(&quiet[..BANDS], &[0; BANDS]);
        assert_eq!(&quiet[BANDS..], &[128; WAVE]);
    }

    #[test]
    fn six_db_attenuation_reduces_amplitude_by_half() {
        let mut a = Analyzer::new(44100).unwrap();
        tone(&mut a, 44100, 440., 1.0);
        let loud = a.snapshot(0).unwrap();
        tone(&mut a, 44100, 440., 0.5);
        let soft = a.snapshot(0).unwrap();
        assert!((17..=19).contains(&(loud[peak(&loud)] - soft[peak(&soft)])));
    }
}

use super::filters::{Biquad, Kind};
use crate::{output::db_gain, Error};

const MAX_SECTIONS: usize = 32;
const VDC_SCALE: i32 = 100_000_000;

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct DdcProfile(Vec<[[i32; 5]; 2]>);

impl DdcProfile {
    pub(super) fn parse(values: &[i32]) -> Result<Self, Error> {
        if values.is_empty() || values.len() % 10 != 0 || values.len() / 10 > MAX_SECTIONS {
            return Err(Error::Settings);
        }
        let (first, second) = values.split_at(values.len() / 2);
        let mut sections = Vec::with_capacity(first.len() / 5);
        for (a, b) in first.chunks_exact(5).zip(second.chunks_exact(5)) {
            for bank in [a, b] {
                if bank
                    .iter()
                    .any(|x| !(-20 * VDC_SCALE..=20 * VDC_SCALE).contains(x))
                {
                    return Err(Error::Settings);
                }
                // VDC uses the opposite sign from the denominator coefficients.
                let s = i64::from(VDC_SCALE);
                let (a1, a2) = (i64::from(bank[3]), i64::from(bank[4]));
                if a2.abs() >= s || s - a1 - a2 <= 0 || s + a1 - a2 <= 0 {
                    return Err(Error::Settings);
                }
            }
            sections.push([a.try_into().unwrap(), b.try_into().unwrap()]);
        }
        Ok(Self(sections))
    }
}

struct Sos {
    b: [f64; 3],
    a: [f64; 2],
    z: [[f64; 2]; 2],
}

pub(super) struct Ddc(Vec<Sos>);

impl Ddc {
    pub(super) fn new(rate: u32, profile: &DdcProfile) -> Self {
        let use_44 = rate % 44_100 == 0 || rate.abs_diff(44_100) < rate.abs_diff(48_000);
        let base = if use_44 { 44_100 } else { 48_000 };
        let k = (f64::from(base) - f64::from(rate)) / f64::from(base + rate);
        // Map z^-1 = (k + z_out^-1)/(1 + k*z_out^-1) for non-native rates.
        let map = |p: [f64; 3]| {
            let [c, b, a] = p;
            [
                c + b * k + a * k * k,
                2.0 * k * (c + a) + b * (1.0 + k * k),
                c * k * k + b * k + a,
            ]
        };
        Self(
            profile
                .0
                .iter()
                .map(|section| {
                    let [b0, b1, b2, f1, f2] =
                        section[usize::from(!use_44)].map(|x| f64::from(x) / f64::from(VDC_SCALE));
                    let [a0, a1, a2] = map([1.0, -f1, -f2]);
                    Sos {
                        b: map([b0, b1, b2]).map(|x| x / a0),
                        a: [a1 / a0, a2 / a0],
                        z: [[0.0; 2]; 2],
                    }
                })
                .collect(),
        )
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let quiet = |x: f64| if x.abs() >= 1e-30 { x } else { 0.0 };
        let mut x = input.map(f64::from);
        for s in &mut self.0 {
            for (value, z) in x.iter_mut().zip(&mut s.z) {
                let y = s.b[0] * *value + z[0];
                z[0] = quiet(s.b[1] * *value - s.a[0] * y + z[1]);
                z[1] = quiet(s.b[2] * *value - s.a[1] * y);
                *value = y;
            }
        }
        x.map(|x| x.clamp(-64.0, 64.0) as f32)
    }

    pub(super) fn reset(&mut self) {
        for s in &mut self.0 {
            s.z = [[0.0; 2]; 2];
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct ParametricProfile {
    gain: i32,
    bands: Vec<[i32; 5]>,
}

impl ParametricProfile {
    pub(super) fn parse(values: &[i32]) -> Result<Self, Error> {
        let (&gain, bands) = values.split_first().ok_or(Error::Settings)?;
        if !(-600..=240).contains(&gain) || bands.len() % 5 != 0 || bands.len() / 5 > MAX_SECTIONS {
            return Err(Error::Settings);
        }
        let mut sections = Vec::with_capacity(bands.len() / 5);
        for band in bands.chunks_exact(5) {
            let [kind, hz, db, q, channel]: [i32; 5] = band.try_into().unwrap();
            if !(0..=4).contains(&kind)
                || !(10..=24_000).contains(&hz)
                || !(-300..=300).contains(&db)
                || !(10..=3000).contains(&q)
                || !(0..=2).contains(&channel)
            {
                return Err(Error::Settings);
            }
            sections.push([kind, hz, db, q, channel]);
        }
        Ok(Self {
            gain,
            bands: sections,
        })
    }
}

pub(super) struct ParametricEq {
    filters: Vec<(Biquad, i32)>,
    gain: f32,
}

impl ParametricEq {
    pub(super) fn new(rate: f32, profile: &ParametricProfile) -> Option<Self> {
        let filters: Vec<_> = profile
            .bands
            .iter()
            .filter_map(|&[kind, hz, db, q, channel]| {
                if kind < 3 && db == 0 {
                    return None;
                }
                if hz as f32 >= rate * 0.5 && matches!(kind, 0 | 2 | 3) {
                    return None;
                }
                let db = db as f32 * 0.1;
                let kind = match kind {
                    1 => Kind::LowShelf(db),
                    2 => Kind::ShelfByQ(db),
                    3 => Kind::Low,
                    4 => Kind::High,
                    _ => Kind::Peak(db),
                };
                Some((Biquad::new(rate, hz as f32, q as f32 * 0.01, kind), channel))
            })
            .collect();
        (!filters.is_empty() || profile.gain != 0).then(|| Self {
            filters,
            gain: db_gain(profile.gain as f32 * 0.1),
        })
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mut x = input.map(|v| v * self.gain);
        for (filter, channel) in &mut self.filters {
            match *channel {
                1 => x[0] = filter.sample(0, x[0]),
                2 => x[1] = filter.sample(1, x[1]),
                _ => x = filter.process(x),
            }
        }
        x
    }

    pub(super) fn reset(&mut self) {
        for (filter, _) in &mut self.filters {
            filter.reset();
        }
    }
}

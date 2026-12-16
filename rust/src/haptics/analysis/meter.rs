use super::{level, Pulse};

/// Adds modest emphasis to existing hits only when a regular pulse has a
/// distinctive accent repeating over at least three bars of four.
pub(super) fn emphasize(pulses: &mut [Pulse]) {
    let anchors: Vec<_> = pulses
        .iter()
        .enumerate()
        .filter_map(|(i, pulse)| {
            (pulse.intensity >= 0.22 && (pulse.texture != 0 || pulse.intensity >= 0.45))
                .then_some(i)
        })
        .collect();
    let mut first = 0;
    while first + 12 <= anchors.len() {
        let period = pulses[anchors[first + 1]].ms - pulses[anchors[first]].ms;
        if !(280..=860).contains(&period) {
            first += 1;
            continue;
        }
        let tolerance = (period / 12).max(26);
        let mut end = first + 2;
        while end < anchors.len() {
            let gap = pulses[anchors[end]].ms - pulses[anchors[end - 1]].ms;
            if gap.abs_diff(period) > tolerance {
                break;
            }
            end += 1;
        }
        if end - first >= 12 {
            emphasize_run(pulses, &anchors[first..end]);
        }
        first = end;
    }
}

fn emphasize_run(pulses: &mut [Pulse], anchors: &[usize]) {
    let bars = anchors.chunks_exact(4);
    let count = bars.len();
    let mut phases = [0.0f32; 4];
    let mut votes = [0; 4];
    let evidence = |pulse: &Pulse| 0.72 * pulse.intensity + 0.28 * (1.0 - pulse.sharpness);
    for bar in bars.clone() {
        let strengths: [f32; 4] = std::array::from_fn(|i| evidence(&pulses[bar[i]]));
        for phase in 0..4 {
            phases[phase] += strengths[phase];
            if (0..4).all(|i| i == phase || strengths[phase] >= strengths[i] + 0.025) {
                votes[phase] += 1;
            }
        }
    }
    let phase = (0..4)
        .max_by(|&a, &b| phases[a].total_cmp(&phases[b]))
        .unwrap();
    let rival = (0..4)
        .filter(|&i| i != phase)
        .map(|i| phases[i])
        .fold(0.0, f32::max);
    if votes[phase] * 4 < count * 3 || phases[phase] - rival < 0.055 * count as f32 {
        return;
    }

    // Evidence for a downbeat alone does not imply a drum backbeat. Both
    // alternating slots should repeatedly be brighter than the other two.
    let backbeats = [(phase + 1) % 4, (phase + 3) % 4];
    let backbeat_votes = bars
        .clone()
        .filter(|bar| {
            let low = pulses[bar[phase]]
                .sharpness
                .max(pulses[bar[(phase + 2) % 4]].sharpness);
            backbeats
                .iter()
                .all(|&i| pulses[bar[i]].sharpness >= (low + 0.14).max(0.52))
        })
        .count();
    for bar in bars {
        lift(&mut pulses[bar[phase]], 0.08);
        if backbeat_votes * 4 >= count * 3 {
            for slot in backbeats {
                lift(&mut pulses[bar[slot]], 0.045);
            }
        }
    }
}

fn lift(pulse: &mut Pulse, amount: f32) {
    pulse.intensity = (pulse.intensity + amount).min(1.0);
    pulse.level = level(pulse.intensity);
}

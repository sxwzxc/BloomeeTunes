use serde::Serialize;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct AffinityReport {
    status: &'static str,
    ranking: Option<&'static str>,
    available_cpus: Vec<usize>,
    visible_topology: Vec<Core>,
    preferred_cpus: Vec<usize>,
    pub(super) applied_cpus: Option<Vec<usize>>,
    error_number: Option<i32>,
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
struct Core {
    id: usize,
    capacity: Option<u32>,
    max_khz: Option<u32>,
}

#[cfg(any(target_os = "android", test))]
fn prefer(cores: &[Core], threads: usize) -> Option<(&'static str, Vec<usize>)> {
    fn distinct(cores: &[Core], key: impl Fn(&Core) -> Option<u32>) -> bool {
        !cores.is_empty()
            && cores.iter().all(|core| key(core).is_some())
            && cores.iter().any(|core| key(core) != key(&cores[0]))
    }

    let capacity = distinct(cores, |core| core.capacity);
    let frequency = distinct(cores, |core| core.max_khz);
    let ranking = match (capacity, frequency) {
        (true, true) => "capacityThenMaxFrequency",
        (true, false) => "capacity",
        (false, true) => "maxFrequency",
        (false, false) => return None,
    };
    let mut sorted = cores.to_vec();
    sorted.sort_unstable_by_key(|core| {
        (
            std::cmp::Reverse(if capacity { core.capacity } else { None }),
            std::cmp::Reverse(if frequency { core.max_khz } else { None }),
            core.id,
        )
    });
    Some((
        ranking,
        sorted
            .into_iter()
            .take(threads.max(1))
            .map(|core| core.id)
            .collect(),
    ))
}

#[cfg(target_os = "android")]
pub(super) fn apply(threads: usize) -> AffinityReport {
    fn current_cpus() -> std::io::Result<Vec<usize>> {
        // Zero means the calling thread, not every thread in the process.
        unsafe {
            let mut mask: libc::cpu_set_t = std::mem::zeroed();
            if libc::sched_getaffinity(0, std::mem::size_of_val(&mask), &mut mask) != 0 {
                return Err(std::io::Error::last_os_error());
            }
            Ok((0..libc::CPU_SETSIZE)
                .filter(|cpu| libc::CPU_ISSET(*cpu, &mask))
                .collect())
        }
    }

    let mut report = AffinityReport {
        status: "topologyUnknown",
        ranking: None,
        available_cpus: Vec::new(),
        visible_topology: Vec::new(),
        preferred_cpus: Vec::new(),
        applied_cpus: None,
        error_number: None,
    };
    report.available_cpus = match current_cpus() {
        Ok(cpus) => cpus,
        Err(error) => {
            report.status = "queryFailed";
            report.error_number = error.raw_os_error();
            return report;
        }
    };
    report.applied_cpus = Some(report.available_cpus.clone());
    report.visible_topology = report
        .available_cpus
        .iter()
        .map(|&id| {
            let read = |field: &str| {
                std::fs::read_to_string(format!("/sys/devices/system/cpu/cpu{id}/{field}"))
                    .ok()
                    .and_then(|text| text.trim().parse::<u32>().ok())
                    .filter(|&value| value > 0)
            };
            Core {
                id,
                capacity: read("cpu_capacity"),
                max_khz: read("cpufreq/cpuinfo_max_freq"),
            }
        })
        .collect();
    let Some((ranking, cpus)) = prefer(&report.visible_topology, threads) else {
        return report;
    };
    report.ranking = Some(ranking);
    report.preferred_cpus = cpus;
    if report.preferred_cpus.len() == report.available_cpus.len() {
        report.status = "alreadyAvailable";
        return report;
    }

    // The separator creates its ORT/XNNPACK workers after this call. Their
    // pthreads inherit this mask; the app's UI and playback are untouched.
    let result = unsafe {
        let mut mask: libc::cpu_set_t = std::mem::zeroed();
        for &cpu in &report.preferred_cpus {
            libc::CPU_SET(cpu, &mut mask);
        }
        libc::sched_setaffinity(0, std::mem::size_of_val(&mask), &mask)
    };
    if result != 0 {
        report.status = "setFailed";
        report.error_number = std::io::Error::last_os_error().raw_os_error();
    }
    match current_cpus() {
        Ok(cpus) => {
            if result == 0 {
                report.status = if cpus.len() == report.preferred_cpus.len()
                    && report.preferred_cpus.iter().all(|cpu| cpus.contains(cpu))
                {
                    "applied"
                } else {
                    "limitedBySystem"
                };
            }
            report.applied_cpus = Some(cpus);
        }
        Err(error) => {
            report.applied_cpus = None;
            if result == 0 {
                report.status = "verifyFailed";
                report.error_number = error.raw_os_error();
            }
        }
    }
    report
}

#[cfg(test)]
mod tests {
    use super::*;

    fn core(id: usize, capacity: u32, max_khz: u32) -> Core {
        Core {
            id,
            capacity: Some(capacity),
            max_khz: Some(max_khz),
        }
    }

    #[test]
    fn priority_cores_are_selected_from_the_allowed_mask_not_cpu_numbering() {
        let cores = [
            core(0, 1024, 3200),
            core(1, 410, 1700),
            core(2, 1024, 2800),
            core(4, 850, 2700),
            core(6, 410, 1800),
        ];
        assert_eq!(prefer(&cores, 1).unwrap().1, [0]);
        assert_eq!(prefer(&cores, 2).unwrap().1, [0, 2]);
        assert_eq!(prefer(&cores, 3).unwrap().1, [0, 2, 4]);
        assert_eq!(prefer(&cores, 4).unwrap().1, [0, 2, 4, 6]);
        assert_eq!(prefer(&cores[1..], 1).unwrap().1, [2]);
    }

    #[test]
    fn frequency_is_a_fallback_but_missing_or_uniform_topology_is_not_guessed() {
        let mut cores = [core(1, 100, 1600), core(3, 100, 3100)];
        assert_eq!(prefer(&cores, 1), Some(("maxFrequency", vec![3])));
        cores[0].max_khz = None;
        assert!(prefer(&cores, 1).is_none());
    }
}

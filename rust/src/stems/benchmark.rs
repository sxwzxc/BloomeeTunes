use std::{
    collections::BTreeMap,
    fs,
    io::{BufReader, Read},
    path::Path,
    time::Instant,
};

use anyhow::{ensure, Result};
use serde::{Deserialize, Serialize};

use super::{
    affinity::AffinityReport, inference::Model, pipeline, spectral, worker, Failure, Fault,
    InferenceOptions, Stage, Work, RATE,
};

pub(crate) struct BenchmarkOptions {
    inference: InferenceOptions,
    passes: u32,
}

impl BenchmarkOptions {
    pub(crate) fn new(mode: &str, threads: u32, passes: u32) -> Result<Self> {
        ensure!((1..=3).contains(&passes), "Invalid benchmark pass count");
        Ok(Self {
            inference: InferenceOptions::new(mode, threads)?,
            passes,
        })
    }
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Timings {
    pub(super) model_verify_us: u64,
    pub(super) session_setup_us: u64,
    pub(super) decode_resample_us: u64,
    pub(super) stft_us: u64,
    pub(super) inference_us: u64,
    pub(super) istft_us: u64,
    pub(super) mix_and_spool_us: u64,
    pub(super) encode_us: u64,
    pub(super) verify_us: u64,
    pub(super) output_hash_us: u64,
    pub(super) trace_read_us: u64,
}

pub(super) fn elapsed(start: Instant) -> u64 {
    start.elapsed().as_micros() as u64
}

pub(super) fn timed<T>(total: Option<&mut u64>, work: impl FnOnce() -> T) -> T {
    if let Some(total) = total {
        let start = Instant::now();
        let result = work();
        *total += elapsed(start);
        result
    } else {
        work()
    }
}

#[derive(Default)]
pub(super) struct Measurements {
    pub(super) timings: Timings,
    pub(super) windows: u32,
    pub(super) source_rate: u32,
    pub(super) source_channels: Option<usize>,
    pub(super) source_codec: Option<&'static str>,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct ProviderSample {
    node_calls: usize,
    node_duration_us: u64,
}

pub(super) type ExecutionProfile = BTreeMap<String, ProviderSample>;

pub(super) fn read_execution_profile(path: &Path) -> Result<ExecutionProfile> {
    #[derive(Deserialize)]
    struct TraceEvent {
        cat: String,
        name: String,
        dur: Option<u64>,
        args: Option<TraceArgs>,
    }
    #[derive(Deserialize)]
    struct TraceArgs {
        provider: Option<String>,
    }
    let file = fs::File::open(path)?;
    let events: Vec<TraceEvent> =
        serde_json::from_reader(BufReader::new(file.take(8 * 1024 * 1024)))?;
    let mut profile = ExecutionProfile::new();
    for event in events {
        if event.cat != "Node" || !event.name.ends_with("_kernel_time") {
            continue;
        }
        if let Some(provider) = event.args.and_then(|args| args.provider) {
            let entry = profile.entry(provider).or_default();
            entry.node_calls += 1;
            entry.node_duration_us += event.dur.unwrap_or(0);
        }
    }
    Ok(profile)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct BenchmarkSample<'a> {
    pass: u32,
    reused_session: bool,
    native_elapsed_us: u64,
    frames: u64,
    output_rate: usize,
    output_bytes: [Option<u64>; 2],
    window_frames: usize,
    step_frames: usize,
    windows: u32,
    source_rate: u32,
    source_channels: Option<usize>,
    source_codec: Option<&'static str>,
    ort_build: &'static str,
    ort_intra_threads: usize,
    android_cpu_affinity: Option<&'a AffinityReport>,
    first_window_execution: Option<&'a ExecutionProfile>,
    timings_us: Timings,
}

pub(crate) fn run_benchmark(
    work: &Work,
    source: &Path,
    model: &Path,
    dir: &Path,
    options: BenchmarkOptions,
    mut progress: impl FnMut(Stage, u64, Option<u64>),
    mut sample: impl FnMut(BenchmarkSample<'_>) -> bool,
) -> std::result::Result<(), Failure> {
    worker::lower_priority();
    #[cfg(target_os = "android")]
    let affinity = Some(super::affinity::apply(options.inference.threads));
    #[cfg(not(target_os = "android"))]
    let affinity: Option<AffinityReport> = None;
    let token = work.token();
    let mut session = None;
    for pass in 1..=options.passes {
        let mut measurements = Measurements::default();
        let at = Instant::now();
        if session.is_none() {
            let loaded = Model::load_benchmark(
                model,
                token,
                options.inference,
                dir,
                &mut measurements.timings,
            )?;
            session = Some(loaded);
        }
        let output = pipeline::separate(
            source,
            model,
            dir,
            &mut session,
            options.inference,
            token,
            &mut progress,
            Some(&mut measurements),
        )?;
        let native_elapsed_us = elapsed(at).saturating_sub(measurements.timings.trace_read_us);
        let output_bytes = [pipeline::VOCALS, pipeline::INSTRUMENTAL]
            .map(|file| fs::metadata(dir.join(file)).ok().map(|m| m.len()));
        if !sample(BenchmarkSample {
            pass,
            reused_session: pass > 1,
            native_elapsed_us,
            frames: output.frames,
            output_rate: RATE,
            output_bytes,
            window_frames: spectral::SEGMENT,
            step_frames: spectral::STEP,
            windows: measurements.windows,
            source_rate: measurements.source_rate,
            source_channels: measurements.source_channels,
            source_codec: measurements.source_codec,
            ort_build: ort::info(),
            ort_intra_threads: options.inference.ort_threads(),
            android_cpu_affinity: affinity.as_ref(),
            first_window_execution: if pass == 1 {
                session.as_ref().and_then(Model::execution_profile)
            } else {
                None
            },
            timings_us: measurements.timings,
        }) {
            work.abort();
        }
        token
            .check()
            .map_err(|e| Failure::new(Fault::Inference, e))?;
        // Free this pass's files before creating the next pair in the same scratch space.
        for file in [pipeline::VOCALS, pipeline::INSTRUMENTAL] {
            fs::remove_file(dir.join(file)).map_err(|e| Failure::new(Fault::Storage, e.into()))?;
        }
    }
    Ok(())
}

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_ls_bloomee_musicplayer_StemForegroundBenchmark_nativeVulkanAdapters(
    env: jni::JNIEnv,
    _this: jni::objects::JObject,
) -> jni::sys::jstring {
    fn adapters() -> Result<Vec<serde_json::Value>> {
        use ash::{vk, Entry};
        // Only the system loader is queried. No surfaces or GPU queues are created.
        unsafe {
            let entry = Entry::load()?;
            let instance = entry.create_instance(&vk::InstanceCreateInfo::default(), None)?;
            let devices = instance.enumerate_physical_devices().map(|devices| {
                devices.into_iter().map(|device| {
                    let p = instance.get_physical_device_properties(device);
                    serde_json::json!({
                        "name": p.device_name_as_c_str().ok().map(|name| name.to_string_lossy()),
                        "vendorId": p.vendor_id,
                        "deviceId": p.device_id,
                        "deviceType": p.device_type.as_raw(),
                        "apiVersion": format!("{}.{}.{}", vk::api_version_major(p.api_version),
                            vk::api_version_minor(p.api_version), vk::api_version_patch(p.api_version)),
                        "driverVersionRaw": p.driver_version,
                    })
                }).collect()
            });
            instance.destroy_instance(None);
            Ok(devices?)
        }
    }
    adapters()
        .ok()
        .and_then(|devices| serde_json::to_string(&devices).ok())
        .and_then(|json| env.new_string(json).ok())
        .map_or(std::ptr::null_mut(), |json| json.into_raw())
}

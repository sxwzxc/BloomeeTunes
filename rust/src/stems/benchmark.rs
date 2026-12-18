use std::{
    collections::BTreeMap,
    fs,
    io::{BufReader, Read},
    path::Path,
    time::Instant,
};

use anyhow::{anyhow, ensure, Result};
use ort::ep::{ExecutionProvider, ExecutionProviderDispatch};
use serde::{Deserialize, Serialize};

use super::{
    affinity::AffinityReport, inference::Model, pipeline, spectral, worker, Failure, Fault, Stage,
    Work, RATE,
};

#[derive(Clone, Copy)]
pub(super) enum Backend {
    Cpu,
    Xnnpack,
    WebGpu,
    Qnn(QnnBackend),
    CoreMl(ort::ep::coreml::ComputeUnits),
}

#[derive(Clone, Copy)]
pub(super) enum QnnBackend {
    Gpu,
    Htp,
}

pub(crate) struct BenchmarkOptions {
    pub(super) backend: Backend,
    pub(super) threads: usize,
    passes: u32,
}

impl BenchmarkOptions {
    pub(crate) fn new(mode: &str, threads: u32, passes: u32) -> Result<Self> {
        use ort::ep::coreml::ComputeUnits;
        let backend = match mode {
            "cpu" if matches!(threads, 1 | 2 | 4 | 6 | 8) => Backend::Cpu,
            "xnnpack" if matches!(threads, 1 | 2 | 4) => Backend::Xnnpack,
            "webgpu" if threads == 2 => Backend::WebGpu,
            "qnnGpu" if threads == 2 => Backend::Qnn(QnnBackend::Gpu),
            "qnnHtp" if threads == 2 => Backend::Qnn(QnnBackend::Htp),
            "coremlAll" if threads == 2 => Backend::CoreMl(ComputeUnits::All),
            "coremlGpu" if threads == 2 => Backend::CoreMl(ComputeUnits::CPUAndGPU),
            "coremlAne" if threads == 2 => Backend::CoreMl(ComputeUnits::CPUAndNeuralEngine),
            _ => return Err(anyhow!("Invalid benchmark backend or thread count")),
        };
        ensure!((1..=3).contains(&passes), "Invalid benchmark pass count");
        Ok(Self {
            backend,
            threads: threads as usize,
            passes,
        })
    }

    pub(super) fn providers(&self) -> Result<Vec<ExecutionProviderDispatch>> {
        use ort::ep::{coreml::ModelFormat, webgpu::DawnBackendType, CoreML, WebGPU, XNNPACK};
        fn required<E: ExecutionProvider>(
            ep: E,
            build: impl FnOnce(E) -> ExecutionProviderDispatch,
        ) -> Result<ExecutionProviderDispatch> {
            ensure!(
                ep.is_available()?,
                "Execution provider is not packaged: {}",
                ep.name()
            );
            Ok(build(ep).error_on_failure())
        }

        Ok(match self.backend {
            Backend::Cpu | Backend::Qnn(_) => vec![],
            Backend::Xnnpack => vec![required(
                XNNPACK::default().with_intra_op_num_threads(self.threads.try_into()?),
                XNNPACK::build,
            )?],
            Backend::WebGpu => vec![required(
                WebGPU::default().with_dawn_backend_type(DawnBackendType::Vulkan),
                WebGPU::build,
            )?],
            Backend::CoreMl(units) => vec![required(
                CoreML::default()
                    .with_model_format(ModelFormat::MLProgram)
                    .with_compute_units(units)
                    .with_static_input_shapes(true),
                CoreML::build,
            )?],
        })
    }

    pub(super) fn ort_threads(&self) -> usize {
        if matches!(self.backend, Backend::Xnnpack) {
            1
        } else {
            self.threads
        }
    }
}

impl QnnBackend {
    pub(super) fn attach(
        self,
        builder: ort::session::builder::SessionBuilder,
    ) -> Result<ort::session::builder::SessionBuilder> {
        use once_cell::sync::OnceCell;
        use ort::{environment::Environment, memory::DeviceType};
        const EP: &str = "QNNExecutionProvider";
        static QNN_LIBRARY: OnceCell<ort::ep::ExecutionProviderLibrary> = OnceCell::new();

        ensure!(
            cfg!(all(target_os = "android", target_arch = "aarch64")),
            "QNN benchmarks require Android ARM64"
        );

        let env = Environment::current()?;
        QNN_LIBRARY
            .get_or_try_init(|| env.register_ep_library(EP, "libonnxruntime_providers_qnn.so"))?;
        let devices = || env.devices().filter(|device| device.ep().ok() == Some(EP));
        let (backend_type, device_type) = match self {
            Self::Gpu => ("gpu", DeviceType::GPU),
            Self::Htp => ("htp", DeviceType::NPU),
        };
        let device = devices()
            .find(|device| device.ty() == device_type)
            .or_else(|| match self {
                // Some Android ORT builds expose only QNN's synthesized NPU device.
                // The explicit backend option overrides the provider's device-derived default.
                Self::Gpu => devices().find(|device| device.ty() == DeviceType::NPU),
                Self::Htp => None,
            })
            .ok_or_else(|| anyhow!("QNN has no device for the requested backend"))?;
        let mut options = vec![(format!("{EP}.backend_type"), backend_type.to_owned())];
        if matches!(self, Self::Htp) {
            options.push((format!("{EP}.htp_performance_mode"), "balanced".to_owned()));
        }
        builder
            .with_devices([device], Some(&options))
            .map_err(|error| anyhow!(error.to_string()))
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
    let affinity = Some(super::affinity::apply(options.threads));
    #[cfg(not(target_os = "android"))]
    let affinity: Option<AffinityReport> = None;
    let token = work.token();
    let mut session = None;
    for pass in 1..=options.passes {
        let mut measurements = Measurements::default();
        let at = Instant::now();
        if session.is_none() {
            let loaded =
                Model::load_benchmark(model, token, &options, dir, &mut measurements.timings)
                    .map_err(|error| Failure::new(Fault::Backend, error))?;
            session = Some(loaded);
        }
        let output = pipeline::separate(
            source,
            model,
            dir,
            &mut session,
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
            ort_intra_threads: options.ort_threads(),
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

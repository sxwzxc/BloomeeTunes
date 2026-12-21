use anyhow::{anyhow, ensure, Result};
use ort::{
    ep::{
        coreml, webgpu::DawnBackendType, CoreML, ExecutionProvider, ExecutionProviderDispatch,
        WebGPU, CPU, XNNPACK,
    },
    session::builder::SessionBuilder,
};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Backend {
    Cpu,
    Xnnpack,
    WebGpu,
    QnnGpu,
    QnnHtp,
    CoreMlAll,
    CoreMlGpu,
    CoreMlAne,
    #[cfg(target_os = "windows")]
    DirectMl,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct InferenceOptions {
    backend: Backend,
    pub(super) threads: usize,
}

impl InferenceOptions {
    #[cfg(test)]
    pub(super) const CPU: Self = Self {
        backend: Backend::Cpu,
        threads: 2,
    };

    pub(crate) fn new(mode: &str, threads: u32) -> Result<Self> {
        let backend = match mode {
            "cpu" if matches!(threads, 1 | 2 | 4 | 6 | 8) => Backend::Cpu,
            "xnnpack" if matches!(threads, 1 | 2 | 4) => Backend::Xnnpack,
            "webgpu" if threads == 2 => Backend::WebGpu,
            "qnnGpu" if threads == 2 => Backend::QnnGpu,
            "qnnHtp" if threads == 2 => Backend::QnnHtp,
            "coremlAll" if threads == 2 => Backend::CoreMlAll,
            "coremlGpu" if threads == 2 => Backend::CoreMlGpu,
            "coremlAne" if threads == 2 => Backend::CoreMlAne,
            #[cfg(target_os = "windows")]
            "directml" if threads == 2 => Backend::DirectMl,
            _ => return Err(anyhow!("Invalid separation backend or thread count")),
        };
        Ok(Self {
            backend,
            threads: threads as usize,
        })
    }

    fn coreml(self) -> Option<coreml::ComputeUnits> {
        match self.backend {
            Backend::CoreMlAll => Some(coreml::ComputeUnits::All),
            Backend::CoreMlGpu => Some(coreml::ComputeUnits::CPUAndGPU),
            Backend::CoreMlAne => Some(coreml::ComputeUnits::CPUAndNeuralEngine),
            _ => None,
        }
    }

    pub(super) fn ort_threads(self) -> usize {
        if self.backend == Backend::Xnnpack {
            1
        } else {
            self.threads
        }
    }

    pub(super) fn configure(self, mut builder: SessionBuilder) -> Result<SessionBuilder> {
        let config = |error: ort::Error<SessionBuilder>| anyhow!(error.to_string());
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

        let mut providers = vec![];
        #[cfg(target_os = "windows")]
        if self.backend == Backend::DirectMl {
            use ort::ep::DirectML;
            ensure!(super::windows::runtime()?.directml_loaded, "DirectML.dll is unavailable");
            providers.push(required(DirectML::default().with_device_id(0), DirectML::build)?);
            builder = builder.with_parallel_execution(false).map_err(config)?;
        }
        if let Some(units) = self.coreml() {
            providers.push(required(
                CoreML::default()
                    .with_model_format(coreml::ModelFormat::MLProgram)
                    .with_compute_units(units)
                    .with_static_input_shapes(true),
                CoreML::build,
            )?);
        } else if self.backend == Backend::Xnnpack {
            providers.push(required(
                XNNPACK::default().with_intra_op_num_threads(self.threads.try_into()?),
                XNNPACK::build,
            )?);
        } else if self.backend == Backend::WebGpu {
            providers.push(required(
                WebGPU::default().with_dawn_backend_type(DawnBackendType::Vulkan),
                WebGPU::build,
            )?);
        }
        providers.push(
            CPU::default()
                .with_arena_allocator(false)
                .build()
                .error_on_failure(),
        );
        builder = builder
            .with_execution_providers(providers)
            .map_err(config)?
            .with_intra_threads(self.ort_threads())
            .map_err(config)?
            .with_inter_threads(1)
            .map_err(config)?
            .with_intra_op_spinning(false)
            .map_err(config)?
            .with_inter_op_spinning(false)
            .map_err(config)?
            .with_memory_pattern(false)
            .map_err(config)?;
        let qnn = matches!(self.backend, Backend::QnnGpu | Backend::QnnHtp);
        if qnn || self.coreml().is_some() {
            builder = builder
                .with_dimension_override("batch_size", 1)
                .map_err(config)?;
        }
        if qnn {
            builder = attach_qnn(builder, self.backend == Backend::QnnGpu)?;
        }
        Ok(builder)
    }
}

fn attach_qnn(builder: SessionBuilder, gpu: bool) -> Result<SessionBuilder> {
    use once_cell::sync::OnceCell;
    use ort::{environment::Environment, memory::DeviceType};
    const EP: &str = "QNNExecutionProvider";
    static QNN_LIBRARY: OnceCell<ort::ep::ExecutionProviderLibrary> = OnceCell::new();

    ensure!(
        cfg!(all(target_os = "android", target_arch = "aarch64")),
        "QNN requires Android ARM64"
    );
    let env = Environment::current()?;
    QNN_LIBRARY
        .get_or_try_init(|| env.register_ep_library(EP, "libonnxruntime_providers_qnn.so"))?;
    let devices = || env.devices().filter(|device| device.ep().ok() == Some(EP));
    let device_type = if gpu {
        DeviceType::GPU
    } else {
        DeviceType::NPU
    };
    let device = devices()
        .find(|device| device.ty() == device_type)
        .or_else(|| {
            // The explicit GPU backend overrides a synthesized QNN device's default.
            gpu.then(|| devices().find(|device| device.ty() == DeviceType::NPU))
                .flatten()
        })
        .ok_or_else(|| anyhow!("QNN has no device for the requested backend"))?;
    let mut options = vec![(
        format!("{EP}.backend_type"),
        if gpu { "gpu" } else { "htp" }.to_owned(),
    )];
    if !gpu {
        options.push((format!("{EP}.htp_performance_mode"), "balanced".to_owned()));
    }
    builder
        .with_devices([device], Some(&options))
        .map_err(|error| anyhow!(error.to_string()))
}

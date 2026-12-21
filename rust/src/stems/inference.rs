use std::{
    fs::File,
    io::{BufReader, Read},
    path::Path,
};

use anyhow::{anyhow, ensure, Context, Result};
use once_cell::sync::OnceCell;
use ort::{
    memory::Allocator,
    session::{IoBinding, Session},
    value::{Tensor, TensorElementType, ValueType},
};
use sha2::{Digest, Sha256};

use super::{
    benchmark::{read_execution_profile, timed, ExecutionProfile, Timings},
    spectral::{Stft, SHAPE},
    Cancel, Failure, Fault, InferenceOptions, Stereo,
};

const BYTE_LENGTH: u64 = 59_074_342;
const SHA: &str = "3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8";
static RUNTIME: OnceCell<()> = OnceCell::new();

pub(super) fn file_hash(
    path: &Path,
    cancel: &Cancel,
    mut read_progress: impl FnMut(u64, u64),
) -> Result<String> {
    let file = File::open(path)?;
    let size = file.metadata()?.len();
    let mut reader = BufReader::new(file);
    let mut block = vec![0; 256 * 1024];
    let mut sha = Sha256::new();
    let mut done = 0;
    loop {
        cancel.check()?;
        let bytes = reader.read(&mut block)?;
        if bytes == 0 {
            break;
        }
        sha.update(&block[..bytes]);
        done += bytes as u64;
        read_progress(done, size);
    }
    ensure!(done == size, "File length changed while being hashed");
    Ok(format!("{:x}", sha.finalize()))
}

pub(super) fn init() -> Result<()> {
    RUNTIME.get_or_try_init(|| -> Result<()> {
        #[cfg(target_os = "ios")]
        let builder = {
            extern "C" {
                fn OrtGetApiBase() -> *const ort::sys::OrtApiBase;
            }
            // The CocoaPods framework is static and linked into Runner. Its
            // function table is immutable and has process lifetime.
            unsafe {
                let base = OrtGetApiBase()
                    .as_ref()
                    .context("Missing ONNX Runtime C API")?;
                let api = (base.GetApi)(ort::sys::ORT_API_VERSION)
                    .as_ref()
                    .context("Unsupported ONNX Runtime C API version")?;
                ort::set_api(api.clone());
            }
            ort::init()
        };
        #[cfg(target_os = "windows")]
        let builder = {
            super::windows::runtime()?;
            ort::init()
        };
        #[cfg(not(any(target_os = "ios", target_os = "windows")))]
        let builder = {
            #[cfg(target_os = "android")]
            let library = std::path::PathBuf::from("libonnxruntime.so");
            #[cfg(not(target_os = "android"))]
            let library = std::env::var_os("ORT_DYLIB_PATH")
                .map(std::path::PathBuf::from)
                .context("Set ORT_DYLIB_PATH to the local ONNX Runtime 1.24 library")?;
            ort::init_from(library)?
        };
        builder.with_telemetry(false).commit();
        Ok(())
    })?;
    Ok(())
}

fn require_shape(value: &ValueType) -> Result<()> {
    let ValueType::Tensor {
        ty: TensorElementType::Float32,
        shape,
        ..
    } = value
    else {
        anyhow::bail!("The MDX model must use FP32 tensors");
    };
    ensure!(
        shape.len() == SHAPE.len()
            && matches!(shape[0], -1 | 1)
            && shape[1..]
                .iter()
                .zip(&SHAPE[1..])
                .all(|(got, want)| *got == *want as i64),
        "Unexpected MDX tensor shape: {shape:?}"
    );
    Ok(())
}

pub(super) struct Model {
    session: Session,
    binding: IoBinding,
    input: Tensor<f32>,
    input_name: String,
    output_name: String,
    stft: Stft,
    trace_pending: bool,
    execution_profile: Option<ExecutionProfile>,
}

impl Model {
    pub(super) fn load(
        path: &Path,
        cancel: &Cancel,
        options: InferenceOptions,
    ) -> Result<Self, Failure> {
        Self::load_configured(path, cancel, options, None)
    }

    pub(super) fn load_benchmark(
        path: &Path,
        cancel: &Cancel,
        options: InferenceOptions,
        work: &Path,
        timings: &mut Timings,
    ) -> Result<Self, Failure> {
        Self::load_configured(path, cancel, options, Some((work, timings)))
    }

    fn load_configured(
        path: &Path,
        cancel: &Cancel,
        options: InferenceOptions,
        mut benchmark: Option<(&Path, &mut Timings)>,
    ) -> Result<Self, Failure> {
        timed(
            benchmark.as_mut().map(|(_, t)| &mut t.model_verify_us),
            || {
                ensure!(
                    path.metadata()?.len() == BYTE_LENGTH
                        && file_hash(path, cancel, |_, _| {})? == SHA,
                    "Embedded MDX model did not match the published digest"
                );
                cancel.check()
            },
        )
        .map_err(|error| Failure::new(Fault::Model, error))?;
        let profile = benchmark.as_ref().map(|(path, _)| *path);
        timed(
            benchmark.as_mut().map(|(_, t)| &mut t.session_setup_us),
            || Self::build(path, cancel, options, profile),
        )
        .map_err(|error| Failure::new(Fault::Backend, error))
    }

    fn build(
        path: &Path,
        cancel: &Cancel,
        options: InferenceOptions,
        profile: Option<&Path>,
    ) -> Result<Self> {
        init()?;
        let mut builder = options.configure(Session::builder()?)?;
        if let Some(work) = profile {
            builder = builder
                .with_profiling(work.join("ort-execution"))
                .map_err(|error| anyhow!(error.to_string()))?;
        }
        cancel.check()?;
        let session = builder.commit_from_file(path)?;
        cancel.check()?;
        ensure!(
            session.inputs().len() == 1 && session.outputs().len() == 1,
            "Unexpected MDX graph IO"
        );
        let (input, output) = (&session.inputs()[0], &session.outputs()[0]);
        require_shape(input.dtype())?;
        require_shape(output.dtype())?;
        let (input_name, output_name) = (input.name().to_owned(), output.name().to_owned());
        ensure!(
            !input_name.is_empty() && !output_name.is_empty(),
            "Unnamed MDX tensor"
        );
        let input = Tensor::<f32>::new(&Allocator::default(), SHAPE)?;
        let mut binding = session.create_binding()?;
        binding.bind_output(
            &output_name,
            Tensor::<f32>::new(&Allocator::default(), SHAPE)?,
        )?;
        Ok(Self {
            session,
            binding,
            input,
            input_name,
            output_name,
            stft: Stft::new(),
            trace_pending: profile.is_some(),
            execution_profile: None,
        })
    }

    pub(super) fn execution_profile(&self) -> Option<&ExecutionProfile> {
        self.execution_profile.as_ref()
    }

    pub(super) fn process(
        &mut self,
        wave: &[Stereo],
        estimate: &mut [Stereo],
        cancel: &Cancel,
        mut timings: Option<&mut Timings>,
    ) -> Result<()> {
        timed(timings.as_deref_mut().map(|t| &mut t.stft_us), || {
            self.stft
                .pack(wave, self.input.try_extract_tensor_mut::<f32>()?.1, cancel)
        })?;
        let outputs = timed(timings.as_deref_mut().map(|t| &mut t.inference_us), || {
            self.binding.bind_input(&self.input_name, &self.input)?;
            let run = cancel.run_options()?;
            Ok::<_, anyhow::Error>(self.session.run_binding_with_options(&self.binding, &run)?)
        })?;
        cancel.check()?;
        let (shape, tensor) = outputs
            .get(&self.output_name)
            .context("Missing MDX prediction")?
            .try_extract_tensor::<f32>()?;
        ensure!(
            shape.len() == SHAPE.len() && shape.iter().zip(SHAPE).all(|(a, b)| *a == b as i64),
            "Invalid MDX prediction shape: {shape:?}"
        );
        timed(timings.as_deref_mut().map(|t| &mut t.istft_us), || {
            self.stft.reconstruct(tensor, estimate, cancel)
        })?;
        drop(outputs);
        if self.trace_pending {
            self.trace_pending = false;
            self.execution_profile = timed(timings.map(|t| &mut t.trace_read_us), || {
                let filename = self.session.end_profiling().ok()?;
                read_execution_profile(Path::new(&filename)).ok()
            });
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        sync::{mpsc, Arc},
        thread,
        time::Duration,
    };

    #[test]
    #[ignore = "requires the upstream ONNX Runtime 1.24 library in ORT_DYLIB_PATH"]
    fn run_options_actually_terminate_ort() {
        let model_path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx");
        let cancel = Arc::new(Cancel::default());
        let mut model = Model::load(&model_path, &cancel, InferenceOptions::CPU).unwrap();
        model
            .binding
            .bind_input(&model.input_name, &model.input)
            .unwrap();
        let options = cancel.run_options().unwrap();
        let (start, signal) = mpsc::channel();
        let worker_cancel = Arc::clone(&cancel);
        let interrupt = thread::spawn(move || {
            signal.recv().unwrap();
            thread::sleep(Duration::from_millis(20));
            worker_cancel.request();
        });
        start.send(()).unwrap();
        let result = model
            .session
            .run_binding_with_options(&model.binding, &options);
        interrupt.join().unwrap();
        assert!(cancel.cancelled());
        let failure = result
            .expect_err("ORT must stop the active run")
            .to_string()
            .to_lowercase();
        assert!(failure.contains("terminate"), "{failure}");
    }
}

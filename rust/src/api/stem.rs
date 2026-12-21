use std::{
    path::Path,
    thread,
    time::{Duration, Instant},
};

use flutter_rust_bridge::frb;

use crate::{
    frb_generated::StreamSink,
    stems::{self, Fault, Output, Stage, Work},
};

#[frb]
#[derive(Clone, Copy, PartialEq)]
pub enum NativeStemPhase {
    Preparing,
    Separating,
    Encoding,
    BenchmarkSample,
    Finished,
    Error,
}

#[frb]
pub enum NativeStemFault {
    Source,
    Model,
    Backend,
    Decode,
    Inference,
    Encoding,
    Storage,
    Cancelled,
    Busy,
    ForegroundRequired,
}

#[frb]
pub struct NativeStemOutput {
    pub frames: u64,
    pub vocals_sha256: String,
    pub instrumental_sha256: String,
}

#[frb]
pub struct NativeStemEvent {
    pub phase: NativeStemPhase,
    pub done: u64,
    pub total: Option<u64>,
    pub source_sha256: Option<String>,
    pub output: Option<NativeStemOutput>,
    pub fault: Option<NativeStemFault>,
    pub detail: Option<String>,
}

impl NativeStemEvent {
    fn progress(phase: NativeStemPhase, done: u64, total: Option<u64>) -> Self {
        Self {
            phase,
            done,
            total,
            source_sha256: None,
            output: None,
            fault: None,
            detail: None,
        }
    }
    fn complete(output: Option<Output>, hash: Option<String>) -> Self {
        Self {
            output: output.map(|value| NativeStemOutput {
                frames: value.frames,
                vocals_sha256: value.vocals_sha,
                instrumental_sha256: value.instrumental_sha,
            }),
            source_sha256: hash,
            ..Self::progress(NativeStemPhase::Finished, 0, None)
        }
    }
    fn error(fault: NativeStemFault, detail: String) -> Self {
        Self {
            fault: Some(fault),
            detail: Some(detail),
            ..Self::progress(NativeStemPhase::Error, 0, None)
        }
    }
}

#[frb(sync)]
pub fn reserve_stem_job(job_id: String) -> bool {
    stems::begin(job_id)
}

#[frb(sync)]
pub fn stem_job_cancelled(job_id: String) -> bool {
    stems::is_cancelled(&job_id)
}

#[frb]
pub fn cancel_stem_job(job_id: String) {
    stems::cancel(&job_id);
}

#[frb]
pub fn finish_stem_job(job_id: String) {
    stems::finish(&job_id);
}

#[frb]
pub fn release_stem_session() {
    stems::release_idle();
}

#[frb]
pub fn fingerprint_stem_source(
    job_id: String,
    input_path: String,
    sink: StreamSink<NativeStemEvent>,
) {
    spawn(
        job_id,
        sink,
        move |work, progress, _| match stems::fingerprint(
            work,
            Path::new(&input_path),
            |done, total| {
                progress(NativeStemPhase::Preparing, done, Some(total));
            },
        ) {
            Ok(hash) => NativeStemEvent::complete(None, Some(hash)),
            Err(error) => NativeStemEvent::error(NativeStemFault::Source, format!("{error:#}")),
        },
    );
}

#[frb]
pub fn separate_stem_audio(
    job_id: String,
    input_path: String,
    model_path: String,
    workspace: String,
    backend: String,
    threads: u32,
    sink: StreamSink<NativeStemEvent>,
) {
    spawn(job_id, sink, move |work, progress, _| {
        let options = match stems::InferenceOptions::new(&backend, threads) {
            Ok(options) => options,
            Err(error) => {
                return NativeStemEvent::error(NativeStemFault::Backend, error.to_string())
            }
        };
        match stems::run(
            work,
            Path::new(&input_path),
            Path::new(&model_path),
            Path::new(&workspace),
            options,
            |phase, done, total| progress(phase.into(), done, total),
        ) {
            Ok(output) => NativeStemEvent::complete(Some(output), None),
            Err(failure) => failure.into(),
        }
    });
}

#[frb]
pub fn benchmark_stem_audio(
    job_id: String,
    input_path: String,
    model_path: String,
    workspace: String,
    backend: String,
    threads: u32,
    passes: u32,
    sink: StreamSink<NativeStemEvent>,
) {
    spawn(job_id, sink, move |work, progress, sink| {
        let options = match stems::BenchmarkOptions::new(&backend, threads, passes) {
            Ok(options) => options,
            Err(error) => {
                return NativeStemEvent::error(NativeStemFault::Backend, error.to_string())
            }
        };
        match stems::run_benchmark(
            work,
            Path::new(&input_path),
            Path::new(&model_path),
            Path::new(&workspace),
            options,
            |phase, done, total| progress(phase.into(), done, total),
            |sample| {
                serde_json::to_string(&sample).is_ok_and(|json| {
                    sink.add(NativeStemEvent {
                        detail: Some(json),
                        ..NativeStemEvent::progress(NativeStemPhase::BenchmarkSample, 0, None)
                    })
                    .is_ok()
                })
            },
        ) {
            Ok(()) => NativeStemEvent::complete(None, None),
            Err(failure) => failure.into(),
        }
    });
}

impl From<Stage> for NativeStemPhase {
    fn from(stage: Stage) -> Self {
        match stage {
            Stage::Separating => Self::Separating,
            Stage::Encoding => Self::Encoding,
        }
    }
}

impl From<stems::Failure> for NativeStemEvent {
    fn from(failure: stems::Failure) -> Self {
        Self::error(
            match failure.kind {
                Fault::Model => NativeStemFault::Model,
                Fault::Backend => NativeStemFault::Backend,
                Fault::Decode => NativeStemFault::Decode,
                Fault::Inference => NativeStemFault::Inference,
                Fault::Encoding => NativeStemFault::Encoding,
                Fault::Storage => NativeStemFault::Storage,
            },
            format!("{:#}", failure.error),
        )
    }
}

fn spawn(
    job_id: String,
    sink: StreamSink<NativeStemEvent>,
    process: impl FnOnce(
            &Work,
            &mut dyn FnMut(NativeStemPhase, u64, Option<u64>),
            &StreamSink<NativeStemEvent>,
        ) -> NativeStemEvent
        + Send
        + 'static,
) {
    let work = match stems::operation(job_id) {
        Ok(work) => work,
        Err(error) => {
            let _ = sink.add(NativeStemEvent::error(
                NativeStemFault::Busy,
                error.to_string(),
            ));
            return;
        }
    };
    let sink = std::sync::Arc::new(sink);
    let failure_sink = std::sync::Arc::clone(&sink);
    let thread = thread::Builder::new()
        .name("bloomee-stem-worker".into())
        .spawn(move || {
            #[cfg(target_os = "windows")]
            stems::prepare_worker();
            let mut last: Option<(NativeStemPhase, Instant)> = None;
            let interruption = || {
                if work.cancelled() {
                    Some(NativeStemEvent::error(
                        NativeStemFault::Cancelled,
                        "Separation cancelled".into(),
                    ))
                } else if work.foreground_lost() {
                    Some(NativeStemEvent::error(
                        NativeStemFault::ForegroundRequired,
                        "Separation requires foreground".into(),
                    ))
                } else {
                    None
                }
            };
            let terminal = interruption().unwrap_or_else(|| {
                let result = process(
                    &work,
                    &mut |phase, done, total| {
                        if last.is_none_or(|(before, at)| {
                            before != phase || at.elapsed() >= Duration::from_millis(150)
                        }) || total == Some(done)
                        {
                            last = Some((phase, Instant::now()));
                            if sink
                                .add(NativeStemEvent::progress(phase, done, total))
                                .is_err()
                            {
                                work.abort();
                            }
                        }
                    },
                    &sink,
                );
                interruption().unwrap_or(result)
            });
            drop(work); // A client may immediately issue the next operation.
            let _ = sink.add(terminal);
        });
    if let Err(error) = thread {
        let _ = failure_sink.add(NativeStemEvent::error(
            NativeStemFault::Busy,
            error.to_string(),
        ));
    }
}

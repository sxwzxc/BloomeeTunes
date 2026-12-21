mod affinity;
mod audio;
mod benchmark;
mod flac;
mod inference;
mod inference_options;
mod pipeline;
mod spectral;
mod worker;
#[cfg(target_os = "windows")]
mod windows;

#[cfg(target_os = "windows")]
pub(crate) use windows::prepare_worker;

use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};

use ort::session::RunOptions;

pub(crate) use benchmark::{run_benchmark, BenchmarkOptions};
pub(crate) use inference_options::InferenceOptions;
pub(crate) use pipeline::{Failure, Fault, Output, Stage};
pub(crate) use worker::{
    begin, cancel, fingerprint, finish, is_cancelled, operation, release_idle, run, Work,
};

pub(super) const RATE: usize = 44_100;
type Stereo = [f32; 2];

#[derive(Default)]
struct Cancel {
    flag: AtomicBool,
    foreground_lost: AtomicBool,
    run: Mutex<Option<Arc<RunOptions>>>,
}

impl Cancel {
    fn check(&self) -> anyhow::Result<()> {
        anyhow::ensure!(!self.cancelled(), "Separation cancelled");
        anyhow::ensure!(!self.foreground_lost(), "Separation requires foreground");
        Ok(())
    }

    fn cancelled(&self) -> bool {
        self.flag.load(Ordering::Acquire)
    }

    fn request(&self) {
        self.flag.store(true, Ordering::Release);
        self.terminate_run();
    }

    fn terminate_run(&self) {
        if let Some(run) = self.run.lock().unwrap().as_ref() {
            let _ = run.terminate();
        }
    }

    fn foreground_lost(&self) -> bool {
        self.foreground_lost.load(Ordering::Acquire)
    }

    #[cfg(any(target_os = "ios", test))]
    fn interrupt_for_background(&self) {
        self.foreground_lost.store(true, Ordering::Release);
        self.terminate_run();
    }

    fn clear_run(&self) {
        // Interruption lasts for the reservation, even between native operations.
        *self.run.lock().unwrap() = None;
    }

    fn run_options(&self) -> anyhow::Result<Arc<RunOptions>> {
        let mut slot = self.run.lock().unwrap();
        self.check()?;
        if let Some(run) = &*slot {
            return Ok(Arc::clone(run));
        }
        let run = Arc::new(RunOptions::new()?);
        *slot = Some(Arc::clone(&run));
        Ok(run)
    }
}

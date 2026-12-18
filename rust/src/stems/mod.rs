mod affinity;
mod audio;
mod benchmark;
mod bmff;
mod flac;
mod inference;
mod pipeline;
mod spectral;
mod worker;

use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};

use ort::session::RunOptions;

pub(crate) use benchmark::{run_benchmark, BenchmarkOptions};
pub(crate) use pipeline::{Failure, Fault, Output, Stage};
pub(crate) use worker::{
    begin, cancel, fingerprint, finish, is_cancelled, operation, release_idle, run, Work,
};

pub(super) const RATE: usize = 44_100;
const DEFAULT_CPU_THREADS: usize = 2;
type Stereo = [f32; 2];

#[derive(Default)]
struct Cancel {
    flag: AtomicBool,
    run: Mutex<Option<Arc<RunOptions>>>,
}

impl Cancel {
    fn check(&self) -> anyhow::Result<()> {
        anyhow::ensure!(!self.cancelled(), "Separation cancelled");
        Ok(())
    }

    fn cancelled(&self) -> bool {
        self.flag.load(Ordering::Acquire)
    }

    fn request(&self) {
        self.flag.store(true, Ordering::Release);
        if let Some(run) = self.run.lock().unwrap().as_ref() {
            let _ = run.terminate();
        }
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

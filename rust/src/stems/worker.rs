use std::{
    ffi::{c_char, CStr},
    path::Path,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
};

use anyhow::{ensure, Context, Result};

use super::{
    inference::{file_hash, Model},
    pipeline, Cancel, Failure, Output, Stage,
};

static JOB: Mutex<Option<Reservation>> = Mutex::new(None);
static SESSION: Mutex<CachedSession> = Mutex::new(CachedSession {
    model: None,
    #[cfg(target_os = "android")]
    cpus: None,
});
static RELEASE: AtomicBool = AtomicBool::new(false);

struct CachedSession {
    model: Option<Model>,
    #[cfg(target_os = "android")]
    cpus: Option<Vec<usize>>,
}

struct Reservation {
    id: String,
    token: Arc<Cancel>,
    busy: bool,
    finishing: bool,
}

pub(crate) fn begin(id: String) -> bool {
    if id.len() != 32
        || !id
            .bytes()
            .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
    {
        return false;
    }
    let mut slot = JOB.lock().unwrap();
    if slot.is_some() {
        return false;
    }
    *slot = Some(Reservation {
        id,
        token: Arc::new(Cancel::default()),
        busy: false,
        finishing: false,
    });
    true
}

pub(crate) fn cancel(id: &str) {
    let token = JOB
        .lock()
        .unwrap()
        .as_ref()
        .filter(|job| job.id == id)
        .map(|job| Arc::clone(&job.token));
    if let Some(token) = token {
        token.request();
    }
}

pub(crate) fn is_cancelled(id: &str) -> bool {
    JOB.lock()
        .unwrap()
        .as_ref()
        .filter(|job| job.id == id)
        .is_none_or(|job| job.token.cancelled())
}

pub(crate) fn finish(id: &str) {
    let mut slot = JOB.lock().unwrap();
    if let Some(job) = slot.as_mut().filter(|job| job.id == id) {
        if job.busy {
            job.finishing = true;
            job.token.request();
        } else {
            *slot = None;
        }
    }
}

pub(crate) struct Work {
    id: String,
    token: Arc<Cancel>,
}

impl Work {
    pub(super) fn token(&self) -> &Cancel {
        &self.token
    }

    pub(crate) fn cancelled(&self) -> bool {
        self.token.cancelled()
    }
    pub(crate) fn abort(&self) {
        self.token.request();
    }
}

pub(crate) fn operation(id: String) -> Result<Work> {
    let mut slot = JOB.lock().unwrap();
    let job = slot
        .as_mut()
        .filter(|job| job.id == id)
        .context("Unknown separation job")?;
    ensure!(
        !job.busy && !job.finishing,
        "Separation worker already running"
    );
    job.busy = true;
    Ok(Work {
        id,
        token: Arc::clone(&job.token),
    })
}

impl Drop for Work {
    fn drop(&mut self) {
        let mut slot = JOB.lock().unwrap();
        if let Some(job) = slot.as_mut().filter(|job| job.id == self.id) {
            if job.finishing {
                *slot = None;
            } else {
                job.busy = false;
            }
        }
    }
}

pub(crate) fn fingerprint(
    work: &Work,
    path: &Path,
    progress: impl FnMut(u64, u64),
) -> Result<String> {
    lower_priority();
    file_hash(path, &work.token, progress)
}

pub(crate) fn run(
    work: &Work,
    source: &Path,
    model: &Path,
    dir: &Path,
    progress: impl FnMut(Stage, u64, Option<u64>),
) -> std::result::Result<Output, Failure> {
    lower_priority();
    let result = {
        let mut session = SESSION.lock().unwrap();
        #[cfg(target_os = "android")]
        {
            let affinity = super::affinity::apply(super::DEFAULT_CPU_THREADS);
            // A reused pool still has the mask it inherited on creation.
            if affinity.applied_cpus != session.cpus {
                session.model = None;
                session.cpus = affinity.applied_cpus;
            }
        }
        pipeline::separate(
            source,
            model,
            dir,
            &mut session.model,
            &work.token,
            progress,
            None,
        )
    };
    if RELEASE.load(Ordering::Acquire) {
        release_idle();
    }
    result
}

pub(crate) fn release_idle() {
    RELEASE.store(true, Ordering::Release);
    if let Ok(mut session) = SESSION.try_lock() {
        RELEASE.store(false, Ordering::Release);
        session.model = None;
    }
}

pub(super) fn lower_priority() {
    #[cfg(target_os = "android")]
    unsafe {
        libc::setpriority(libc::PRIO_PROCESS, 0, 8);
    }
    #[cfg(target_os = "ios")]
    unsafe {
        extern "C" {
            fn pthread_set_qos_class_self_np(class: u32, relative_priority: i32) -> i32;
        }
        const QOS_CLASS_UTILITY: u32 = 0x11;
        pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    }
}

/// Called by the iOS background task expiration handler even if Dart is suspended.
#[no_mangle]
pub unsafe extern "C" fn bloomee_stem_interrupt_job(id: *const c_char) {
    if !id.is_null() {
        if let Ok(id) = CStr::from_ptr(id).to_str() {
            cancel(id);
        }
    }
}

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_ls_bloomee_musicplayer_StemProcessingService_nativeInterrupt(
    mut env: jni::JNIEnv,
    _class: jni::objects::JClass,
    id: jni::objects::JString,
) {
    let id: String = match env.get_string(&id) {
        Ok(value) => value.into(),
        Err(_) => return,
    };
    cancel(&id);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn registration_keeps_cancelled_worker_exclusive_until_it_exits() {
        let a = "a".repeat(32);
        let b = "b".repeat(32);
        assert!(begin(a.clone()));
        let work = operation(a.clone()).unwrap();
        assert!(operation(a.clone()).is_err());
        finish(&a);
        assert!(work.cancelled());
        assert!(!begin(b.clone()));
        drop(work);
        assert!(begin(b.clone()));
        assert!(!is_cancelled(&b));
        finish(&b);
    }
}

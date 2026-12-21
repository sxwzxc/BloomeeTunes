//! Windows-only native dependencies. The player itself must remain loadable
//! when the optional inference runtime or its graphics dependencies are absent.
use std::{
    ffi::{c_char, c_void, CStr},
    os::windows::ffi::OsStrExt,
    path::{Path, PathBuf},
    ptr,
};

use anyhow::{ensure, Context, Result};
use once_cell::sync::OnceCell;

#[link(name = "kernel32")]
extern "system" {
    fn LoadLibraryExW(path: *const u16, file: *mut c_void, flags: u32) -> *mut c_void;
    fn GetProcAddress(module: *mut c_void, name: *const c_char) -> *const c_void;
    fn FreeLibrary(module: *mut c_void) -> i32;
    fn GetCurrentThread() -> *mut c_void;
    fn SetThreadPriority(thread: *mut c_void, priority: i32) -> i32;
    fn SetThreadExecutionState(state: u32) -> u32;
}

struct Library(*mut c_void);

impl Library {
    fn open(path: &Path) -> Result<Self> {
        const SEARCH_DLL_LOAD_DIR: u32 = 0x100;
        const SEARCH_SYSTEM32: u32 = 0x800;
        ensure!(path.is_absolute() && path.is_file(), "Missing runtime library");
        let path: Vec<_> = path.as_os_str().encode_wide().chain([0]).collect();
        // Restrict transitive dependencies too. Never search the media folder,
        // current working directory or PATH for an inference DLL.
        let module = unsafe {
            LoadLibraryExW(
                path.as_ptr(),
                ptr::null_mut(),
                SEARCH_DLL_LOAD_DIR | SEARCH_SYSTEM32,
            )
        };
        if module.is_null() {
            return Err(std::io::Error::last_os_error().into());
        }
        Ok(Self(module))
    }
}

impl Drop for Library {
    fn drop(&mut self) {
        // Each successful LoadLibraryExW owns one reference.
        unsafe { FreeLibrary(self.0) };
    }
}

pub(super) struct Runtime {
    pub(super) directml_loaded: bool,
}

fn library_path() -> Result<PathBuf> {
    let executable = std::env::current_exe()?;
    let packaged = executable
        .parent()
        .context("Missing application directory")?
        .join("onnxruntime.dll");
    if packaged.is_file() {
        return Ok(packaged);
    }
    std::env::var_os("ORT_DYLIB_PATH")
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
        .context("No packaged ONNX Runtime or absolute ORT_DYLIB_PATH")
}

pub(super) fn runtime() -> Result<&'static Runtime> {
    static RUNTIME: OnceCell<Runtime> = OnceCell::new();
    RUNTIME.get_or_try_init(|| {
        let path = library_path()?;
        // Some ORT builds delay-load DirectML. A CPU-only developer build
        // doesn't require it and must not advertise a GPU from a system DLL.
        let directml = Library::open(&path.with_file_name("DirectML.dll")).ok();
        let library = Library::open(&path).context("Could not load ONNX Runtime")?;
        // ort 2.0-rc.12 constructs ort::Error through the global API, even on
        // some loader failures. Validate the entry point and version *before*
        // invoking ort, rather than falling through to its infallible loader.
        let entry = unsafe { GetProcAddress(library.0, c"OrtGetApiBase".as_ptr()) };
        ensure!(!entry.is_null(), "Missing OrtGetApiBase");
        // SAFETY: OrtGetApiBase uses the Windows system ABI. The module stays
        // loaded for the entire lifetime of the C API and its function table.
        let (version, api) = unsafe {
            let get_base: unsafe extern "system" fn() -> *const ort::sys::OrtApiBase =
                std::mem::transmute(entry);
            let base = get_base().as_ref().context("Missing ONNX Runtime C API")?;
            let version = (base.GetVersionString)();
            ensure!(!version.is_null(), "Missing ONNX Runtime version");
            let version = CStr::from_ptr(version).to_str()?.to_owned();
            let api = (base.GetApi)(ort::sys::ORT_API_VERSION)
                .as_ref()
                .context("Incompatible ONNX Runtime C API")?;
            (version, api)
        };
        ensure!(ort::set_api(api.clone()), "Another ONNX Runtime is active");
        let directml_loaded = directml.is_some();
        // ort::set_api keeps the table for the life of this process. Balance
        // loads on every error path, but never unload a live function pointer.
        std::mem::forget(library);
        std::mem::forget(directml);
        tracing::debug!(%version, directml_loaded, "Loaded Windows inference runtime");
        Ok(Runtime { directml_loaded })
    })
}

#[no_mangle]
pub extern "C" fn bloomee_windows_stem_capabilities() -> u32 {
    use ort::ep::ExecutionProvider;

    if super::inference::init().is_err() {
        return 0;
    }
    let dml = runtime().is_ok_and(|runtime| runtime.directml_loaded)
        && ort::ep::DirectML::default().is_available().unwrap_or(false);
    1 | (u32::from(dml) << 1)
}

pub(crate) fn prepare_worker() {
    const BELOW_NORMAL: i32 = -1;
    const CONTINUOUS: u32 = 0x8000_0000;
    const SYSTEM_REQUIRED: u32 = 1;
    // The FRB adapter spawns a dedicated OS thread for each operation. Both
    // requests expire on thread exit (including errors/cancellation); neither
    // affects the player, keeps the display lit nor prevents explicit sleep.
    unsafe {
        SetThreadPriority(GetCurrentThread(), BELOW_NORMAL);
        SetThreadExecutionState(CONTINUOUS | SYSTEM_REQUIRED);
    }
}

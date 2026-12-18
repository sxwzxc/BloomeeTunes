use std::path::Path;

fn build_catalog() {
    let root = Path::new("native/catalog");
    let daisy = root.join("vendor/daisysp");
    let mut cpp = cc::Build::new();
    cpp.cpp(true)
        .std("c++17")
        .warnings(false)
        .flag_if_supported("/utf-8")
        .flag_if_supported("/EHsc")
        .include(root)
        .include(&daisy)
        .include(daisy.join("Utility"))
        .files([root.join("rack.cpp"), root.join("daisy.cpp")]);
    for bucket in 0..32 {
        cpp.file(root.join(format!("vendor/airwindows/bank_{bucket:02}.cpp")));
    }
    for source in [
        "Control/phasor",
        "Dynamics/crossfade",
        "Dynamics/limiter",
        "Effects/autowah",
        "Effects/chorus",
        "Effects/decimator",
        "Effects/flanger",
        "Effects/overdrive",
        "Effects/phaser",
        "Effects/sampleratereducer",
        "Effects/tremolo",
        "Effects/wavefolder",
        "Filters/ladder",
        "Filters/soap",
        "Filters/svf",
        "PhysicalModeling/KarplusString",
        "PhysicalModeling/resonator",
        "Sampling/granularplayer",
        "Synthesis/oscillator",
        "Utility/dcblock",
    ] {
        cpp.file(daisy.join(format!("{source}.cpp")));
    }
    // The Android archive is linked into libmpv with the NDK's static C++ runtime.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        cpp.cpp_link_stdlib(None);
    }
    cpp.compile("bloomee_catalog");
}

fn main() {
    println!("cargo:rerun-if-changed=native/catalog");
    build_catalog();
    println!("cargo:rerun-if-changed=native/james_reverb.c");
    println!("cargo:rerun-if-changed=native/james_reverb_state.h");
    cc::Build::new()
        .file("native/james_reverb.c")
        .flag_if_supported("-std=c99")
        .compile("bloomee_james_reverb");
    if std::env::var("CARGO_CFG_TARGET_FAMILY").as_deref() == Ok("unix") {
        println!("cargo:rustc-link-lib=m");
    }
}

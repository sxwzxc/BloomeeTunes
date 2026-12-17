fn main() {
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

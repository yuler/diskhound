fn main() {
    println!("cargo:rerun-if-env-changed=DISKHOUND_VERSION");
    println!("cargo:rerun-if-env-changed=DISKHOUND_BUILD_VERSION");
    let version = std::env::var("DISKHOUND_VERSION")
        .ok()
        .filter(|v| !v.trim().is_empty())
        .or_else(|| {
            std::env::var("DISKHOUND_BUILD_VERSION")
                .ok()
                .filter(|v| !v.trim().is_empty())
        })
        .unwrap_or_else(|| env!("CARGO_PKG_VERSION").to_string());
    println!("cargo:rustc-env=DISKHOUND_BUILD_VERSION={version}");
}

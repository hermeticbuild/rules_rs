use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    let cwd = env::current_dir().unwrap();
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    assert_eq!(cwd.canonicalize().unwrap(), manifest.canonicalize().unwrap());
    assert_eq!(env::var("CARGO_PKG_LICENSE_FILE").unwrap(), "../LICENSE");
    let license = fs::read_to_string("../LICENSE").unwrap();
    let readme = fs::read_to_string(env::var("CARGO_PKG_README").unwrap()).unwrap();
    assert_eq!(license.trim(), "autoprobe license");
    assert_eq!(readme.trim(), "autoprobe readme");
    let stamp_path = PathBuf::from(env::var_os("PROBE_STAMP").unwrap());
    let stamp = fs::read_to_string(&stamp_path).unwrap();
    if stamp.trim() == "mixed-input-root-stamp" {
        assert!(cwd.ends_with(PathBuf::from("_bs.crf").join("m").join("native_backend")), "cwd={cwd:?}");
    } else {
        assert_eq!(stamp.trim(), "upstream-stamp");
        assert!(cwd.ends_with(PathBuf::from("m").join("probe/crates/transports/transport_adapter/codegen/backends/windows/metadata/native_helpers/native_backend")));
    }
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let obj = out.join("probe.obj");
    let cc = env::var_os("PROBE_CL").unwrap();
    let rc = Command::new(&cc).args(["/nologo", "/c", "/TC", "probe.c"])
        .arg(format!("/Fo{}", obj.display())).status().unwrap();
    assert!(rc.success());
    let bytes = fs::read(obj).unwrap();
    assert_eq!(&bytes[..2], &[0x64, 0x86]);
    let report = format!("cwd={} cwd_utf16={} license={} readme={} stamp={} execpath={} compiler={} AMD64_COFF_bytes={}",
        cwd.display(), cwd.as_os_str().to_string_lossy().encode_utf16().count(), license.trim(), readme.trim(),
        stamp.trim(), stamp_path.display(), PathBuf::from(cc).display(), bytes.len());
    println!("cargo:warning={report}");
    fs::write(out.join("layout.txt"), report).unwrap();
    println!("cargo:rustc-env=INHERITED_LICENSE={}", license.trim());
    println!("cargo:rustc-env=README_IS_FILE=true");
}

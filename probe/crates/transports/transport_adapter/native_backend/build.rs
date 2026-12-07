use std::{env, fs, io, path::PathBuf, process::Command};

fn main() {
    assert!(cfg!(all(windows, target_arch = "x86_64")), "native Windows x64 required");
    let layout = env::var("PROBE_LAYOUT").unwrap();
    let cwd = env::current_dir().unwrap();
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    assert_eq!(fs::canonicalize(&cwd).unwrap(), fs::canonicalize(&manifest).unwrap());
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let cc = env::var_os("PROBE_CL").unwrap();
    let object = out.join("probe.obj");
    let status = Command::new(&cc).args(["/nologo", "/c", "/TC", "probe.c"])
        .arg(format!("/Fo{}", object.display())).status().unwrap();
    assert!(status.success(), "cl.exe failed: {status}");
    let bytes = fs::read(&object).unwrap();
    assert_eq!(&bytes[..2], &[0x64, 0x86], "expected an AMD64 COFF object");
    let license = match fs::read_to_string("../LICENSE") {
        Ok(value) => { assert_eq!(value.trim(), "windows-layout-probe-license"); "read" }
        Err(err) if err.kind() == io::ErrorKind::NotFound => "missing",
        Err(err) => panic!("license read failed: {err}"),
    };
    let report = format!("layout={layout} cwd={} cwd_utf16={} compiler={} object_bytes={} parent_license={license}",
        cwd.display(), cwd.as_os_str().to_string_lossy().encode_utf16().count(), PathBuf::from(cc).display(), bytes.len());
    println!("cargo:warning={report}");
    fs::write(out.join("layout.txt"), &report).unwrap();
    assert_eq!(license, if layout == "workspace" { "read" } else { "missing" }, "{report}");
}

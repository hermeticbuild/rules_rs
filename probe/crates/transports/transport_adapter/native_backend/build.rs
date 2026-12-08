use std::{env, fs, io, path::PathBuf, process::Command};

fn main() {
    assert!(cfg!(all(windows, target_arch = "x86_64")), "native Windows x64 required");
    let layout = env::var("PROBE_LAYOUT").unwrap();
    let cwd = env::current_dir().unwrap();
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    assert_eq!(fs::canonicalize(&cwd).unwrap(), fs::canonicalize(&manifest).unwrap());
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let stamp = PathBuf::from(env::var_os("PROBE_STAMP").unwrap());
    assert_eq!(fs::read_to_string(&stamp).unwrap().trim(), "mixed-input-root-stamp");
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
    let length = cwd.as_os_str().to_string_lossy().encode_utf16().count();
    let report = format!("layout={layout} cwd={} cwd_utf16={length} compiler={} object_bytes={} coff=AMD64 parent_license={license} execpath_stamp=read stamp_path={}",
        cwd.display(), PathBuf::from(cc).display(), bytes.len(), stamp.display());
    println!("cargo:warning={report}");
    fs::write(out.join("layout.txt"), &report).unwrap();
    match layout.as_str() {
        "compact" => { assert_eq!(license, "missing"); assert_eq!(length, 173); }
        "scoped" => { assert_eq!(license, "read"); assert_eq!(length, 188); }
        "wide" => { assert_eq!(license, "read"); assert_eq!(length, 279); }
        _ => panic!("unexpected layout: {layout}"),
    }
}

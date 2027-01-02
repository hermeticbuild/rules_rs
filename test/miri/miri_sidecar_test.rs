// Reads a generated file beside this source, as a runfiles tree lays it out.
#[test]
fn reads_sidecar() {
    let path = std::path::Path::new(file!()).with_file_name("sidecar.txt");
    let value = std::fs::read_to_string(&path).expect("read sidecar.txt");
    assert_eq!(value.trim(), "sidecar");
}

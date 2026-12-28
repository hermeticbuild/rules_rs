#[cfg(not(miri))]
compile_error!("miri_build_script_test must run with cfg(miri)");

#[test]
fn uses_build_script_output() {
    assert_eq!(miri_out_dir_dep::value_from_build_script() + 2, 42);
}

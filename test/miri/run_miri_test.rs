//! Runs the Miri test whose rlocation path is in MIRI_TEST, as test data.
//!
//! With MIRI_DECOY set to a short path, the Miri test runs from a working
//! directory that holds a failing test at that path, as a caller's data might.

use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::{self, Command};

use runfiles::Runfiles;

fn main() {
    let path = env::var("MIRI_TEST").expect("MIRI_TEST");
    // Bazel shell-quotes an expanded path that has a space.
    let path = path
        .strip_prefix('\'')
        .and_then(|path| path.strip_suffix('\''))
        .unwrap_or(&path);
    let runfiles = Runfiles::create().expect("failed to find runfiles");
    let test = runfiles::rlocation!(runfiles, path)
        .unwrap_or_else(|| panic!("failed to find {path} in runfiles"));
    let mut command = Command::new(&test);
    // The Miri test must not rely on the workspace of its caller.
    command.env("TEST_WORKSPACE", "observer");
    if let Ok(decoy) = env::var("MIRI_DECOY") {
        let work = PathBuf::from(env::var_os("TEST_TMPDIR").expect("TEST_TMPDIR")).join("work");
        let decoy = work.join(decoy);
        fs::create_dir_all(decoy.parent().unwrap()).unwrap();
        fs::write(
            &decoy,
            "#[test]\nfn decoy() {\n    panic!(\"ran the decoy\");\n}\n",
        )
        .unwrap();
        command.current_dir(work);
    }
    let status = command
        .status()
        .unwrap_or_else(|err| panic!("failed to run {}: {err}", test.display()));
    process::exit(status.code().unwrap_or(1));
}

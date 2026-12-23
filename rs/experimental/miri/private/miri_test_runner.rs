use std::collections::HashSet;
use std::env;
use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::{self, Command};

use runfiles::Runfiles;

fn args_file() -> Result<PathBuf, String> {
    let args = env::args_os().skip(1).collect::<Vec<_>>();
    match args.as_slice() {
        [args_file] => Ok(PathBuf::from(args_file)),
        _ => Err("usage: miri_test_runner <args-file>".to_owned()),
    }
}

/// Resolves the lines of the arguments file that miri_test.bzl writes: "=" and
/// a literal argument, or a kind ("f" for a runfile, "d" for the directory that
/// contains it), a prefix, a tab and the runfile's rlocation path.
fn load_args(args_file: &Path) -> Result<Vec<OsString>, String> {
    let content = fs::read_to_string(args_file)
        .map_err(|err| format!("failed to read {}: {err}", args_file.display()))?;
    let runfiles = Runfiles::create().map_err(|err| format!("failed to find runfiles: {err}"))?;
    let mut directories = HashSet::new();
    let mut args = Vec::new();
    for line in content.lines() {
        let mut chars = line.chars();
        let kind = chars.next();
        let rest = chars.as_str();
        let arg = match kind {
            Some('=') => OsString::from(rest),
            Some(kind @ ('f' | 'd')) => {
                let (prefix, rlocation_path) = rest
                    .split_once('\t')
                    .ok_or_else(|| format!("malformed argument line: {line}"))?;
                let mut path = runfiles
                    .rlocation(rlocation_path)
                    .filter(|path| path.exists())
                    .ok_or_else(|| format!("failed to find {rlocation_path} in runfiles"))?;
                if kind == 'd' && !path.pop() {
                    return Err(format!("{} has no parent directory", path.display()));
                }
                let mut arg = OsString::from(prefix);
                arg.push(path);
                if kind == 'd' && !directories.insert(arg.clone()) {
                    continue;
                }
                arg
            }
            _ => return Err(format!("malformed argument line: {line}")),
        };
        args.push(arg);
    }
    Ok(args)
}

fn run() -> Result<i32, String> {
    let mut args = load_args(&args_file()?)?.into_iter();
    let miri = args
        .next()
        .ok_or_else(|| "missing miri path in args file".to_owned())?;

    let mut command = Command::new(miri);
    command.args(args);

    let status = command
        .status()
        .map_err(|err| format!("failed to run Miri: {err}"))?;
    Ok(status.code().unwrap_or(1))
}

fn main() {
    match run() {
        Ok(code) => process::exit(code),
        Err(err) => {
            eprintln!("{err}");
            process::exit(1);
        }
    }
}

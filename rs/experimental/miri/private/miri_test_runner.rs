//! Runs Miri with the arguments that miri_test.bzl writes, with or without a
//! runfiles tree.

use std::collections::{HashMap, HashSet};
use std::env;
use std::ffi::OsString;
use std::fs::{self, OpenOptions};
use std::io::{self, Write as _};
use std::path::{Path, PathBuf};
use std::process::{self, Command};

/// Parses a runfiles manifest into rlocation paths and their targets, undoing
/// Bazel's escaping of lines that start with a space. A line that isn't UTF-8
/// is skipped, so that a lookup of its name fails instead of finding another.
fn parse_manifest(content: &[u8]) -> HashMap<String, String> {
    fn unescape(s: &str, space: bool) -> String {
        let mut out = String::with_capacity(s.len());
        let mut chars = s.chars();
        while let Some(c) = chars.next() {
            if c != '\\' {
                out.push(c);
                continue;
            }
            match chars.next() {
                Some('s') if space => out.push(' '),
                Some('n') => out.push('\n'),
                Some('b') => out.push('\\'),
                Some(other) => {
                    out.push('\\');
                    out.push(other);
                }
                None => out.push('\\'),
            }
        }
        out
    }

    let mut manifest = HashMap::new();
    for line in content.split(|&byte| byte == b'\n') {
        let Ok(line) = std::str::from_utf8(line) else {
            continue;
        };
        // Bazel ends each line with LF alone; elsewhere a CR can end a name.
        #[cfg(windows)]
        let line = line.strip_suffix('\r').unwrap_or(line);
        let (escaped, line) = match line.strip_prefix(' ') {
            Some(line) => (true, line),
            None => (false, line),
        };
        let Some((key, value)) = line.split_once(' ') else {
            continue;
        };
        let (key, value) = if escaped {
            (unescape(key, true), unescape(value, false))
        } else {
            (key.to_owned(), value.to_owned())
        };
        manifest.insert(key, value);
    }
    manifest
}

/// The rlocation path of the runfile at `short_path`.
fn rlocation_path(workspace: &str, short_path: &str) -> String {
    match short_path.strip_prefix("../") {
        Some(path) => path.to_owned(),
        None => format!("{workspace}/{short_path}"),
    }
}

/// Looks up the runfile at `rlocation_path` in a manifest: its own entry, or
/// that of its nearest listed ancestor directory with the rest of the path
/// appended, since Bazel omits the files under a directory it lists.
fn lookup(
    manifest: &HashMap<String, String>,
    rlocation_path: &str,
) -> Result<Option<PathBuf>, String> {
    let mut key = rlocation_path;
    loop {
        match manifest.get(key) {
            Some(value) if !value.is_empty() => {
                // A relative target, which `declare_symlink` can make, is
                // relative to the link. Opening it elsewhere would change which
                // files sit beside it, such as a crate's modules.
                if !Path::new(value).is_absolute() {
                    return Err(format!(
                        "{key} links to the relative path {value}, which only a runfiles tree resolves"
                    ));
                }
                return Ok(Some(match rlocation_path[key.len()..].strip_prefix('/') {
                    Some(rest) => Path::new(value).join(rest),
                    None => PathBuf::from(value),
                }));
            }
            _ => match key.rfind('/') {
                Some(index) => key = &rlocation_path[..index],
                None => return Ok(None),
            },
        }
    }
}

/// How short paths resolve, decided once per run.
enum Runfiles {
    /// The arguments file is in the working directory, as when Bazel runs
    /// the test in its runfiles tree: short paths work as they are.
    WorkingDirectory,
    /// A runfiles manifest, used for every path.
    Manifest(HashMap<String, String>),
    /// A runfiles tree, used for every path.
    Directory(PathBuf),
}

impl Runfiles {
    /// When the arguments file is in the working directory, resolves every
    /// short path there, as the runner always did. Otherwise uses the manifest,
    /// else the tree, that the launcher found.
    fn from_env(args_file: &str) -> Result<Self, String> {
        fn var(name: &str) -> Option<PathBuf> {
            env::var_os(name)
                .filter(|value| !value.is_empty())
                .map(PathBuf::from)
        }

        if Path::new(args_file).is_file() {
            Ok(Self::WorkingDirectory)
        } else if let Some(file) = var("RUNFILES_MANIFEST_FILE") {
            let content = fs::read(&file)
                .map_err(|err| format!("failed to read {}: {err}", file.display()))?;
            Ok(Self::Manifest(parse_manifest(&content)))
        } else if let Some(dir) = var("RUNFILES_DIR") {
            Ok(Self::Directory(dir))
        } else {
            Err("found neither a runfiles manifest nor a runfiles directory".to_owned())
        }
    }

    fn resolve(&self, workspace: &str, short_path: &str) -> Result<PathBuf, String> {
        let rlocation_path = rlocation_path(workspace, short_path);
        match self {
            Self::WorkingDirectory => Ok(PathBuf::from(short_path)),
            Self::Manifest(manifest) => lookup(manifest, &rlocation_path)
                .map_err(|err| format!("failed to find {short_path} in runfiles: {err}"))?
                .ok_or_else(|| format!("failed to find {short_path} in runfiles")),
            Self::Directory(dir) => Ok(dir.join(rlocation_path)),
        }
    }
}

/// A file that is removed when this is dropped.
struct TempFile(PathBuf);

impl Drop for TempFile {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// Writes `content` to a new file in `directory`, never to one that exists,
/// as runners that share a temporary directory can share a process ID.
fn write_argfile(directory: &Path, content: &str) -> Result<TempFile, String> {
    for attempt in 0u32.. {
        let path = directory.join(format!("miri_args.{}.{attempt}", process::id()));
        match OpenOptions::new().write(true).create_new(true).open(&path) {
            Ok(mut file) => {
                let argfile = TempFile(path);
                file.write_all(content.as_bytes())
                    .map_err(|err| format!("failed to write {}: {err}", argfile.0.display()))?;
                return Ok(argfile);
            }
            Err(err) if err.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(err) => return Err(format!("failed to create {}: {err}", path.display())),
        }
    }
    Err(format!(
        "failed to create a file in {}",
        directory.display()
    ))
}

/// The arguments for Miri, and those to pass in an `@file`, at `argfile_index`.
/// Full paths can make the command longer than Windows allows.
#[derive(Debug, Default)]
struct MiriArgs {
    args: Vec<OsString>,
    argfile: Vec<String>,
    argfile_index: Option<usize>,
}

/// Turns the lines of the arguments file into Miri's arguments, resolving
/// short paths with `resolve`. Only uses an `@file` if `allow_argfile` is set.
fn miri_args(
    content: &str,
    allow_argfile: bool,
    mut resolve: impl FnMut(&str) -> Result<PathBuf, String>,
) -> Result<MiriArgs, String> {
    let mut miri_args = MiriArgs::default();
    let mut directories = HashSet::new();
    for line in content.lines() {
        let (to_argfile, line) = match line.strip_prefix('@') {
            Some(line) => (allow_argfile, line),
            None => (false, line),
        };
        let mut chars = line.chars();
        let kind = chars.next();
        let rest = chars.as_str();
        let arg = match kind {
            Some('=') => OsString::from(rest),
            Some(kind @ ('f' | 'd')) => {
                let (prefix, short_path) = rest
                    .split_once('\t')
                    .ok_or_else(|| format!("malformed argument line: {line}"))?;
                let mut path = resolve(short_path)?;
                if kind == 'd' {
                    path = match path.parent() {
                        Some(parent) if parent.as_os_str().is_empty() => PathBuf::from("."),
                        Some(parent) => parent.to_path_buf(),
                        None => return Err(format!("{} has no parent directory", path.display())),
                    };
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
        if to_argfile {
            miri_args.argfile_index.get_or_insert(miri_args.args.len());
            miri_args.argfile.push(
                arg.into_string()
                    .map_err(|arg| format!("argument is not UTF-8: {}", arg.to_string_lossy()))?,
            );
        } else {
            miri_args.args.push(arg);
        }
    }
    Ok(miri_args)
}

fn run() -> Result<i32, String> {
    let args = env::args().skip(1).collect::<Vec<_>>();
    // TEST_WORKSPACE can be that of another test, which runs this one.
    let [args_file, workspace] = args.as_slice() else {
        return Err("usage: miri_test_runner <args-file> <workspace-name>".to_owned());
    };
    let runfiles = Runfiles::from_env(args_file)?;
    let resolve = |short_path: &str| runfiles.resolve(workspace, short_path);
    // Short paths fit on the command line, and need no writable directory.
    let allow_argfile = !matches!(runfiles, Runfiles::WorkingDirectory);
    let args_file = resolve(args_file)?;
    let content = fs::read_to_string(&args_file)
        .map_err(|err| format!("failed to read {}: {err}", args_file.display()))?;
    let MiriArgs {
        mut args,
        argfile,
        argfile_index,
    } = miri_args(&content, allow_argfile, resolve)?;
    // Removes the @file when run returns, after Miri has exited.
    let mut _argfile = None;
    if let Some(index) = argfile_index {
        let directory = env::var_os("TEST_TMPDIR")
            .map(PathBuf::from)
            .unwrap_or_else(env::temp_dir);
        let mut content = argfile.join("\n");
        content.push('\n');
        let argfile = write_argfile(&directory, &content)?;
        let mut arg = OsString::from("@");
        arg.push(&argfile.0);
        args.insert(index, arg);
        _argfile = Some(argfile);
    }

    let mut args = args.into_iter();
    let miri = args
        .next()
        .ok_or_else(|| "missing miri path in args file".to_owned())?;
    let status = Command::new(miri)
        .args(args)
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

#[cfg(test)]
mod tests {
    use super::*;

    /// An absolute path on every platform: on Windows, a UNC path.
    fn abs(path: &str) -> String {
        format!("//fixture/share{path}")
    }

    fn manifest(content: &str) -> HashMap<String, String> {
        parse_manifest(content.replace("ABS", &abs("")).as_bytes())
    }

    fn found(path: &str) -> Result<Option<PathBuf>, String> {
        Ok(Some(PathBuf::from(abs(path))))
    }

    #[test]
    fn looks_up_external_and_main_paths() {
        let manifest = manifest("_main/pkg/lib.rs ABS/x/lib.rs\nrepo+/bin/miri ABS/y/miri\n");
        let lookup = |short_path| lookup(&manifest, &rlocation_path("_main", short_path));
        assert_eq!(lookup("pkg/lib.rs"), found("/x/lib.rs"));
        assert_eq!(lookup("../repo+/bin/miri"), found("/y/miri"));
        assert_eq!(lookup("pkg/other.rs"), Ok(None));
    }

    #[test]
    fn appends_to_the_nearest_listed_ancestor() {
        let manifest = manifest("_main/pkg/src ABS/checkout/pkg/src\n");
        assert_eq!(
            lookup(&manifest, "_main/pkg/src/nested/lib.rs"),
            found("/checkout/pkg/src/nested/lib.rs"),
        );
    }

    #[test]
    fn unescapes_manifest_lines() {
        let manifest = manifest(" _main/my\\spkg/t.miri_runner_args ABS/out/my pkg/t\\bargs\n");
        assert_eq!(
            lookup(&manifest, "_main/my pkg/t.miri_runner_args"),
            found("/out/my pkg/t\\args"),
        );
    }

    // Bazel ends each line with LF alone, so a CR before it is part of the
    // target, except on Windows, where no name ends with one.
    #[test]
    fn keeps_a_carriage_return_but_on_windows() {
        let manifest = manifest("_main/pkg/lib.rs ABS/x/body.rs\r\n");
        let expected = if cfg!(windows) {
            "/x/body.rs"
        } else {
            "/x/body.rs\r"
        };
        assert_eq!(lookup(&manifest, "_main/pkg/lib.rs"), found(expected));
    }

    // A relative target, as declare_symlink makes, is relative to the link,
    // and opening it elsewhere changes which modules sit beside it.
    #[test]
    fn rejects_relative_targets() {
        let manifest = manifest("_main/app/lib.rs ../shared/lib.rs\n_main/dir sub\n");
        assert_eq!(
            lookup(&manifest, "_main/app/lib.rs"),
            Err("_main/app/lib.rs links to the relative path ../shared/lib.rs, which only a runfiles tree resolves".to_owned())
        );
        assert!(lookup(&manifest, "_main/dir/a.rs").is_err());
    }

    // A lossy decoding would turn the second name into the first and replace
    // its entry.
    #[test]
    fn skips_lines_that_are_not_utf8() {
        let content = [
            format!("_main/pkg/n\u{fffd}.rs {}\n", abs("/x/crate.rs")).as_bytes(),
            b"_main/pkg/n\xff.rs //fixture/share/x/data.rs\n",
        ]
        .concat();
        let manifest = parse_manifest(&content);
        assert_eq!(
            lookup(&manifest, "_main/pkg/n\u{fffd}.rs"),
            found("/x/crate.rs")
        );
    }

    // Windows limits a command line to 32,767 UTF-16 units, so the dependency
    // options, however many and however long, go in an @file.
    #[test]
    fn puts_dependency_options_in_an_argfile() {
        let mut content = String::from(
            "f\t../miri/bin/miri\n=--sysroot\nf\t../sysroot\nf\tpkg/lib.rs\n=--test\n",
        );
        for i in 0..500 {
            let dir = format!("{}/{i}", "d".repeat(200));
            content.push_str(&format!("@=--extern\n@fdep{i}=\t{dir}/libdep{i}.rmeta\n@d-Ldependency=\t{dir}/libdep{i}.rmeta\n"));
        }
        content.push_str("=-Zmiri-disable-isolation\n=--\n=--nocapture\n");
        let MiriArgs {
            args,
            argfile,
            argfile_index,
        } = miri_args(&content, true, |short_path| {
            Ok(PathBuf::from("/execroot").join(short_path))
        })
        .unwrap();
        assert_eq!(argfile_index, Some(5));
        assert_eq!(argfile.len(), 1500);
        assert_eq!(argfile[0], "--extern");
        let dir = Path::new("/execroot").join(format!("{}/0", "d".repeat(200)));
        assert_eq!(
            argfile[1].strip_prefix("dep0=").map(Path::new),
            Some(dir.join("libdep0.rmeta").as_path()),
        );
        assert_eq!(
            argfile[2].strip_prefix("-Ldependency=").map(Path::new),
            Some(dir.as_path()),
        );
        assert_eq!(
            args.iter()
                .map(|arg| arg.to_str().unwrap())
                .collect::<Vec<_>>()[4..],
            ["--test", "-Zmiri-disable-isolation", "--", "--nocapture"],
        );
        let length: usize = args.iter().map(|arg| arg.len() + 1).sum();
        assert!(length < 1000, "{length}");
    }

    #[test]
    fn keeps_relative_directories() {
        let content = "@d-Ldependency=\tlibdep.rmeta\n@d-Ldependency=\tpkg/a.rmeta\n@d-Ldependency=\tpkg/b.rmeta\n";
        let expected = ["-Ldependency=.", "-Ldependency=pkg"];
        let resolve = |path: &str| Ok(PathBuf::from(path));
        assert_eq!(miri_args(content, true, resolve).unwrap().argfile, expected);

        // Without an @file, the same options are arguments.
        let direct = miri_args(content, false, resolve).unwrap();
        assert_eq!(direct.args, expected);
        assert_eq!(direct.argfile_index, None);
    }

    #[test]
    fn does_not_overwrite_an_existing_argfile() {
        let directory = (0..100)
            .map(|n| env::temp_dir().join(format!("argfile_test.{}.{n}", process::id())))
            .find(|directory| fs::create_dir(directory).is_ok())
            .unwrap();
        let taken = directory.join(format!("miri_args.{}.0", process::id()));
        fs::write(&taken, "theirs").unwrap();
        let argfile = write_argfile(&directory, "ours").unwrap();
        let path = argfile.0.clone();
        assert_ne!(path, taken);
        assert_eq!(fs::read_to_string(&taken).unwrap(), "theirs");
        assert_eq!(fs::read_to_string(&path).unwrap(), "ours");
        drop(argfile);
        assert!(!path.exists());
        fs::remove_file(&taken).unwrap();
        fs::remove_dir(&directory).unwrap();
    }
}

$ErrorActionPreference = 'Stop'
$member = 'probe/crates/transports/transport_adapter/codegen/backends/windows/metadata/native_helpers/native_backend'
New-Item -Type Directory -Force $member | Out-Null
@'
load("//rs:cargo_build_script.bzl", "cargo_build_script")
cargo_build_script(
    name = "stamp_only",
    srcs = ["build.rs"],
    crate_root = "build.rs",
    data = ["//:layout-stamp.txt"],
    build_script_env = {"STAMP": "$(execpath //:layout-stamp.txt)"},
    edition = "2021",
)
'@ | Set-Content "$member/BUILD.bazel"
@'
use std::{env, fs, path::PathBuf};
fn main() {
    let path = env::var_os("STAMP").unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap().trim(), "mixed-input-root-stamp");
    let report = format!("root stamp read, cwd={}", env::current_dir().unwrap().display());
    fs::write(PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("layout.txt"), report).unwrap();
}
'@ | Set-Content "$member/build.rs"
$startup = @('--ignore_all_rc_files','--output_base=C:/b','--windows_enable_symlinks')
$flags = @('--platforms=//rs/platforms:x86_64-pc-windows-msvc','--host_platform=//rs/platforms:x86_64-pc-windows-msvc','--spawn_strategy=local')
$target = "//${member}:stamp_only"
$pin = 'rs/rules_rust.bzl'
$candidate = Get-Content $pin -Raw
foreach ($runner in 'compact', 'automatic') {
    if ($runner -eq 'compact') {
        $candidate.Replace('cee32c1e3de7853b5205707d33c26075c9b3e273','26b4d6a3c4e8cb8687a6317a5848f3d7ca81f91e').Replace('ZANJMrS9jfi0C3lEkftUW3JkpTzblulbq05hv8xHdw8=','LSCwUGyBnSpPYI6SoyEYqxWrntK25h6K0gPXfoS0Kyo=') | Set-Content $pin
    } else { $candidate | Set-Content $pin }
    $actions = bazel @startup aquery @flags --output=jsonproto --include_artifacts=false "mnemonic(CargoBuildScriptRun, $target)" | ConvertFrom-Json
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $cwd = ($actions.actions.environmentVariables | Where-Object key -eq 'CARGO_MANIFEST_DIR').value
    if (!$cwd) { throw 'Missing CARGO_MANIFEST_DIR' }
    $abs = [IO.Path]::GetFullPath("C:/b/execroot/_main/$cwd")
    Write-Host "runner=$runner analyzed_cwd=$abs utf16=$($abs.Length)"
    bazel @startup build @flags $target 2>&1 | Tee-Object "$env:RUNNER_TEMP/stamp-only-$runner.log"
    if ($LASTEXITCODE) {
        $log = Get-Content "$env:RUNNER_TEMP/stamp-only-$runner.log" -Raw
        if ($runner -eq 'compact' -or $log -notmatch 'CargoBuildScriptRun' -or $log -notmatch 'Unable to start command' -or $log -notmatch 'code: 267') { throw "Unexpected failure: $runner" }
        Write-Host 'Automatic staging failed to start the previously working script (267)'
    } else {
        Get-Content "bazel-bin/$member/stamp_only.out_dir/layout.txt"
    }
}
exit 0

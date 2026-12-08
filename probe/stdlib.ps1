$ErrorActionPreference = 'Stop'
$startup = @('--ignore_all_rc_files', '--output_base=C:/b', '--windows_enable_symlinks')
$flags = @('--host_platform=//rs/platforms:x86_64-pc-windows-msvc', '--platforms=//rs/platforms:x86_64-pc-windows-msvc', '--spawn_strategy=local')
$target = '@rustc_src_1_92_0//src:rust_std'
$graph = bazel @startup aquery @flags --output=jsonproto --include_artifacts=false --include_commandline=false "mnemonic(CargoBuildScriptRun, deps($target))" | ConvertFrom-Json
if ($LASTEXITCODE) { exit $LASTEXITCODE }
foreach ($action in $graph.actions) {
    $cwd = ($action.environmentVariables | Where-Object name -eq 'CARGO_MANIFEST_DIR').value
    if ($cwd) {
        $abs = [IO.Path]::GetFullPath("C:/b/execroot/_main/$cwd")
        Write-Host "stdlib build-script cwd=$abs utf16=$($abs.Length)"
    }
}
bazel @startup build @flags --verbose_failures $target
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$files = bazel @startup cquery @flags --output=files $target
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$stdlib = @($files | Where-Object { [IO.Path]::GetFileName($_) -match '^(lib)?std(-[^/]+)?\.rlib$' })
if (!$stdlib) { throw "No std rlib in $target outputs: $files" }
foreach ($file in $stdlib) {
    $stream = [IO.File]::OpenRead("C:/b/execroot/_main/$file")
    try {
        $buf = [byte[]]::new(8)
        if ($stream.Read($buf,0,8) -ne 8 -or [Text.Encoding]::ASCII.GetString($buf,0,7) -ne '!<arch>') { throw "Invalid rlib $file" }
        Write-Host "Verified std archive $file bytes=$($stream.Length)"
    } finally { $stream.Dispose() }
}

param([switch]$MainRepo)
$ErrorActionPreference = 'Stop'
$vs = & "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
Import-Module "$vs/Common7/Tools/Microsoft.VisualStudio.DevShell.dll"
Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
$env:PROBE_CL = (Get-Command cl.exe).Source
Write-Host "OS=$([Environment]::OSVersion.VersionString) MSVC=$env:PROBE_CL"
Write-Host "LongPathsEnabled=$((Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem).LongPathsEnabled)"
$baseMember = 'probe/crates/transports/transport_adapter/native_backend'
$deepParent = 'probe/crates/transports/transport_adapter/codegen/backends/windows/metadata/native_helpers'
$deepMember = "$deepParent/native_backend"
New-Item -Type Directory -Path $deepMember -Force | Out-Null
Copy-Item "$baseMember/build.rs","$baseMember/probe.c","$baseMember/local-stamp.txt" $deepMember
Copy-Item 'probe/crates/transports/transport_adapter/BUILD.bazel','probe/crates/transports/transport_adapter/LICENSE' $deepParent
(Get-Content "$baseMember/BUILD.bazel" -Raw).Replace('//probe/crates/transports/transport_adapter:LICENSE', "//${deepParent}:LICENSE") | Set-Content "$deepMember/BUILD.bazel"
$startup = @('--ignore_all_rc_files', '--output_base=C:/b', '--windows_enable_symlinks')
$flags = @('--host_platform=//rs/platforms:x86_64-pc-windows-msvc', '--platforms=//rs/platforms:x86_64-pc-windows-msvc', '--spawn_strategy=local', '--action_env=PROBE_CL', '--action_env=PATH')
if (-not $MainRepo) {
$gitMember = 'probe/crates/transports/transport_adapter/windows/native_helpers/native_backend'
$gitTarget = "@inheritance_checkout//${gitMember}:_bs"
bazel @startup build @flags $gitTarget
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$report = "C:/b/execroot/_main/bazel-out/x64_windows-fastbuild/bin/external/+fixtures+inheritance_checkout/$gitMember/_bs.out_dir/layout.txt"
Get-Content $report -ErrorAction Stop
foreach ($owner in 'consumer','upstream') {
    $actions = bazel @startup aquery @flags "--define=stamp_owner=$owner" --output=jsonproto --include_artifacts=false "mnemonic(CargoBuildScriptRun, $gitTarget)" | ConvertFrom-Json
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $cwd = ($actions.actions.environmentVariables | Where-Object key -eq 'CARGO_MANIFEST_DIR').value
    if (-not $cwd) { throw "missing analyzed cwd for $owner" }
    $abs = [IO.Path]::GetFullPath("C:/b/execroot/_main/$cwd")
    Write-Host "Git stamp owner=$owner analyzed_cwd=$abs utf16=$($abs.Length)"
}
bazel @startup build @flags --define=stamp_owner=upstream $gitTarget 2>&1 | Tee-Object "$env:RUNNER_TEMP/git-wide.log"
if ($LASTEXITCODE) {
    $failure = Get-Content "$env:RUNNER_TEMP/git-wide.log" -Raw
    if ($failure -notmatch 'Unable to start command' -or $failure -notmatch 'code: 267' -or $failure -notmatch 'CargoBuildScriptRun') { throw 'Unexpected failure in Git wide control' }
    Write-Host 'Git same-repository distant stamp reproduced process-start error 267'
} else {
    Get-Content $report
}
exit 0
}
foreach ($layout in 'compact','scoped','wide') {
    Write-Host "Testing deep member with layout=$layout"
    $argsForLayout = @("--define=layout=$layout", "//${deepMember}:probe")
    if ($layout -eq 'wide') {
        bazel @startup build @flags @argsForLayout 2>&1 | Tee-Object -FilePath "$env:RUNNER_TEMP/wide.log"
        if ($LASTEXITCODE -ne 0) {
            $failure = Get-Content "$env:RUNNER_TEMP/wide.log" -Raw
            if ($failure -notmatch 'Unable to start command' -or $failure -notmatch 'code: 267') {
                throw 'Wide control failed for an unexpected reason'
            }
            Write-Host 'Wide control reproduced Windows process-start error 267'
            continue
        }
    } else {
        bazel @startup build @flags @argsForLayout
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
    }
    Get-Content "bazel-bin/$deepMember/probe.out_dir/layout.txt"
}
exit 0

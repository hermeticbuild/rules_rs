$ErrorActionPreference = 'Stop'
$vs = & "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
Import-Module "$vs/Common7/Tools/Microsoft.VisualStudio.DevShell.dll"
Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
$env:PROBE_CL = (Get-Command cl.exe).Source
Write-Host "OS=$([Environment]::OSVersion.VersionString) MSVC=$env:PROBE_CL"
$runner = (Resolve-Path runner-source).Path.Replace('\','/')
$member = 'probe/crates/transports/transport_adapter/native_backend'
foreach ($layout in 'compact','workspace') {
    bazel --ignore_all_rc_files --output_base=C:/b --windows_enable_symlinks build `
        "--override_repository=+rules_rust+rules_rust=$runner" `
        --host_platform=//rs/platforms:x86_64-pc-windows-msvc --platforms=//rs/platforms:x86_64-pc-windows-msvc `
        --spawn_strategy=local --action_env=PROBE_CL --action_env=PATH --lockfile_mode=off `
        --verbose_failures "--define=layout=$layout" "//${member}:probe"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    Get-Content "bazel-bin/$member/probe.out_dir/layout.txt"
}

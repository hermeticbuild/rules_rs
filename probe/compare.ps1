$ErrorActionPreference = 'Stop'
$vs = & "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
Import-Module "$vs/Common7/Tools/Microsoft.VisualStudio.DevShell.dll"
Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
$env:PROBE_CL = (Get-Command cl.exe).Source
Write-Host "OS=$([Environment]::OSVersion.VersionString) MSVC=$env:PROBE_CL"
Write-Host "LongPathsEnabled=$((Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem).LongPathsEnabled)"
# In both fixtures the license lives exactly one directory above the crate.
# Use that known common parent as the staging root for this comparison.
git -C runner-source apply ../probe/parent-root.patch
if ($LASTEXITCODE) { exit $LASTEXITCODE }
$runner = (Resolve-Path runner-source).Path.Replace('\','/')
$baseMember = 'probe/crates/transports/transport_adapter/native_backend'
$deepParent = 'probe/crates/transports/transport_adapter/codegen/backends/windows/metadata/native_helpers'
$deepMember = "$deepParent/native_backend"
New-Item -Type Directory -Path $deepMember -Force | Out-Null
Copy-Item "$baseMember/build.rs","$baseMember/probe.c" $deepMember
Copy-Item 'probe/crates/transports/transport_adapter/BUILD.bazel','probe/crates/transports/transport_adapter/LICENSE' $deepParent
(Get-Content "$baseMember/BUILD.bazel" -Raw).Replace('//probe/crates/transports/transport_adapter:LICENSE', "//${deepParent}:LICENSE") | Set-Content "$deepMember/BUILD.bazel"
foreach ($member in $baseMember,$deepMember) {
  foreach ($layout in 'compact','workspace') {
    Write-Host "Testing member=$member layout=$layout (workspace mode rooted at the shared parent)"
    bazel --ignore_all_rc_files --output_base=C:/b --windows_enable_symlinks build `
        "--override_repository=+rules_rust+rules_rust=$runner" `
        --host_platform=//rs/platforms:x86_64-pc-windows-msvc --platforms=//rs/platforms:x86_64-pc-windows-msvc `
        --spawn_strategy=local --action_env=PROBE_CL --action_env=PATH `
        --verbose_failures "--define=layout=$layout" "//${member}:probe"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    Get-Content "bazel-bin/$member/probe.out_dir/layout.txt"
  }
}

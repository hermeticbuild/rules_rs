# Automatic build-script staging case matrix

The prototype chooses the nearest common directory of the crate and its direct Bazel `data` files from the same repository. It uses the repository of each underlying file, including files reached through a filegroup. Tools and files supplied by another repository do not widen the working directory. Callers use the existing `data` attribute. [Runner change](https://github.com/hermeticbuild/rules_rust/commit/cee32c1e3de7853b5205707d33c26075c9b3e273)

The Windows runs used Server 2025 x64 build 26100, Bazel 9.3.1, native MSVC and output base `C:\b`. The layout probe recorded `LongPathsEnabled=1`. Lengths are absolute build-script working directories in UTF-16 units. For launches that failed, the length comes from the action's requested directory or, for the 279-unit main-repository case, from the layout and the measured compact directory.

## Verified working

| Case | Observed result |
|---|---|
| Deep external Git crate, inherited license and README one directory up, stamp supplied by the consuming repository | At **200**, the generated #281 script action read both inherited files and the stamp through `$(execpath)`. Native `cl.exe` compiled the crate-local C source into a 747-byte AMD64 object. [Windows Git probe](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) |
| Main-repository crate with only crate-local data | At **173**, the stamp read succeeded and MSVC produced a 735-byte AMD64 object. The undeclared parent license was missing, as expected. [Windows main-repository controls](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) |
| Main-repository crate with a declared parent license and a crate-local stamp | At **188**, both reads succeeded and MSVC produced the AMD64 object. [Windows main-repository controls](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) |
| Cargo workspace inheritance across Bazel package boundaries | Six tests passed across seven crates. Coverage includes workspace and crate at the same directory, parent and grandparent licenses, a sibling workspace, implicit and explicit README declarations, disabled and missing READMEs, and a collision-safe copy when upstream owns the BUILD file. Tests exercise compile-time README contents and a license read by `build.rs`. [Windows](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) · [macOS](https://app.buildbuddy.io/invocation/8c5faab9-0fa3-4808-a76e-1dd94a03fa55) |
| Two Cargo workspaces in one Git checkout through `crate.from_cargo` | On macOS, the extension resolved the two aliases to the correct workspace members. This test runs a Bazel query. The Windows Git probe separately exercised generated BUILD rules and native execution. [macOS fixture tests](https://app.buildbuddy.io/invocation/8c5faab9-0fa3-4808-a76e-1dd94a03fa55) |
| Rust 1.92.0 standard library built from source for Windows x64 MSVC | Both pins built and produced a `libstd` archive with a verified archive header and a size of **13,923,010 bytes**. The target-configured `std` script went from 158 to 162 units. Target `compiler-builtins` went from 167 to 185. The longest observed script directory in the automatic action graph was 201. [Compact control](https://github.com/hermeticbuild/rules_rs/actions/runs/48034019968/job/147366051408) · [Automatic](https://github.com/hermeticbuild/rules_rs/actions/runs/48034019968/job/147366052042) |
| Rust 1.92.0 standard library built from source for macOS arm64 | The automatic runner built the archive. Its header and 13,136,040-byte size were verified locally. [macOS build](https://app.buildbuddy.io/invocation/ec4ec783-6049-4a7a-b336-d8367e47c8b8) |
| Existing `rules_rust` build-script tests on macOS arm64 | All 73 tests under `//cargo/tests/cargo_build_script/...` were executed and passed, including runfiles, tools, location expansion, transitive data, generated files, execroot symlinks and C compiler arguments. [macOS suite](https://app.buildbuddy.io/invocation/2c86153c-1e90-4928-9927-64b002290b9c) |

## Reproduced failures

| Case | Observed result |
|---|---|
| Deep main-repository script reads one distant same-repository stamp exclusively through `$(execpath)` | **Confirmed compatibility regression.** Identical BUILD target and Rust source. Compact runner started and read the stamp at **178**. Automatic staging requested **284** and Windows returned error 267 before `build.rs` started. The script never used a parent-relative path. [Direct A/B control](https://github.com/hermeticbuild/rules_rs/actions/runs/48036269477/job/147373722194) |
| External Git crate, same filegroup and same Rust code as the passing 200-unit test, but stamp supplied by the upstream Git repository | The crate and stamp shared only the repository root. The requested directory grew to **265**, and Windows rejected startup with error 267. The filegroup itself belonged to the consumer in both cases. [Windows Git probe](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) |
| Deep main-repository crate with parent license plus same-repository root stamp | Automatic staging widened to the repository root. Windows rejected startup with error 267 at a calculated **279**. The earlier prototype, marking only the license for relative access, read both files and compiled at **188**. [Automatic](https://github.com/hermeticbuild/rules_rs/actions/runs/48036420506/job/147374236379) · [Explicit file roles](https://github.com/hermeticbuild/rules_rs/actions/runs/48030530536/job/147354081338) |
| Deeper external Git fixture, before the runner could stage anything | MSVC `link.exe` returned `LNK1181` for rustc's intermediate object while building the script executable. Shortening the Git member's package path let the same probe reach script execution. This is a separate failure phase from error 267. [Link failure](https://github.com/hermeticbuild/rules_rs/actions/runs/48034019968/job/147366051884) |

## Still unknown or outside the measured contract

- **Downstream prevalence.** The A/B proves a regression exists. Its frequency in real downstream monorepos has not been measured.
- **Path headroom.** Other Bazel output bases, longer repository or target names, other Windows versions, long-path settings, ARM64 Windows, remote Windows execution, and a universal error threshold remain unmeasured.
- **Other sources and hosts.** This round covered a real Git clone and generated BUILD rules. The same full scenario has not been run with a registry archive, GitHub archive download, Linux host, or the `crate.from_cargo` entry point end to end on Windows.
- **Other file types and tools.** A filegroup-selected source file was checked across repositories. A distant generated directory, custom runfiles symlinks, and downstream CMake/Ninja or other native tool subprocesses have not been tested in the deep Windows fixture.
- **Other standard libraries.** Windows x64 and macOS arm64 archive production were checked for Rust 1.92.0. Linking and running a consumer against those specific source-built archives, other Rust versions, and tier-3 cross-target builds remain unverified.
- **Input declaration.** Reading arbitrary undeclared files above the crate, or expecting a relative path into a separate checkout, is outside the proposed contract. The upstream BUILD fallback supplies file contents at the advertised path. A hard-coded original path can be missing.

## Decision

Keep #281's inherited-file declarations. For #117, retain compact staging by default and widen only for files whose crate-relative position matters. The successful Git case and standard-library builds support the automatic algorithm for those cases. The stamp-only A/B rules out applying it to every same-repository `data` file as a backwards-compatible default.

## Overview

`rules_rs` is a Rust + Bazel ruleset built on top of [rules_rust](https://github.com/bazelbuild/rules_rust).
It provides a redistribution of the core compilation rules from `rules_rust`, augmenting them with optimized toolchains, crates.from_cargo integration, and other codepaths.

## Why `rules_rs`

- Fast incremental dependency resolution via Bazel downloader integration and lockfile facts. It uses your Cargo lockfile directly, with no Cargo workspace splicing and no Bazel-specific Cargo lockfile.
- Hermetic Rust toolchains covering a wide target matrix, including Linux GNU/musl and Windows MSVC/GNU/GNULVM ABI variants.
- Cross builds from any supported host to any supported target through the `@llvm` toolchain, including remote execution use cases.
- A patched `rules_rust` repository with compatibility fixes for Windows linking, rust-analyzer integration, and related workflows.

# Installation And Configuration

Add `rules_rs` to `MODULE.bazel`:

```bzl
bazel_dep(name = "rules_rs", version = "0.1.3")
```

## Paved Path

This is the default setup for new users. It provisions the patched `rules_rust`, registers `rules_rs` Rust toolchains, sets explicit host platforms, and resolves Cargo dependencies against `rules_rs` platforms.

### `MODULE.bazel`

```bzl
bazel_dep(name = "rules_rs", version = "0.1.3")
bazel_dep(name = "llvm", version = "0.8.25")
bazel_dep(name = "platforms", version = "1.1.0")

toolchains = use_extension("@rules_rs//rs/toolchains:module_extension.bzl", "toolchains")
toolchains.toolchain(
    edition = "2024",
    version = "1.92.0",
)
use_repo(toolchains, "default_rust_toolchains")

# This extension is optional but can help keep existing `@rules_rust` references working.
rules_rust = use_extension("@rules_rs//rs:rules_rust.bzl", "rules_rust")
use_repo(rules_rust, "rules_rust")

register_toolchains(
    "@default_rust_toolchains//...",
    "@llvm//toolchain:all",
)

crate = use_extension("@rules_rs//rs:extensions.bzl", "crate")
crate.from_cargo(
    name = "crates",
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = [
        "aarch64-apple-darwin",
        "aarch64-pc-windows-msvc",
        "aarch64-unknown-linux-gnu",
        "x86_64-apple-darwin",
        "x86_64-pc-windows-msvc",
        "x86_64-unknown-linux-gnu",
    ],
)
use_repo(crate, "crates")
```

`platform_triples` should include every exec and target triple that can participate in the build. For the common case, include the host triples you use locally and in CI plus the target triples you build for.

To package the Rust standard library's copyright notices alongside a binary, add
`@default_rust_toolchains//:library_notice` to the packaging rule's inputs.
It supplies the selected Rust release's `COPYRIGHT-library.html` on every target
platform. For a named toolchain, use that repository name instead. Rust releases
before 1.86 did not ship this file. They can still compile Rust code, but a
packaging rule that requests the notice will fail.

### Toolchain declarations in dependencies

When multiple modules declare `toolchains.toolchain` with the same `name`
(defaulting to `default_rust_toolchains`), a declaration in the root module
controls the complete configuration. Otherwise, `rules_rs` independently selects
the highest Rust version, edition, rustfmt version, and rust-analyzer version.
Omitted rustfmt and rust-analyzer versions use each declaration's Rust version
before comparison. Stable versions are compared numerically; dated beta or
nightly versions are compared by date within the same channel.

Dependencies that mix stable, beta, or nightly versions, or specify different
`extra_rustc_flags` or `extra_exec_rustc_flags`, must use different toolchain repo
names or be overridden by a root-module declaration. Conflicting declarations
within the root module are errors. Without a root override, any declaration with
`use_rust_redist = False` disables redistribution for the selected versions.

### Rust toolchain archives

Stable Rust toolchains use Zstandard-compressed archives from
[hermeticbuild/rust-redist](https://github.com/hermeticbuild/rust-redist) when
available. Other stable versions and nightly toolchains continue to use
`static.rust-lang.org`.

Set `use_rust_redist = False` to download a toolchain and its configured
rustfmt and rust-analyzer versions directly from `static.rust-lang.org`:

```bzl
toolchains.toolchain(
    edition = "2024",
    version = "1.97.1",
    use_rust_redist = False,
)
```

`MODULE.bazel.lock` records the selected archive filenames and SHA-256 values.
Existing `.tar.xz` archives remain locked to `static.rust-lang.org` after a
redistributed release becomes available. Update the lockfile to use the new
`.tar.zst` archives with:

```shell
bazel mod deps --lockfile_mode=update --repo_env=RULES_RS_RUST_REDIST_REFRESH=1
bazel mod deps --lockfile_mode=update
```

The second command restores the normal environment before the updated lockfile
is committed.

### Global Cargo configuration

The root module can configure a shared Cargo configuration file for every Cargo closure, including closures declared by dependencies:

```bzl
crate = use_extension("@rules_rs//rs:extensions.bzl", "crate")
crate.config(
    cargo_config_toml = "//:.cargo/config.toml",
    use_home_cargo_credentials = True,  # Optional.
)
```

Use `cargo_config_toml` to configure custom Cargo registries such as Artifactory, including `[source.crates-io]` replacements. Set `use_home_cargo_credentials = True` when the registry requires credentials from `~/.cargo/credentials.toml`.

A closure that supplies `crate.from_cargo(cargo_config = ...)` uses its own configuration file instead. Only the root module's `crate.config` applies globally; `crate.config` tags in dependency modules are ignored.

### Git dependencies

A crate from a GitHub repository is downloaded from `codeload.github.com` through the Bazel downloader, so it honors `--downloader_config` and retries failed requests. On first resolution, rules_rs records each GitHub archive's checksum in `MODULE.bazel.lock`. Later fetches verify that checksum and reuse Bazel's download cache. Commit `MODULE.bazel.lock` to share the pins across machines.

If the first archive download fails before a checksum is recorded, the remote is not GitHub, or the repository has submodules, rules_rs falls back to `git` when allowed. Once an archive is pinned, a download or checksum failure stops the build instead of silently switching to Git. Changing the Git revision creates a new pin; rules_rs does not silently update a saved checksum.

`crate.from_cargo` allows the Git CLI by default. Set `allow_git_cli = False` to fail when Git is required:

```bzl
crate.from_cargo(
    name = "crates",
    allow_git_cli = False,
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
)
```

`RULES_RS_ALLOW_GIT`, when set, overrides `allow_git_cli` for all hubs. For example, to disallow Git in CI:

```bazelrc
common:ci --repo_env=RULES_RS_ALLOW_GIT=false
```

`RULES_RS_ALLOW_GIT` must be `true` or `false`. When it is unset, each hub uses its own `allow_git_cli` value.

GitHub archives may omit files marked `export-ignore` or rewrite files marked `export-subst`. If a Git crate needs the complete checkout, use:

```bzl
crate.annotation(
    crate = "example",
    use_git = True,
)
```

This skips the archive download for every crate at the same Git commit in that hub. If Git is disabled by `allow_git_cli` or its `RULES_RS_ALLOW_GIT` override, the fetch fails with an explanation.

### `.bazelrc`

Linux hosts work with Bazel's default host platform. If you also build on Windows,
set an explicit host platform there so Rust toolchain resolution can choose the
right ABI.

```bazelrc
common --enable_platform_specific_config
common:windows --host_platform=//platforms:local_windows_msvc
```

### `platforms/BUILD.bazel`

```bzl
platform(
    name = "local_windows_msvc",
    parents = ["@platforms//host"],
    constraint_values = [
        "@llvm//constraints/windows/abi:msvc",
    ],
)
```

macOS does not need an additional ABI constraint for the default host case.

### `BUILD.bazel`

Prefer the `rules_rs` wrappers for Rust targets:

```bzl
load("@crates//my-app:data.bzl", "aliases", "all_crate_deps")
load("@rules_rs//rs:rust_binary.bzl", "rust_binary")
load("@rules_rs//rs:rust_library.bzl", "rust_library")

rust_library(
    name = "lib",
    srcs = ["src/lib.rs"],
    aliases = aliases(),
    deps = all_crate_deps(normal = True),
)

rust_binary(
    name = "app",
    srcs = ["src/main.rs"],
    deps = [":lib"],
)
```

The example assumes `[package].name = "my-app"` in `Cargo.toml`. Each
workspace member can load `aliases()`, `all_crate_deps()`, and `crate_data()`
from `@crates//<cargo-package-name>:data.bzl`, including a member at the
workspace root. Like `all_crate_deps()`, `aliases()` accepts `normal`,
`normal_dev` and `build`, and returns the aliases of every kind without them.
Each alias is a Bazel dependency, so a library whose dev dependencies depend on
it needs `aliases(normal = True)`. With these arguments, the result can contain a
`select()`. For a build script, Bazel evaluates it for the platform that runs the
script, like that of `all_crate_deps(build = True)`. The `PACKAGES` dictionary in
`@crates//:packages.bzl` maps Bazel package paths to Cargo package names.
The platforms in `crate_data()` are strings such as
`@rules_rs//rs/platforms/config:x86_64-unknown-linux-gnu`, so a `select()` on them
needs rules_rs under that name.

By default, `crate.from_cargo` also generates `@crates//:data.bzl` and the
helpers in `@crates//:defs.bzl`, and warns that both files will be removed
after March 1, 2027. Once your BUILD files load per-member metadata, set
`incompatible_no_root_crate_data = True` to omit both files. Per-member
loads let Bazel reuse analysis when an unrelated member's metadata changes.

For direct dependencies, use subpackage aliases such as `@crates//serde`
or `@crates//serde-1.0.228`. By default, `crate.from_cargo` also emits
root aliases such as `@crates//:serde` and prints a warning. Root aliases
will be removed after March 1, 2027. Set
`incompatible_no_root_alias_targets = True` on `crate.from_cargo` once
you have migrated the root aliases in your build.

For `itoa = "0.4"` and `itoa_1 = { package = "itoa", version = "1" }`,
`@crates//itoa` selects 0.4 and `@crates//itoa_1` selects 1.x. A renamed
external dependency gets a shortcut when all uses agree on one target and
the name is available, including on case-insensitive filesystems. When
members use the same name differently, each can use its own `all_crate_deps()`
and `aliases()` to get its declared version.

### Cargo feature variants

By default, a hub resolves features for the whole Cargo workspace at once: every
member has its default features and any that another member asks for. To check a
crate with other features, declare another hub for the same `Cargo.lock`.

`root_features` resolves only what the given members need, including their dev
dependencies, with exactly the given features. List `default` to get the default
features. The dev dependencies of other members are not resolved, so build tests
only for the given members. The `deps` of a `crate.annotation` are not Cargo dependencies
and are not followed, so if a patched crate needs them, use a separate hub without
`root_features` for them. `feature_powerset` does the same for every subset of up
to six features of one member:

```bzl
crate.from_cargo(
    name = "my_app_features",
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    feature_powerset = {"my-app": ["default", "tls"]},
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = [...],
    workspace_member_labels = {"my-helper": "//helper:helper_{variant}"},
)
use_repo(crate, "my_app_features")
```

`FEATURE_VARIANTS` in `@my_app_features//:variants.bzl` maps each sorted tuple of
features to a variant. A variant has a `name`, and a `packages` dictionary with the
`aliases`, `all_crate_deps` and `crate_data` functions of each workspace member:

```bzl
load("@my_app_features//:variants.bzl", "FEATURE_VARIANTS")
load("@rules_rs//rs:rust_library.bzl", "rust_library")

[
    rust_library(
        name = "my_app_" + variant.name,
        srcs = glob(["src/**/*.rs"]),
        aliases = variant.packages["my-app"].aliases(normal = True),
        crate_features = variant.packages["my-app"].crate_data()["crate_features"] + select(
            variant.packages["my-app"].crate_data()["crate_features_by_platform"] | {"//conditions:default": []},
        ),
        crate_name = "my_app",
        deps = variant.packages["my-app"].all_crate_deps(normal = True),
    )
    for variant in FEATURE_VARIANTS.values()
]
```

A workspace member that `my-app` depends on also needs a target for each variant,
because its features can differ. `workspace_member_labels` gives the label of that
target, in which `{variant}` stands for the name of the variant. Set the `crate_name`
from the member's `crate_data()` on these targets, and `tags = ["manual"]`: a variant
that does not use the member does not resolve the features of its dependencies, so
`bazel build //...` could not compile that target. Pass the dependency kinds to
`aliases()`, as above: without them, it also returns the targets that only other
platforms use, and those of members without a label.

These hubs have aliases with a version, such as `@my_app_features//serde-1.0.228`,
but no `@my_app_features//serde`. As in other hubs, features are the same for
normal, build and dev dependencies on a platform. Cargo's resolver 2 can separate
them, so keep a Cargo check if you depend on that. Each platform is resolved like a
native Cargo build on it. That is not possible with `use_legacy_rules_rust_platforms`,
where GNU and musl are one platform, as are MSVC and gnullvm.

Cross builds are best effort: Cargo resolves build tools for each pair of host and
target, but a hub has one set of features for each crate and platform. It also does
not know which crates are proc macros, so on the host it adds every crate that only
other platforms use. In a cross build, a crate on the host can therefore lack a
feature or have an extra one.

### Cargo lint configuration

Enable Cargo lint configuration for a dependency closure through its
`crate.from_cargo` tag:

```bzl
crate.from_cargo(
    name = "crates",
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    generate_lint_config = True,
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = [...],
)
```

When enabled, the crate extension parses each workspace member's `Cargo.toml`
and exposes its effective Cargo lint configuration in `crate_data()`.
A member with `[lints] workspace = true` receives
`[workspace.lints]`, a member with package lints receives those lints, and a
member without a `[lints]` table receives no lint configuration.

Pass the lint configuration to the Rust rule:

```bzl
load(
    "@crates//my-app:data.bzl",
    "aliases",
    "all_crate_deps",
    "crate_data",
)
load("@rules_rs//rs:rust_library.bzl", "rust_library")

rust_library(
    name = "lib",
    srcs = ["src/lib.rs"],
    aliases = aliases(),
    deps = all_crate_deps(normal = True),
    lint_config = crate_data().get("lint_config"),
)
```

The selection follows each member manifest for both virtual and non-virtual
workspaces. Workspace lints are not applied to members that do not opt in.

### Cargo license metadata

Generated Rust libraries and binaries expose Cargo license metadata through their
`package_metadata` attribute. The metadata preserves complete expressions such as
`MIT OR Apache-2.0` and the contents of `license-file`. A file-only declaration uses
`NOASSERTION`; a package with neither field has no license attribute.

Registry, local, and Git crates use the same metadata generation. For an
inherited Git license, the collector reads the same file that Cargo’s environment
variables expose to the crate. An explicit license file can live in another
Bazel package or alongside a local crate. If the declared file is missing, the
crate can still compile. Collecting its license text reports the missing input.

## rust-analyzer

See the upstream `rules_rust` rust-analyzer docs for editor setup details:
https://bazelbuild.github.io/rules_rust/rust_analyzer.html#vscode

If your root module does not expose rules_rs’s patched rules_rust repository
as `@rules_rust`, replace `@rules_rust//tools/rust_analyzer:setup` in the
upstream instructions with `@rules_rs//tools/rust_analyzer:setup`.

## Advanced Options

<details>
<summary>Use the host macOS SDK</summary>

`rules_rs` uses a hermetic macOS SDK by default. Add this setting to
`.bazelrc` when the build must use the macOS SDK selected by Xcode or the
C/C++ toolchain instead:

```bazelrc
common --@rules_rust//rust/settings:use_hermetic_macos_sdkroot=false
```

</details>

<details>
<summary>Register a custom Rust compiler</summary>

`declare_rustc_toolchains` accepts a custom compiler and reuses the generated
toolchain's standard libraries, rustdoc, Cargo, Clippy, and linkers.

Create a dedicated `toolchains/BUILD.bazel` package:

```bzl
load("@rules_rs//rs/toolchains:declare_rustc_toolchains.bzl", "declare_rustc_toolchains")

declare_rustc_toolchains(
    name = "custom_rust",
    edition = "2024",
    rustc = {
        "aarch64-apple-darwin": "//tools/rust:rustc_macos_arm64",
        "x86_64-unknown-linux-gnu": "//tools/rust:rustc_linux_x86_64",
    },
    version = "1.92.0",
)
```

A `rustc` dictionary selects execution triples automatically. A single compiler
label can instead be combined with `exec_triples`. Use `target_triples` to limit
supported target platforms. Omit `rustc` to use the generated compiler while
overriding another component.

Register the custom package in `MODULE.bazel` to select both Rust and Cargo
for the declared execution and target triples.

```bzl
register_toolchains(
    "//toolchains:all",
    "@default_rust_toolchains//rustfmt:all",
    "@default_rust_toolchains//rust-analyzer:all",
    "@llvm//toolchain:all",
)
```

Keep `@default_rust_toolchains` available through `use_repo` for the Rustfmt and
rust-analyzer registrations above, or declare them in your own package with
`declare_rustfmt_toolchains` and `declare_rust_analyzer_toolchains` (using
versions provisioned by `toolchains.toolchain(...)`):

```bzl
load("@rules_rs//rs/toolchains:declare_rustfmt_toolchains.bzl", "declare_rustfmt_toolchains")

declare_rustfmt_toolchains(
    version = "1.92.0",
    rustfmt_version = "1.92.0",
    edition = "2024",
    execs = ["x86_64-unknown-linux-gnu"],
)
```

Override `rustc_lib`, `rust_doc`, `cargo`, `clippy_driver`, `cargo_clippy`,
`rust_objcopy`, `rust_lld`, `bpf_linker`, or `rust_std` when necessary.
A `genrule` that runs `$(CARGO)` can list
`@rules_rust//cargo:current_cargo_toolchain` in both `toolchains` and `tools`.

</details>

<details>
<summary>Use a custom host Cargo without downloading Rust toolchains</summary>

This can be useful with the Ferrocene toolchain: dependency resolution can use
its Cargo executable without downloading the default Rust toolchain.

Configure Cargo for dependency resolution in the root `MODULE.bazel`:

```bzl
toolchains = use_extension("@rules_rs//rs/toolchains:module_extension.bzl", "toolchains")
toolchains.host_cargo(
    linux_amd64 = "//toolchain/linux_amd64:bin/cargo",
    linux_arm64 = "//toolchain/linux_arm64:bin/cargo",
    macos_amd64 = "//toolchain/macos_amd64:bin/cargo",
    macos_arm64 = "//toolchain/macos_arm64:bin/cargo",
    windows_amd64 = "//toolchain/windows_amd64:bin/cargo.exe",
    windows_arm64 = "//toolchain/windows_arm64:bin/cargo.exe",
)

register_toolchains("@our_toolchains//...")
```

Provide the attributes for the hosts you use; the other attributes can be omitted.
Cargo is selected for the operating system and architecture of the machine
running Bazel, independently of the build target or remote execution platform.
`amd64` covers x86-64, and `arm64` covers AArch64. If the current host's attribute
is missing, repository setup fails with an error identifying it.

Each label must refer to an existing executable file, not a build target.
Labels in external repositories are also supported. Only the root module's
`host_cargo` tag is used; dependency modules' tags are ignored.

When no module declares `toolchains.toolchain`, custom host Cargo disables the
implicit default Rust toolchain and its downloads. Explicit `toolchains.toolchain`
and `toolchains.experimental_miri` declarations still provision their requested
toolchains. Without `host_cargo`, the default behavior is unchanged.

When the implicit default is disabled, `default_rust_toolchains` contains no
toolchains.
Supply all required compiler components when using `declare_rustc_toolchains`
with fully custom toolchains.

</details>

<details>
<summary>Reference targets added by <code>crate.annotation</code></summary>

Label attributes in `crate.annotation` are resolved in `MODULE.bazel`, so a relative label does not refer to the generated crate package. Use `extra_aliased_targets` to expose a public target from the generated crate package under an explicit name in the hub repository, then use that hub label. The repository name is the `name` passed to `crate.from_cargo`.

See [`3rd_party/apriltag-sys/include.MODULE.bazel`](3rd_party/apriltag-sys/include.MODULE.bazel) for an example.

Use `build_script_compile_data` for files that `build.rs` embeds with `include_str!` or `include_bytes!`. Use `build_script_data` for files the compiled build script reads when it runs.

Use `crate.annotation_select` to add dependencies, native link dependencies, or compatibility constraints only for selected target triples:

```bzl
crate.annotation_select(
    crate = "example-sys",
    deps = ["//native:shim"],
    link_deps = ["@native_libs//:example"],
    target_compatible_with = ["@platforms//os:linux"],
    triples = ["x86_64-unknown-linux-gnu"],
)
```

The generated target of a crate has the same names for its dependencies on every
platform. If a crate uses different names for one dependency, only the last one works.
Bazel also analyzes renamed dependencies on every platform. If you set
`target_compatible_with` for a crate, it therefore also restricts generated crates
that depend on it under another name, even if they do so on one platform only.

</details>

<details>
<summary>Restrict generated crate visibility</summary>

Set `visibility` on `crate.annotation` in `MODULE.bazel` to restrict direct use of a
Cargo package. The existing `version` and `repositories` attributes select which
versions and hubs receive the annotation; both default to all.

```starlark
crate.annotation(
    crate = "tauri",
    repositories = ["crates"],
    visibility = ["//apps:__subpackages__"],
)
```

The setting covers generated libraries, procedural macros, binaries, and hub
aliases, including versioned aliases. Labels resolve in the declaring module,
including repository mappings for package groups. Unconfigured crates remain
public. Generated crates in the same Cargo closure retain access to each other
so transitive dependencies still build. Package metadata remains public for
metadata collectors. Empty or private visibility prevents direct workspace use
while retaining that internal dependency access.

</details>

<details>
<summary>Use legacy rules_rust toolchains or platforms</summary>

You can keep an existing `rules_rust` toolchain setup during migration. In that mode, configure toolchains from `@rules_rust` and tell `crate.from_cargo(...)` to render selects against legacy `rules_rust` platform labels.

```bzl
rules_rust = use_extension("@rules_rs//rs:rules_rust.bzl", "rules_rust")
use_repo(rules_rust, "rules_rust")

rust = use_extension("@rules_rs//rs:rules_rust_reexported_extensions.bzl", "rust")
rust.toolchain(
    edition = "2024",
    versions = ["1.92.0"],
)

use_repo(rust, "rust_toolchains")
register_toolchains("@rust_toolchains//:all")

crate = use_extension("@rules_rs//rs:extensions.bzl", "crate")
crate.from_cargo(
    name = "crates",
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = [
        "x86_64-unknown-linux-gnu",
    ],
    use_legacy_rules_rust_platforms = True,
)
use_repo(crate, "crates")
```

</details>

<details>
<summary>Cross ABI target details</summary>

Proc macros and build scripts run in the exec configuration, while your library or binary may be built for a different target ABI. Include both exec and target triples when they differ.

Windows GNULVM target with MSVC exec:

```bzl
platform_triples = [
    "x86_64-pc-windows-msvc",     # exec
    "x86_64-pc-windows-gnullvm",  # target
]
```

Linux musl target with GNU exec:

```bzl
platform_triples = [
    "x86_64-unknown-linux-gnu",   # exec
    "x86_64-unknown-linux-musl",  # target
]
```

The default Windows exec toolchain is MSVC-flavored. The upstream GNULVM toolchain dynamically links `libunwind`, which may not exist on a stock Windows machine.

The Linux exec toolchains are GNU-flavored. When targeting musl, also include the corresponding GNU triple for build scripts and proc macros.

ARM soft-float (`*eabi`) and hard-float (`*eabihf`) triples — and the `aarch64-unknown-none` / `aarch64-unknown-none-softfloat` pair — share the same CPU and OS constraints, so they are disambiguated by an explicit float-ABI constraint. Bare ARM platforms default to **hard-float** (`@rules_rs//rs/platforms/constraints:hardfloat`), the conventional Linux ARM ABI (armhf) and bare-metal default. To target a soft-float triple from a custom platform, add `@rules_rs//rs/platforms/constraints:softfloat` to its `constraint_values`. The `rules_rs`-published platforms (e.g. `@rules_rs//rs/platforms:arm-unknown-linux-musleabi`) already carry the correct value.

Similarly, `wasm32-wasip1` and `wasm32-wasip1-threads` are disambiguated by a WebAssembly threads constraint that defaults to threads-off (`@rules_rs//rs/platforms/constraints:wasm_threads_off`); the threaded variant opts in with `@rules_rs//rs/platforms/constraints:wasm_threads_on`.

The QNX 7.1 (`*-nto-qnx710`) and 8.0 (`*-nto-qnx800`) targets are disambiguated by `@rules_rs//rs/platforms/constraints:qnx_version`. Custom QNX platforms default to 7.1; add `@rules_rs//rs/platforms/constraints:qnx800` to target 8.0. The published triple platforms already include the appropriate constraint. These target names are supported by Rust 1.89; building for QNX also requires a compatible Rust toolchain and QNX SDK.

</details>

<details>
<summary>Remote execution platforms</summary>

Remote execution platforms can inherit from a triple-based platform published by `rules_rs`, then add execution properties:

```bzl
platform(
    name = "rbe_linux_amd64_gnu",
    parents = ["@rules_rs//rs/platforms:x86_64-unknown-linux-gnu"],
    exec_properties = {
        "container-image": "docker://ghcr.io/example/rbe-linux-gnu:latest",
    },
)
```

Keep host ABI constraints aligned with your exec toolchain choice. Model target ABI differences with target platforms and `platform_triples`.

</details>

<details>
<summary>Patch or override rules_rust</summary>

`rules_rs` exports a `rules_rust` module extension that provisions the pinned, patched `rules_rust` repository:

```bzl
rules_rust = use_extension("@rules_rs//rs:rules_rust.bzl", "rules_rust")

rules_rust.patch(
    patches = ["//:my_rules_rust_fix.patch"],
    strip = 1,
)

use_repo(rules_rust, "rules_rust")
```

If you need to replace the pinned repository completely, use `override_repo`:

```bzl
bazel_dep(name = "rules_rs", version = "0.1.3")
bazel_dep(name = "rules_rust", version = "0.74.0")

archive_override(
    module_name = "rules_rust",
    integrity = "sha256-...",
    strip_prefix = "rules_rust-<commit>",
    urls = ["https://github.com/my-org/rules_rust/archive/<commit>.tar.gz"],
)

rules_rust_ext = use_extension("@rules_rs//rs:rules_rust.bzl", "rules_rust")
override_repo(rules_rust_ext, rules_rust = "rules_rust")
```

Overriding with a version that does not include required patches from [hermeticbuild/rules_rust](https://github.com/hermeticbuild/rules_rust) may cause build failures.

</details>

<details>
<summary>Protobuf with prost</summary>

Load prost rules and default toolchains from the reexported `@rules_rust` repository:

```bzl
load("@rules_rust//extensions/prost:defs.bzl", "rust_prost_library")
```

```bzl
bazel_dep(name = "rules_proto", version = "7.1.0")
bazel_dep(name = "protobuf", version = "36.2")

register_toolchains(
    "@rules_rust//extensions/prost:default_prost_toolchain",
    "@//path/to/proto_toolchain",
)
```

If you need different prost, tonic, or plugin versions, define your own `rust_prost_toolchain` from `@rules_rust//extensions/prost:defs.bzl`.

`rules_rs` also exposes a `@rules_rust_prost` compatibility repository to ease migration of existing code:

```bzl
rules_rust_prost = use_extension("//rs:rules_rust_prost.bzl", "rules_rust_prost")
use_repo(rules_rust_prost, "rules_rust_prost")
```

</details>

<details>
<summary>Python extensions with PyO3</summary>

Load PyO3 rules and default toolchains from the reexported `@rules_rust` repository:

```bzl
load("@rules_rust//extensions/pyo3:defs.bzl", "pyo3_extension")
```

```bzl
register_toolchains(
    "@rules_rust//extensions/pyo3/toolchains:toolchain",
    "@rules_rust//extensions/pyo3/toolchains:rust_toolchain",
)
```

If you need different PyO3 versions or Python discovery behavior, define your own `pyo3_toolchain` or `rust_pyo3_toolchain` from `@rules_rust//extensions/pyo3:defs.bzl`. 

`rules_rs` also exposes a `@rules_rust_pyo3` compatibility repository to ease migration of existing cod:

```bzl
rules_rust_pyo3 = use_extension("//rs:rules_rust_pyo3.bzl", "rules_rust_pyo3")
use_repo(rules_rust_pyo3, "rules_rust_pyo3")
```

</details>

<details>
<summary>Dependency resolution caveats</summary>

`rules_rs` currently supports Cargo lockfile based resolution through `crate.from_cargo(...)`.
`crate.spec` and vendoring mode are not currently supported.

Cargo workspaces sometimes use a self-referencing dev-dependency to enable extra features for tests:

```toml
[dev-dependencies]
mycrate = { path = ".", features = ["test-utils"] }
```

`rules_rs` suppresses the generated self-edge in `aliases()` and `all_crate_deps()` so this pattern does not create a Bazel dependency cycle. The requested features are still part of workspace feature resolution, so they may be enabled on the first-party crate more broadly than Cargo would enable them for a single targeted test command.

If you need separate normal and test feature variants, model them as separate Bazel targets, with the test-only variant setting extra `crate_features` and `testonly = True`.

</details>

<details>
<summary>Migration from rules_rust loads</summary>

If you import `rules_rust` through the `rules_rs` extension, existing `load("@rules_rust//...")` statements can be kept during migration.

For long-term hygiene, prefer migrating common Rust rule loads to `@rules_rs//rs:*` wrappers. A helper script is provided:

```bash
./scripts/rewrite_rules_rust_loads.sh
```

The script rewrites common `@rules_rust` Rust loads to `@rules_rs//rs:*` wrappers and then formats with `buildifier`.

</details>

## Public API

See https://registry.bazel.build/modules/rules_rs/latest/docs

## Users

- [OpenAI Codex](https://github.com/openai/codex)
- [Aspect CLI](https://github.com/aspect-build/aspect-cli)
- [Astradot](https://astradot.com)
- [Datadog Agent](https://github.com/DataDog/datadog-agent)
- [ZML](https://github.com/zml/zml/tree/zml/v2)
- [rules_py](https://github.com/aspect-build/rules_py)
- [JetBrains](https://github.com/JetBrains/intellij-community), used in closed sources of [JetBrains Air](https://air.dev/)
- [Perplexity](https://perplexity.ai)
- [formatjs](https://github.com/formatjs/formatjs)
- [Trace Machina Nativelink](https://github.com/TraceMachina/nativelink)
- [Selenium](https://github.com/SeleniumHQ/selenium)
- [Etsy](https://www.etsy.com/)
- [Aya](https://github.com/aya-rs/aya) and [bpf-linker](https://github.com/aya-rs/bpf-linker)
- [Xybrid](https://github.com/xybrid-ai/xybrid)
- [Drake](https://github.com/RobotLocomotion/drake)
- [bazel-diff](https://github.com/Tinder/bazel-diff)

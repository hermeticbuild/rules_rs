"""Analysis tests for workspace-declared Rust toolchains."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("@rust_toolchain_labels//:defs.bzl", "rust_toolchain_component_label")
load("//rs/toolchains:declare_rustc_toolchains.bzl", "declare_rustc_toolchains")

_RUST_TOOLCHAIN = "@rules_rust//rust:toolchain_type"
_CARGO_TOOLCHAIN = "@rules_rust//cargo:toolchain_type"
_PLATFORM = "//command_line_option:platforms"
_BOOTSTRAP = str(Label("@rules_rust//rust/private:bootstrap_setting"))
_SOURCE_STDLIB = str(Label("//rs/private:source_stdlib_building"))
_DEFAULT_ALLOCATOR_LIBRARY = str(Label("@rules_rust//rust/settings:default_allocator_library"))
_PACKAGE = "//rs/toolchains/tests:"
_EMPTY_STDLIB = "//rs/private:empty_stdlib"

_PPC64 = "powerpc64-unknown-linux-musl"
_CUSTOM_CARGO = str(Label(":custom-cargo"))
_CUSTOM_CARGO_FILES = str(Label(":custom_cargo"))

def _fixture_component_label(label):
    """Resolves default components, with empty standard libraries.

    The extension declares no repositories for vendored versions, so the
    standard library of every triple a map omits would refer to a
    nonexistent one. The sparse map still decides which triples are
    eligible; only the payloads it omits are replaced, which keeps the
    fixtures analyzable everywhere and their dependencies queryable.
    """
    if label.startswith("@rust_stdlib_") or label.startswith("@rustc_src_"):
        return Label(_EMPTY_STDLIB)
    return rust_toolchain_component_label(label)

def declare_vendored_toolchains(name, version, rust_std, **kwargs):
    """Declares toolchains whose components all come from this package.

    Args:
        name: Declaration name.
        version: Rust version, unknown to the toolchains extension.
        rust_std: Standard-library label or map.
        **kwargs: Other `declare_rustc_toolchains` arguments.
    """
    declare_rustc_toolchains(
        name = name,
        version = version,
        exec_triples = ["x86_64-unknown-linux-gnu"],
        rustc = _CUSTOM_CARGO,
        rust_doc = _CUSTOM_CARGO,
        rustc_lib = _CUSTOM_CARGO_FILES,
        cargo = _CUSTOM_CARGO_FILES,
        clippy_driver = _CUSTOM_CARGO,
        cargo_clippy = _CUSTOM_CARGO,
        rust_objcopy = _CUSTOM_CARGO,
        rust_lld = _CUSTOM_CARGO,
        rust_std = rust_std,
        component_label = _fixture_component_label,
        **kwargs,
    )

_ResolvedToolchains = provider(fields = ["rust", "cargo"])

def _resolved_toolchain_impl(ctx):
    return [_ResolvedToolchains(
        rust = ctx.toolchains[_RUST_TOOLCHAIN],
        cargo = ctx.toolchains[_CARGO_TOOLCHAIN],
    )]

_resolved_toolchain = rule(
    implementation = _resolved_toolchain_impl,
    toolchains = [_RUST_TOOLCHAIN, _CARGO_TOOLCHAIN],
)

def _selection_test_impl(ctx):
    env = analysistest.begin(ctx)
    resolved = analysistest.target_under_test(env)[_ResolvedToolchains]
    toolchain = resolved.rust
    asserts.equals(env, ctx.attr.expected_triple, toolchain.target_triple.str)
    if toolchain.target_triple.arch in ("bpfel", "bpfeb"):
        asserts.equals(env, None, toolchain.rustc_sysroot)
    else:
        sysroot = toolchain.rustc_sysroot
        asserts.true(env, sysroot.anchor.is_source)
        libdir = sysroot.anchor.dirname + "/lib/rustlib/" + ctx.attr.expected_triple + "/lib"
        asserts.true(env, any([f.dirname == libdir and f.basename.startswith("libcore-") for f in sysroot.rust_std.to_list()]))
    asserts.equals(env, ctx.attr.expected_exec_triple, toolchain.exec_triple.str)
    asserts.equals(env, ctx.attr.expected_edition, toolchain.default_edition)
    asserts.equals(env, ctx.attr.expected_bootstrap, toolchain._bootstrapping)
    asserts.equals(env, ctx.attr.expected_linker_preference, toolchain.linker_preference or "")
    asserts.equals(env, ctx.attr.expected_linker, toolchain.linker.basename if toolchain.linker else "")
    asserts.equals(env, ctx.attr.expected_dlltool, toolchain.dlltool.basename if toolchain.dlltool else "")
    asserts.equals(env, ctx.attr.expected_flags, toolchain.extra_rustc_flags)
    asserts.equals(env, None, toolchain.cargo)
    asserts.equals(env, ctx.attr.expected_cargo, resolved.cargo.cargo.basename)
    if ctx.attr.expected_cargo == "custom-cargo":
        asserts.true(env, "custom-cargo-version" in [f.basename for f in resolved.cargo.all_files.to_list()])
    for tc in [toolchain, resolved.cargo]:
        asserts.equals(env, "1.92.0", tc.version)
        asserts.equals(env, "stable", tc.channel)
        asserts.equals(env, "", tc.iso_date)
    return analysistest.end(env)

def _selection_test(triple, bootstrap = False, exec_triple = "x86_64-unknown-linux-gnu"):
    return analysistest.make(
        _selection_test_impl,
        attrs = {
            "expected_triple": attr.string(default = triple),
            "expected_exec_triple": attr.string(default = exec_triple),
            "expected_edition": attr.string(default = "2024"),
            "expected_bootstrap": attr.bool(default = bootstrap),
            "expected_linker": attr.string(),
            "expected_dlltool": attr.string(),
            "expected_linker_preference": attr.string(),
            "expected_cargo": attr.string(default = "custom-cargo"),
            "expected_flags": attr.string_list(),
        },
        config_settings = {
            _PLATFORM: str(Label("//rs/platforms:" + triple)),
            _BOOTSTRAP: bootstrap,
            # Analyze BPF toolchain selection without building its source stdlib.
            _SOURCE_STDLIB: True,
            "//command_line_option:extra_execution_platforms": [str(Label("//rs/platforms:" + exec_triple))],
            "//command_line_option:extra_toolchains": [
                str(Label(_PACKAGE + "narrow_linux_x86_64_1_92_0_cargo")),
                str(Label(_PACKAGE + "narrow_linux_x86_64_to_non_bpf_targets_1_92_0")),
                str(Label(_PACKAGE + "narrow_linux_x86_64_to_non_bpf_targets_1_92_0_bootstrap")),
                str(Label(_PACKAGE + "narrow_linux_x86_64_to_uefi_targets_1_92_0")),
                str(Label(_PACKAGE + "narrow_linux_x86_64_to_uefi_targets_1_92_0_bootstrap")),
                str(Label(_PACKAGE + "narrow_linux_x86_64_to_bpf_targets_1_92_0")),
            ],
        },
    )

_musl_test = _selection_test("x86_64-unknown-linux-musl")
_aarch64_musl_test = _selection_test("aarch64-unknown-linux-musl")
_aarch64_exec_test = _selection_test("aarch64-unknown-linux-musl", exec_triple = "aarch64-unknown-linux-gnu")
_gnu_test = _selection_test("x86_64-unknown-linux-gnu")
_musl_bootstrap_test = _selection_test("x86_64-unknown-linux-musl", bootstrap = True)
_gnu_bootstrap_test = _selection_test("x86_64-unknown-linux-gnu", bootstrap = True)
_bpfel_test = _selection_test("bpfel-unknown-none")
_bpfeb_test = _selection_test("bpfeb-unknown-none")
_thumbv6m_test = _selection_test("thumbv6m-none-eabi")
_riscv32imac_test = _selection_test("riscv32imac-unknown-none-elf")
_x86_64_none_test = _selection_test("x86_64-unknown-none")
_uefi_test = _selection_test("x86_64-unknown-uefi")
_aarch64_uefi_test = _selection_test("aarch64-unknown-uefi")
_uefi_bootstrap_test = _selection_test("x86_64-unknown-uefi", bootstrap = True)
_windows_gnu_test = _selection_test("x86_64-pc-windows-gnu")
_windows_gnullvm_test = _selection_test("x86_64-pc-windows-gnullvm")
_windows_msvc_test = _selection_test("x86_64-pc-windows-msvc")
_windows_msvc_bootstrap_test = _selection_test("x86_64-pc-windows-msvc", bootstrap = True)

_OptionalToolchain = provider(fields = ["rust", "cargo"])

def _optional_toolchain_impl(ctx):
    return [_OptionalToolchain(rust = ctx.toolchains[_RUST_TOOLCHAIN], cargo = ctx.toolchains[_CARGO_TOOLCHAIN])]

_optional_toolchain = rule(
    implementation = _optional_toolchain_impl,
    toolchains = [
        config_common.toolchain_type(_RUST_TOOLCHAIN, mandatory = False),
        config_common.toolchain_type(_CARGO_TOOLCHAIN, mandatory = False),
    ],
)

def _default_targets_test_impl(ctx):
    env = analysistest.begin(ctx)
    resolved = analysistest.target_under_test(env)[_OptionalToolchain]
    toolchain = resolved.rust
    if ctx.attr.expected_cargo:
        asserts.equals(env, ctx.attr.expected_cargo, resolved.cargo.cargo.basename if resolved.cargo else "none")
    elif ctx.attr.expected_triple:
        asserts.equals(env, ctx.attr.expected_triple, toolchain.target_triple.str)
        asserts.equals(env, ctx.attr.expected_edition, toolchain.default_edition)
    else:
        # No registered toolchain can build this target.
        asserts.equals(env, None, toolchain)
    return analysistest.end(env)

def _default_targets_test(triple, toolchain = "default_targets_linux_x86_64_to_non_bpf_targets_1_92_0", edition = "2015", source_stdlib = False):
    config_settings = {
        _PLATFORM: str(Label("//rs/platforms:" + triple)),
        "//command_line_option:extra_execution_platforms": [str(Label("//rs/platforms:x86_64-unknown-linux-gnu"))],
        "//command_line_option:extra_toolchains": [
            str(Label(_PACKAGE + toolchain)),
        ],
        # Resolve toolchains without a C/C++ allocator library for the target.
        _DEFAULT_ALLOCATOR_LIBRARY: str(Label("@rules_rust//rust/private/cc:empty")),
    }
    if source_stdlib:
        config_settings[_SOURCE_STDLIB] = True
    return analysistest.make(
        _default_targets_test_impl,
        attrs = {
            "expected_triple": attr.string(),
            "expected_edition": attr.string(default = edition),
            "expected_cargo": attr.string(),
        },
        config_settings = config_settings,
    )

# Rust 1.92.0 publishes the x86_64-unknown-none standard library but not the
# powerpc64-unknown-linux-musl one. Bare-metal targets need no target libc.
_default_targets_published_test = _default_targets_test("x86_64-unknown-none")
_default_targets_unpublished_test = _default_targets_test(_PPC64)

# The toolchains extension declares no Rust 1.91.0, and the vendored
# toolchain's standard-library map does not supply powerpc64-unknown-linux-musl.
_VENDORED_TOOLCHAIN = "vendored_linux_x86_64_to_non_bpf_targets_1_91_0"
_vendored_supplied_test = _default_targets_test("x86_64-unknown-none", _VENDORED_TOOLCHAIN, "2018")
_vendored_unsupplied_test = _default_targets_test(_PPC64, _VENDORED_TOOLCHAIN, "2018")

# A standard-library map does not limit the other triples, which fall back to
# the generated (or injected) standard-library repositories.
_partial_map_fallback_test = _default_targets_test("aarch64-unknown-none", "partial_map_linux_x86_64_to_non_bpf_targets_1_92_0", "2021")

# The vendored toolchain can still build a tier 3 standard library from source.
_vendored_source_stdlib_test = _default_targets_test("aarch64-unknown-freebsd", _VENDORED_TOOLCHAIN, "2018", source_stdlib = True)

# The vendored Cargo toolchain serves the shared triples, including prebuilt
# ones its sparse standard-library map omits.
_vendored_cargo_test = _default_targets_test("aarch64-unknown-none", "vendored_linux_x86_64_1_91_0_cargo")

# Toolchains for powerpc64-unknown-linux-musl are registered under their own
# names, so the other registrations never match it, and Cargo serves it only
# with the compiler from its release.
_vendored_unpaired_cargo_test = _default_targets_test(_PPC64, "vendored_linux_x86_64_1_91_0_cargo")
_vendored_ppc64_shared_cargo_test = _default_targets_test(_PPC64, "vendored_ppc64_linux_x86_64_1_89_0_cargo")
_vendored_ppc64_shared_rustc_test = _default_targets_test(_PPC64, "vendored_ppc64_linux_x86_64_to_non_bpf_targets_1_89_0")
_vendored_paired_cargo_test = _default_targets_test(_PPC64, "cargo_vendored_ppc64_linux_x86_64_1_89_0_to_powerpc64_unknown_linux_musl")
_vendored_ppc64_rustc_test = _default_targets_test(_PPC64, "rustc_vendored_ppc64_linux_x86_64_1_89_0_to_powerpc64_unknown_linux_musl", "2021")

# An unset standard-library map entry still allows source builds.
_vendored_source_only_test = _default_targets_test("aarch64-unknown-freebsd", "vendored_source_only_linux_x86_64_to_non_bpf_targets_1_90_0", "2024", source_stdlib = True)

def _manual_pair_test_impl(ctx):
    env = analysistest.begin(ctx)
    resolved = analysistest.target_under_test(env)[_OptionalToolchain]
    asserts.equals(env, "1.85.0", resolved.rust.version if resolved.rust else "none")
    asserts.equals(env, "1.85.0", resolved.cargo.version if resolved.cargo else "none")
    return analysistest.end(env)

def _manual_pair_test(bootstrap):
    return analysistest.make(
        _manual_pair_test_impl,
        config_settings = {
            _PLATFORM: str(Label("//rs/platforms:" + _PPC64)),
            _BOOTSTRAP: bootstrap,
            "//command_line_option:extra_execution_platforms": [str(Label("//rs/platforms:x86_64-unknown-linux-gnu"))],
            "//command_line_option:extra_toolchains": [str(Label("//rs/toolchains/tests/manual_pair:all"))],
            _DEFAULT_ALLOCATOR_LIBRARY: str(Label("@rules_rust//rust/private/cc:empty")),
        },
    )

# Registering manual_pair with `:all` selects its `cargo` and `rustc`
# toolchains (Rust 1.85.0), not the generated ones for powerpc64-unknown-linux-musl
# (Rust 1.96.1), whose names would otherwise sort before or between them,
# also while bootstrapping.
_manual_pair_ordinary_test = _manual_pair_test(bootstrap = False)
_manual_pair_bootstrap_test = _manual_pair_test(bootstrap = True)

def _equals_test_impl(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, ctx.attr.expected, ctx.attr.actual)
    return unittest.end(env)

_equals_test = unittest.make(
    _equals_test_impl,
    attrs = {
        "actual": attr.string_list(),
        "expected": attr.string_list(),
    },
)

def _separate_registrations(toolchain_suffix):
    """Lists declarations with separate registrations, in `:all` order.

    Args:
        toolchain_suffix: Selects Cargo or rustc toolchains.

    Returns:
        Declaration prefixes of the selected registrations, sorted by name.
    """
    return [
        str(rule["toolchain"]).rpartition(":")[2].removesuffix(toolchain_suffix)
        for _, rule in sorted(native.existing_rules().items())
        if rule["kind"] == "toolchain" and "powerpc64_unknown_linux_musl" in rule["name"] and str(rule["toolchain"]).endswith(toolchain_suffix)
    ]

def _analyze_declarations_impl(_ctx):
    return []

_analyze_declarations = rule(
    implementation = _analyze_declarations_impl,
    attrs = {"targets": attr.label_list()},
)

def _analysis_test_impl(ctx):
    env = analysistest.begin(ctx)
    return analysistest.end(env)

def _analysis_test(triple):
    return analysistest.make(
        _analysis_test_impl,
        config_settings = {_PLATFORM: str(Label("//rs/platforms:" + triple))},
    )

# Every declaration analyzes on each supported host platform.
_x86_64_linux_analysis_test = _analysis_test("x86_64-unknown-linux-gnu")
_x86_64_macos_analysis_test = _analysis_test("x86_64-apple-darwin")
_aarch64_macos_analysis_test = _analysis_test("aarch64-apple-darwin")
_x86_64_windows_analysis_test = _analysis_test("x86_64-pc-windows-msvc")
_aarch64_windows_analysis_test = _analysis_test("aarch64-pc-windows-msvc")

def declare_rustc_toolchains_test_suite(name):
    """Checks target-triple restrictions and analysis on unsupported platforms.

    Args:
        name: Test suite name.
    """
    declare_rustc_toolchains(
        name = "narrow",
        version = "1.92.0",
        edition = "2024",
        extra_rustc_flags = {"x86_64-unknown-uefi": ["--cfg=custom_uefi"]},
        cargo = {"x86_64-unknown-linux-gnu": ":custom_cargo"},
        exec_triples = ["x86_64-unknown-linux-gnu"],
        target_triples = [
            "x86_64-unknown-linux-musl",
            "aarch64-unknown-linux-musl",
            "bpfel-unknown-none",
            "thumbv6m-none-eabi",
            "riscv32imac-unknown-none-elf",
            "x86_64-unknown-none",
            "x86_64-unknown-uefi",
            "aarch64-unknown-uefi",
            "x86_64-pc-windows-gnu",
            "x86_64-pc-windows-gnullvm",
            "x86_64-pc-windows-msvc",
        ],
    )
    declare_rustc_toolchains(
        name = "source_only",
        version = "1.92.0",
        exec_triples = ["x86_64-unknown-linux-gnu"],
        target_triples = ["bpfeb-unknown-none"],
    )
    declare_rustc_toolchains(
        name = "default_targets",
        version = "1.92.0",
        edition = "2015",
        exec_triples = ["x86_64-unknown-linux-gnu"],
    )
    declare_vendored_toolchains(name = "vendored", version = "1.91.0", edition = "2018", rust_std = {"x86_64-unknown-none": _EMPTY_STDLIB})
    declare_vendored_toolchains(name = "vendored_ppc64", version = "1.89.0", rust_std = {_PPC64: _EMPTY_STDLIB})
    declare_rustc_toolchains(
        name = "partial_map",
        version = "1.92.0",
        exec_triples = ["x86_64-unknown-linux-gnu"],
        rust_std = {"x86_64-unknown-none": _EMPTY_STDLIB},
    )

    # A single standard-library label is no evidence that it covers
    # powerpc64-unknown-linux-musl.
    declare_vendored_toolchains(name = "opaque", version = "1.85.0", rust_std = _EMPTY_STDLIB)

    # A sparse map that omits the tier 3 triples and leaves an optional
    # entry unset.
    declare_vendored_toolchains(
        name = "vendored_source_only",
        version = "1.90.0",
        edition = "2024",
        rust_std = {"x86_64-unknown-none": _EMPTY_STDLIB, _PPC64: None},
    )

    # Declarations whose generated names could overlap, and other target
    # sequences, still load.
    declare_rustc_toolchains(
        name = "default_targets_cargo",
        version = "1.92.0",
        exec_triples = ["x86_64-unknown-linux-gnu"],
    )
    declare_rustc_toolchains(
        name = "tuple_targets",
        version = "1.92.0",
        exec_triples = ["x86_64-unknown-linux-gnu"],
        target_triples = ("x86_64-unknown-linux-musl",),
    )

    # Overlapping target lists register each triple once.
    declare_vendored_toolchains(
        name = "overlapping",
        version = "1.86.0",
        rust_std = {_PPC64: _EMPTY_STDLIB},
        target_triples = ["x86_64-unknown-linux-musl", _PPC64] + [_PPC64, "aarch64-unknown-linux-musl"],
    )

    # A name that extends another declaration's name and execution platform.
    # The two releases' Cargo and compiler registrations must still sort alike.
    declare_vendored_toolchains(name = "paired", version = "1.88.0", rust_std = {_PPC64: _EMPTY_STDLIB})
    declare_vendored_toolchains(name = "paired_linux_x86_64_1", version = "1.87.0", rust_std = {_PPC64: _EMPTY_STDLIB})

    _analyze_declarations(
        name = "analyze_declarations",
        targets = [":" + target for target in native.existing_rules()],
        tags = ["manual"],
    )

    # Only the declarations whose rust_std maps supply the triple.
    separate_declarations = [
        "overlapping_linux_x86_64_1_86_0",
        "paired_linux_x86_64_1_88_0",
        "paired_linux_x86_64_1_linux_x86_64_1_87_0",
        "vendored_ppc64_linux_x86_64_1_89_0",
    ]
    _equals_test(
        name = "separate_registrations_test",
        actual = sorted([rule for rule in native.existing_rules() if "powerpc64_unknown_linux_musl" in rule]),
        expected = sorted([
            kind + "_" + declaration + "_to_powerpc64_unknown_linux_musl"
            for declaration in separate_declarations
            for kind in ["cargo", "rustc", "~bootstrap"]
        ]),
    )

    # `:all` registers toolchains in name order, so Cargo and rustc
    # registrations must list the declarations in the same order.
    _equals_test(
        name = "separate_registration_order_test",
        actual = _separate_registrations("_cargo_toolchain"),
        expected = _separate_registrations("_rust_toolchain"),
    )
    _equals_test(
        name = "separate_registration_declarations_test",
        actual = _separate_registrations("_rust_toolchain"),
        expected = separate_declarations,
    )
    _resolved_toolchain(name = "resolved_toolchain", tags = ["manual"])
    _optional_toolchain(name = "optional_toolchain", tags = ["manual"])
    _manual_pair_ordinary_test(name = "manual_pair_test", target_under_test = ":optional_toolchain")
    _manual_pair_bootstrap_test(name = "manual_pair_bootstrap_test", target_under_test = ":optional_toolchain")
    tests = [
        ":manual_pair_test",
        ":manual_pair_bootstrap_test",
        ":separate_registrations_test",
        ":separate_registration_order_test",
        ":separate_registration_declarations_test",
    ]

    for test_name, test_rule, kwargs in [
        ("musl", _musl_test, {}),
        ("aarch64_musl", _aarch64_musl_test, {}),
        ("aarch64_exec_fallback", _aarch64_exec_test, {"expected_edition": "2021", "expected_cargo": "cargo"}),
        ("gnu_fallback", _gnu_test, {"expected_edition": "2021", "expected_cargo": "cargo"}),
        ("musl_bootstrap", _musl_bootstrap_test, {}),
        ("gnu_bootstrap_fallback", _gnu_bootstrap_test, {"expected_edition": "2021", "expected_cargo": "cargo"}),
        ("bpfel", _bpfel_test, {"expected_linker": "bpf-linker", "expected_linker_preference": "rust"}),
        ("bpfeb_fallback", _bpfeb_test, {"expected_edition": "2021", "expected_cargo": "cargo", "expected_linker": "bpf-linker", "expected_linker_preference": "rust"}),
        ("thumbv6m", _thumbv6m_test, {"expected_linker": "rust-lld"}),
        ("riscv32imac", _riscv32imac_test, {"expected_linker": "rust-lld"}),
        ("x86_64_none", _x86_64_none_test, {"expected_linker": "rust-lld"}),
        ("uefi", _uefi_test, {"expected_linker": "rust-lld", "expected_linker_preference": "rust", "expected_flags": ["--cfg=custom_uefi", "-Cdebuginfo=0", "-Clink-arg=/DEBUG:none"]}),
        ("uefi_bootstrap", _uefi_bootstrap_test, {"expected_linker": "rust-lld", "expected_linker_preference": "rust", "expected_flags": ["--cfg=custom_uefi", "-Cdebuginfo=0", "-Clink-arg=/DEBUG:none"]}),
        ("aarch64_uefi", _aarch64_uefi_test, {"expected_linker": "rust-lld", "expected_linker_preference": "rust", "expected_flags": ["-Cdebuginfo=0", "-Clink-arg=/DEBUG:none"]}),
        ("windows_gnu", _windows_gnu_test, {"expected_dlltool": "llvm-dlltool"}),
        ("windows_gnullvm", _windows_gnullvm_test, {}),
        ("windows_msvc", _windows_msvc_test, {}),
        ("windows_msvc_bootstrap", _windows_msvc_bootstrap_test, {}),
    ]:
        test_rule(
            name = test_name + "_test",
            target_under_test = ":resolved_toolchain",
            **kwargs,
        )
        tests.append(":" + test_name + "_test")

    for test_name, test_rule, kwargs in [
        ("default_targets_published", _default_targets_published_test, {"expected_triple": "x86_64-unknown-none"}),
        ("default_targets_unpublished", _default_targets_unpublished_test, {}),
        ("vendored_supplied", _vendored_supplied_test, {"expected_triple": "x86_64-unknown-none"}),
        ("vendored_unsupplied", _vendored_unsupplied_test, {}),
        ("vendored_source_stdlib", _vendored_source_stdlib_test, {"expected_triple": "aarch64-unknown-freebsd"}),
        ("vendored_cargo", _vendored_cargo_test, {"expected_cargo": "custom-cargo"}),
        ("vendored_unpaired_cargo", _vendored_unpaired_cargo_test, {"expected_cargo": "none"}),
        ("vendored_paired_cargo", _vendored_paired_cargo_test, {"expected_cargo": "custom-cargo"}),
        ("vendored_ppc64_shared_cargo", _vendored_ppc64_shared_cargo_test, {"expected_cargo": "none"}),
        ("vendored_ppc64_shared_rustc", _vendored_ppc64_shared_rustc_test, {}),
        ("vendored_ppc64_rustc", _vendored_ppc64_rustc_test, {"expected_triple": _PPC64}),
        ("partial_map_fallback", _partial_map_fallback_test, {"expected_triple": "aarch64-unknown-none"}),
        ("vendored_source_only", _vendored_source_only_test, {"expected_triple": "aarch64-unknown-freebsd"}),
    ]:
        test_rule(
            name = test_name + "_test",
            target_under_test = ":optional_toolchain",
            **kwargs,
        )
        tests.append(":" + test_name + "_test")

    for test_name, test_rule in [
        # Kept under its original name.
        ("unsupported_platform", _x86_64_linux_analysis_test),
        ("x86_64_macos_analysis", _x86_64_macos_analysis_test),
        ("aarch64_macos_analysis", _aarch64_macos_analysis_test),
        ("x86_64_windows_analysis", _x86_64_windows_analysis_test),
        ("aarch64_windows_analysis", _aarch64_windows_analysis_test),
    ]:
        test_rule(
            name = test_name + "_test",
            target_under_test = ":analyze_declarations",
        )
        tests.append(":" + test_name + "_test")
    native.test_suite(name = name, tests = tests)

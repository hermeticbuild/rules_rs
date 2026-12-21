"""Definitions for declaring Rust compiler toolchains."""

load("@rules_rust//cargo:cargo_toolchain.bzl", "cargo_toolchain")
load("@rules_rust//rust:rust_toolchain.bzl", "rust_toolchain")
load("@rules_rust//rust/platform:triple.bzl", _parse_triple = "triple")
load("@rust_toolchain_labels//:defs.bzl", "rust_stdlib_target_triples", "rust_toolchain_component_label")
load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES", "RELEASE_DEPENDENT_TARGET_TRIPLES", "SUPPORTED_EXEC_TRIPLES", "SUPPORTED_TIER_3_TRIPLES")
load("//rs/private:bpf_linker_repository.bzl", "bpf_linker_binary_name", "bpf_linker_repository_name")
load("//rs/toolchains:toolchain_utils.bzl", "rust_channel", "sanitize_triple", "sanitize_version")

def _rustc_flags_to_select(rustc_flags_by_triple):
    return select(
        {"@rules_rs//rs/platforms/config:" + triple: flags for triple, flags in rustc_flags_by_triple.items()} |
        {"//conditions:default": []},
    )

def _component(component, triple, default):
    component = component.get(triple) if type(component) == "dict" else component
    return component or rust_toolchain_component_label(default)

def _default_target_triples(version, rust_std):
    """Returns the default target triples for a declaration."""

    # Include release-dependent triples only with evidence of a standard
    # library: the extension declared one for this version, or a rust_std
    # dictionary supplies one. A single rust_std label says nothing about
    # which triples it covers.
    if rust_std and type(rust_std) != "dict":
        supplied = {}
        published = []
    else:
        supplied = rust_std or {}
        published = rust_stdlib_target_triples(version) or []
    return [
        triple
        for triple in ALL_TARGET_TRIPLES
        if triple not in RELEASE_DEPENDENT_TARGET_TRIPLES or supplied.get(triple) or triple in published
    ]

def generated_target_triples(version, target_triples):
    """Returns the target triples that the toolchains of an extension support.

    Default components come from the toolchains extension that rules_rs uses,
    also for a toolchain that another extension generates. Leave out release-dependent
    triples whose standard library that extension does not declare,
    so that toolchain resolution falls through to another toolchain.

    TODO(https://github.com/hermeticbuild/rules_rs/issues/451): Use the
    components of the generating extension.

    Args:
        version: Rust version of the toolchains.
        target_triples: Triples whose standard library the generating extension
            declares.
    """
    published = rust_stdlib_target_triples(version) or []
    return [
        triple
        for triple in target_triples
        if triple not in RELEASE_DEPENDENT_TARGET_TRIPLES or triple in published
    ]

def declare_rustc_toolchains(
        name,
        *,
        version,
        edition = "2021",
        rustc = None,
        exec_triples = SUPPORTED_EXEC_TRIPLES,
        target_triples = None,
        extra_rustc_flags = {},
        extra_exec_rustc_flags = {},
        rust_doc = None,
        rustc_lib = None,
        cargo = None,
        clippy_driver = None,
        cargo_clippy = None,
        rust_objcopy = None,
        rust_lld = None,
        bpf_linker = None,
        rust_std = None):
    """Declares Rust compiler and Cargo toolchains from the same release.

    Register the generated toolchain targets before default toolchains when
    these toolchains should take precedence for their supported target triples.

    Args:
      name: Target-name prefix for separately declared toolchains.
      version: Rust compiler version.
      edition: Default Rust edition; defaults to 2021.
      rustc: Optional compiler label or labels keyed by execution triple.
      exec_triples: Supported execution triples; defaults to compiler dictionary
        keys or all supported execution triples.
      target_triples: Nonempty list of supported target triples. Generated
        toolchains only match these target triples. Defaults to all supported
        triples, except that powerpc64-unknown-linux-musl is included only
        when the toolchains extension declares its standard library for this
        version or a `rust_std` dictionary supplies it.
      extra_rustc_flags: Additional compiler flags keyed by target triple.
      extra_exec_rustc_flags: Additional compiler flags keyed by execution triple.
      rust_doc: Optional rustdoc label or labels keyed by execution triple.
      rustc_lib: Optional compiler-library label or labels keyed by execution triple.
      cargo: Optional Cargo label or labels keyed by execution triple.
      clippy_driver: Optional clippy-driver label or labels keyed by execution triple.
      cargo_clippy: Optional cargo-clippy label or labels keyed by execution triple.
      rust_objcopy: Optional rust-objcopy label or labels keyed by execution triple.
      rust_lld: Optional rust-lld label or labels keyed by execution triple. Links bare-metal
        (`@platforms//os:none`) and wasm targets.
      bpf_linker: Optional bpf-linker label or labels keyed by execution triple.
      rust_std: Optional standard-library label or labels keyed by target triple.
    """
    if target_triples == None:
        target_triples = _default_target_triples(version, rust_std)
    if not target_triples:
        fail("target_triples must not be empty")

    if type(rustc) == "dict":
        for exec_triple in rustc:
            if exec_triple not in SUPPORTED_EXEC_TRIPLES:
                fail("unsupported Rust execution triple: %s" % exec_triple)
        exec_triples = rustc.keys()

    version_key = sanitize_version(version)
    channel = rust_channel(version)
    base_version, _, iso_date = version.partition("/")

    rust_std_label = name + "_rust_std"
    rust_std_select = {}
    source_stdlib_select = {}
    target_triple_select = {}
    for target_triple in target_triples:
        config_label = "@rules_rs//rs/platforms/config:" + target_triple
        if target_triple in SUPPORTED_TIER_3_TRIPLES:
            source_stdlib_select[config_label] = "@rules_rs//rs/private:empty_stdlib"
            default_rust_std = "@rustc_src_" + version_key + "//src:rust_std"
        else:
            default_rust_std = "@rust_stdlib_%s_%s//:rust_std-%s" % (sanitize_triple(target_triple), version_key, target_triple)
        rust_std_select[config_label] = _component(rust_std, target_triple, default_rust_std)
        target_triple_select[config_label] = target_triple

    target_triples_label = name + "_target_triples"
    native.alias(
        name = target_triples_label,
        actual = select({config: config for config in target_triple_select} | {
            # When no declared triple matches, this config_setting is false.
            "//conditions:default": "@rules_rs//rs/platforms/config:" + target_triples[0],
        }),
    )

    # Allow wildcard analysis outside target_triples. The target_settings on
    # each toolchain prevent these defaults from being used for compilation.
    rust_std_select["//conditions:default"] = "@rules_rs//rs/private:empty_stdlib"
    target_triple_select["//conditions:default"] = target_triples[0]

    native.alias(
        name = rust_std_label,
        actual = select(rust_std_select),
    )
    toolchain_rust_std = rust_std_label
    if source_stdlib_select:
        # An alias defers triple matching until a source stdlib build.
        source_stdlib_label = name + "_source_stdlib"
        native.alias(
            name = source_stdlib_label,
            actual = select(source_stdlib_select | {"//conditions:default": rust_std_label}),
        )
        toolchain_rust_std = select({
            "@rules_rs//rs/private:source_stdlib_building_enabled": source_stdlib_label,
            "//conditions:default": rust_std_label,
        })

    dsymutil = select({
        "@platforms//os:macos": "@llvm//tools:dsymutil",
        "@platforms//os:ios": "@llvm//tools:dsymutil",
        "//conditions:default": None,
    })

    target_settings = [target_triples_label, "@rules_rust//rust/toolchain/channel:" + channel]
    for triple in exec_triples:
        exec_triple = _parse_triple(triple)
        triple_suffix = exec_triple.system + "_" + exec_triple.arch

        rustc_repo_label = "@rustc_{}_{}//:".format(triple_suffix, version_key)
        cargo_repo_label = "@cargo_{}_{}//:".format(triple_suffix, version_key)
        clippy_repo_label = "@clippy_{}_{}//:".format(triple_suffix, version_key)
        lld_label = _component(rust_lld, triple, rustc_repo_label + "rust-lld")

        toolchain_prefix = name + "_" + triple_suffix + "_" + version_key
        rust_toolchain_name = toolchain_prefix + "_rust_toolchain"
        exec_compatible_with = [
            "@platforms//os:" + exec_triple.system,
            "@platforms//cpu:" + exec_triple.arch,
        ]

        cargo_toolchain(
            name = toolchain_prefix + "_cargo_toolchain",
            cargo = _component(cargo, triple, cargo_repo_label + "cargo"),
            channel = channel,
            iso_date = iso_date,
            tags = ["manual", "rust_version=" + version],
            version = base_version,
            visibility = ["//visibility:public"],
        )
        native.toolchain(
            name = toolchain_prefix + "_cargo",
            exec_compatible_with = exec_compatible_with,
            target_settings = target_settings,
            toolchain = toolchain_prefix + "_cargo_toolchain",
            toolchain_type = "@rules_rust//cargo:toolchain_type",
            visibility = ["//visibility:public"],
        )

        rust_toolchain_kwargs = dict(
            rust_doc = _component(rust_doc, triple, rustc_repo_label + "rustdoc"),
            rustc = _component(rustc, triple, rustc_repo_label + "rustc"),
            channel = channel,
            iso_date = iso_date,
            version = base_version,
            clippy_driver = _component(clippy_driver, triple, clippy_repo_label + "clippy_driver_bin"),
            cargo_clippy = _component(cargo_clippy, triple, clippy_repo_label + "cargo_clippy_bin"),
            dlltool = select({
                "@llvm//constraints/windows/abi:gnu": "@llvm//tools:llvm-dlltool",
                "//conditions:default": None,
            }),
            llvm_cov = "@llvm//tools:llvm-cov",
            llvm_profdata = "@llvm//tools:llvm-profdata",
            linker = select({
                # Bare-metal targets link with the bundled rust-lld, as the Rust target specs do.
                # The BPF toolchains below set their own linker.
                "@platforms//os:uefi": lld_label,
                "@platforms//os:none": lld_label,
                "@platforms//cpu:wasm32": lld_label,
                "@platforms//cpu:wasm64": lld_label,
                "//conditions:default": None,
            }),
            linker_type = "direct",
            rust_objcopy = _component(rust_objcopy, triple, rustc_repo_label + "rust-objcopy"),
            rustc_lib = _component(rustc_lib, triple, rustc_repo_label + "rustc_lib"),
            allocator_library = None,
            global_allocator_library = None,
            binary_ext = select({
                "@rules_rs//rs/platforms/config:wasm32-unknown-emscripten": ".js",
                "@platforms//cpu:wasm32": ".wasm",
                "@platforms//cpu:wasm64": ".wasm",
                "@platforms//os:emscripten": ".js",
                "@platforms//os:uefi": ".efi",
                "@platforms//os:windows": ".exe",
                "//conditions:default": "",
            }),
            staticlib_ext = select({
                "@llvm//constraints/windows/abi:gnu": ".a",
                "@llvm//constraints/windows/abi:gnullvm": ".a",
                "@llvm//constraints/windows/abi:msvc": ".lib",
                "@platforms//os:emscripten": ".js",
                "@platforms//os:uefi": ".lib",
                "//conditions:default": ".a",
            }),
            dylib_ext = select({
                "@rules_rs//rs/platforms/config:wasm32-unknown-emscripten": ".js",
                "@platforms//cpu:wasm32": ".wasm",
                "@platforms//cpu:wasm64": ".wasm",
                "@platforms//os:android": ".so",
                "@platforms//os:emscripten": ".js",
                "@platforms//os:fuchsia": ".so",
                "@platforms//os:ios": ".dylib",
                "@platforms//os:macos": ".dylib",
                "@platforms//os:nixos": ".so",
                "@platforms//os:uefi": "",  # UEFI doesn't have dynamic linking
                "@platforms//os:windows": ".dll",
                "//conditions:default": ".so",
            }),
            stdlib_linkflags = select({
                "@platforms//os:android": ["-ldl", "-llog"],
                "@platforms//os:freebsd": ["-lexecinfo", "-lpthread"],
                "@platforms//os:macos": ["-lSystem"],
                "@platforms//os:netbsd": ["-lpthread", "-lrt"],
                "@platforms//os:nixos": ["-ldl", "-lpthread"],
                "@platforms//os:openbsd": ["-lpthread"],
                "@platforms//os:ios": ["-lSystem", "-lobjc", "-Wl,-framework,Security", "-Wl,-framework,Foundation", "-lresolv"],
                "@llvm//constraints/windows/abi:gnu": ["-lws2_32", "-luserenv", "-lbcrypt", "-lntdll", "-lsynchronization"],
                "@llvm//constraints/windows/abi:gnullvm": ["-lws2_32", "-luserenv", "-lbcrypt", "-lntdll", "-lsynchronization"],
                "@llvm//constraints/windows/abi:msvc": [
                    "advapi32.lib",
                    "ws2_32.lib",
                    "userenv.lib",
                    "Bcrypt.lib",
                ],
                "//conditions:default": [],
            }),
            default_edition = edition,
            extra_exec_rustc_flags = _rustc_flags_to_select(extra_exec_rustc_flags),
            extra_rustc_flags = _rustc_flags_to_select(extra_rustc_flags),
            exec_triple = triple,
            target_triple = select(target_triple_select),
            visibility = ["//visibility:public"],
            tags = ["manual", "rust_version=" + version],
        )

        # Keep linker_preference unset for ordinary targets. An explicit
        # "cc" requires a C/C++ toolchain even during analysis.
        bpf_kwargs = dict(
            linker = _component(bpf_linker, triple, "@%s//:%s" % (bpf_linker_repository_name(triple), bpf_linker_binary_name(triple))),
            linker_preference = "rust",
        )
        uefi_kwargs = dict(
            linker = lld_label,
            linker_preference = "rust",
            # UEFI has no C/C++ allocator shim or weak symbol support.
            allocator_library = "@rules_rust//rust/private/cc:empty",
            global_allocator_library = "@rules_rust//rust/private/cc:empty",
            # rustc embeds absolute paths in CodeView and PDBs even with --remap-path-prefix.
            extra_rustc_flags = rust_toolchain_kwargs["extra_rustc_flags"] + [
                "-Cdebuginfo=0",
                "-Clink-arg=/DEBUG:none",
            ],
        )

        for target_kind, bootstrapping, overrides in [
            ("non_bpf", False, {}),
            ("non_bpf", True, {}),
            ("bpf", False, bpf_kwargs),
            ("uefi", False, uefi_kwargs),
            ("uefi", True, uefi_kwargs),
        ]:
            bootstrap_suffix = "_bootstrap" if bootstrapping else ""
            bootstrap_setting = "@rules_rust//rust/private:" + ("bootstrapping" if bootstrapping else "bootstrapped")
            toolchain_suffix = "" if target_kind == "non_bpf" else "_" + target_kind
            toolchain_name = rust_toolchain_name + toolchain_suffix + bootstrap_suffix
            rust_toolchain(
                name = toolchain_name,
                bootstrapping = bootstrapping,
                dsymutil = dsymutil if target_kind == "non_bpf" and not bootstrapping else None,
                process_wrapper = "@rules_rust//util/process_wrapper" + (":bootstrap_process_wrapper" if bootstrapping else ""),
                rust_std = rust_std_label if bootstrapping else toolchain_rust_std,
                **(rust_toolchain_kwargs | overrides)
            )
            native.toolchain(
                name = name + "_{}_{}_to_{}_targets_{}{}".format(
                    exec_triple.system,
                    exec_triple.arch,
                    target_kind,
                    version_key,
                    bootstrap_suffix,
                ),
                exec_compatible_with = exec_compatible_with,
                target_settings = target_settings + [
                    "@rules_rs//rs/toolchains:" + target_kind + "_targets",
                    bootstrap_setting,
                ],
                toolchain = toolchain_name,
                toolchain_type = "@rules_rust//rust:toolchain_type",
                visibility = ["//visibility:public"],
            )

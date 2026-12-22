"""Definitions for declaring Rust compiler toolchains."""

load("@rules_rust//cargo:cargo_toolchain.bzl", "cargo_toolchain")
load("@rules_rust//rust:rust_toolchain.bzl", "rust_toolchain")
load("@rules_rust//rust/platform:triple.bzl", _parse_triple = "triple")
load("@rust_toolchain_labels//:defs.bzl", "rust_stdlib_target_triples", "rust_toolchain_component_label")
load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES", "SEPARATELY_REGISTERED_TARGET_TRIPLES", "SUPPORTED_EXEC_TRIPLES", "SUPPORTED_TIER_3_TRIPLES", "triple_to_rust_constraint_set")
load("//rs/private:bpf_linker_repository.bzl", "bpf_linker_binary_name", "bpf_linker_repository_name")
load("//rs/toolchains:toolchain_utils.bzl", "rust_channel", "sanitize_triple", "sanitize_version")

def _config_setting(triple):
    return Label("//rs/platforms/config:" + triple)

# rules_rust constraint values that a platform satisfies by default, without
# naming them.
_RULES_RUST_DEFAULT_CONSTRAINTS = [
    "@rules_rust//rust/platform:wasi_preview_1",
]

def _declare_caller_settings(name, triples):
    """Returns the config settings the caller's copy of rules_rust adds.

    Toolchains select on rules_rs's config settings, as crate repositories do.
    When this package sees a copy of rules_rust other than rules_rs's, a
    platform can also set this copy's constraints, which the rules this
    package's toolchains serve check. A platform that sets this copy's WASI
    Preview 2 alone still satisfies rules_rs's Preview 1 setting by default,
    so a triple with a default rules_rust constraint registers its toolchains
    only where this copy's value holds as well. Such a platform then matches
    no toolchain instead of compiling for Preview 1 behind rules that expect
    Preview 2.

    The setting declared here checks only this copy's values, apart from
    rules_rs's setting: a patched copy may alias its constraints to rules_rs's,
    and one config setting can't list the same constraint value twice.

    Args:
      name: Prefix for the names of the config settings declared here.
      triples: Target triples.

    Returns:
      A dict from each target triple that needs one to its config setting.
    """
    caller_settings = {}
    for triple in triples:
        constraints = [
            native.package_relative_label(c)
            for c in triple_to_rust_constraint_set(triple)
            if c in _RULES_RUST_DEFAULT_CONSTRAINTS and native.package_relative_label(c) != Label(c)
        ]
        if not constraints:
            continue
        setting_name = name + "_caller_" + sanitize_triple(triple)
        native.config_setting(
            name = setting_name,
            constraint_values = constraints,
            visibility = ["//visibility:public"],
        )
        caller_settings[triple] = native.package_relative_label(":" + setting_name)
    return caller_settings

def _rustc_flags_to_select(rustc_flags_by_triple):
    return select(
        {_config_setting(triple): flags for triple, flags in rustc_flags_by_triple.items()} |
        {"//conditions:default": []},
    )

def _component(component, triple, default, component_label):
    component = component.get(triple) if type(component) == "dict" else component
    return component or component_label(default)

def _default_target_triples(version, rust_std):
    """Returns the default target triples for a declaration."""

    # Include separately registered triples only with evidence of a standard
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
        if triple not in SEPARATELY_REGISTERED_TARGET_TRIPLES or supplied.get(triple) or triple in published
    ]

def _separate_registration_name(kind, toolchain_prefix, triple):
    """Returns the name of a separate registration.

    Registering a package with `:all` orders toolchains by name. Leading with
    the kind (`cargo`, `rustc` or `~bootstrap`) groups each kind's
    registrations and orders them by the key that follows, so Cargo and
    rustc registrations list declarations in the same order. It also sorts
    them after toolchains named `cargo` and `rustc` in the same package,
    which they must not displace: `~` sorts after letters, so a `rustc`
    toolchain without a bootstrapping constraint also stays ahead of the
    bootstrap registrations.
    """
    return kind + "_" + toolchain_prefix + "_to_" + sanitize_triple(triple)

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
        rust_std = None,
        component_label = None,
        rust_std_adapter = None):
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
        version or a `rust_std` dictionary supplies it. Toolchains for
        powerpc64-unknown-linux-musl are registered under their own names,
        `<kind>_<name>_<os>_<arch>_<version>_to_powerpc64_unknown_linux_musl`
        with `cargo`, `rustc` or `~bootstrap` as the kind. Registering a
        package with `:all` orders them by the name after the kind, so Cargo
        pairs with the compiler from its release, and after any toolchains
        named `cargo` and `rustc` in that package, in bootstrapping
        configurations too. The other generated toolchain names never match
        it.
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
      component_label: Optional function that converts the label string of a
        default component in the toolchains extension's repositories, such as
        `@rust_stdlib_<triple>_<version>//:rust_std-<triple>`, to a `Label`.
        Defaults to resolving it among the repositories of the toolchains
        extension that rules_rs uses. The toolchain repositories an extension
        generates pass `package_relative_label`, so their defaults resolve
        among that extension's own repositories.
      rust_std_adapter: Optional rule from `//rs/private:rust_std_adapter.bzl`
        that converts standard libraries from another copy of rules_rust.
    """
    if component_label == None:
        component_label = rust_toolchain_component_label
    if target_triples == None:
        target_triples = _default_target_triples(version, rust_std)

    # Deduplicate, preserving order: overlapping lists must not declare a
    # separate registration twice.
    target_triples = list({triple: None for triple in target_triples})
    if not target_triples:
        fail("target_triples must not be empty")
    shared_target_triples = [triple for triple in target_triples if triple not in SEPARATELY_REGISTERED_TARGET_TRIPLES]
    separate_target_triples = [triple for triple in target_triples if triple in SEPARATELY_REGISTERED_TARGET_TRIPLES]

    if type(rustc) == "dict":
        for exec_triple in rustc:
            if exec_triple not in SUPPORTED_EXEC_TRIPLES:
                fail("unsupported Rust execution triple: %s" % exec_triple)
        exec_triples = rustc.keys()

    caller_settings = _declare_caller_settings(name, target_triples)
    version_key = sanitize_version(version)
    channel = rust_channel(version)
    base_version, _, iso_date = version.partition("/")

    rust_std_label = name + "_rust_std"
    rust_std_select = {}
    source_stdlib_select = {}
    target_triple_select = {}
    for target_triple in target_triples:
        config_label = _config_setting(target_triple)
        if target_triple in SUPPORTED_TIER_3_TRIPLES:
            source_stdlib_select[config_label] = Label("//rs/private:empty_stdlib")
            default_rust_std = "@rustc_src_" + version_key + "//src:rust_std"
        else:
            default_rust_std = "@rust_stdlib_%s_%s//:rust_std-%s" % (sanitize_triple(target_triple), version_key, target_triple)
        rust_std_select[config_label] = _component(rust_std, target_triple, default_rust_std, component_label)
        target_triple_select[config_label] = target_triple

    target_triples_label = name + "_target_triples"
    separate_target_settings = {
        triple: [_config_setting(triple)] + ([caller_settings[triple]] if triple in caller_settings else [])
        for triple in separate_target_triples
    }
    if shared_target_triples:
        native.alias(
            name = target_triples_label,
            actual = select({
                # A triple's toolchains also require the settings of the
                # caller's copy of rules_rust, if any.
                _config_setting(triple): caller_settings.get(triple, _config_setting(triple))
                for triple in shared_target_triples
            } | {
                # When no declared triple matches, this config_setting is false.
                "//conditions:default": _config_setting(shared_target_triples[0]),
            }),
        )

    # Allow wildcard analysis outside target_triples. The target_settings on
    # each toolchain prevent these defaults from being used for compilation.
    rust_std_select["//conditions:default"] = Label("//rs/private:empty_stdlib")
    target_triple_select["//conditions:default"] = target_triples[0]

    if rust_std_adapter:
        rust_std_adapter(
            name = rust_std_label,
            rust_std = select(rust_std_select),
        )
    else:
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
            Label("//rs/private:source_stdlib_building_enabled"): source_stdlib_label,
            "//conditions:default": rust_std_label,
        })

    dsymutil = select({
        Label("@platforms//os:macos"): Label("@llvm//tools:dsymutil"),
        Label("@platforms//os:ios"): Label("@llvm//tools:dsymutil"),
        "//conditions:default": None,
    })

    channel_setting = "@rules_rust//rust/toolchain/channel:" + channel
    for triple in exec_triples:
        exec_triple = _parse_triple(triple)
        triple_suffix = exec_triple.system + "_" + exec_triple.arch

        rustc_repo_label = "@rustc_{}_{}//:".format(triple_suffix, version_key)
        cargo_repo_label = "@cargo_{}_{}//:".format(triple_suffix, version_key)
        clippy_repo_label = "@clippy_{}_{}//:".format(triple_suffix, version_key)
        lld_label = _component(rust_lld, triple, rustc_repo_label + "rust-lld", component_label)

        toolchain_prefix = name + "_" + triple_suffix + "_" + version_key
        rust_toolchain_name = toolchain_prefix + "_rust_toolchain"
        exec_compatible_with = [
            Label("@platforms//os:" + exec_triple.system),
            Label("@platforms//cpu:" + exec_triple.arch),
        ]

        cargo_toolchain(
            name = toolchain_prefix + "_cargo_toolchain",
            cargo = _component(cargo, triple, cargo_repo_label + "cargo", component_label),
            channel = channel,
            iso_date = iso_date,
            tags = ["manual", "rust_version=" + version],
            version = base_version,
            visibility = ["//visibility:public"],
        )
        cargo_registrations = [(toolchain_prefix + "_cargo", [target_triples_label])] if shared_target_triples else []
        cargo_registrations += [
            (_separate_registration_name("cargo", toolchain_prefix, triple), separate_target_settings[triple])
            for triple in separate_target_triples
        ]
        for registration_name, target_settings in cargo_registrations:
            native.toolchain(
                name = registration_name,
                exec_compatible_with = exec_compatible_with,
                target_settings = target_settings + [channel_setting],
                toolchain = toolchain_prefix + "_cargo_toolchain",
                toolchain_type = "@rules_rust//cargo:toolchain_type",
                visibility = ["//visibility:public"],
            )

        rust_toolchain_kwargs = dict(
            rust_doc = _component(rust_doc, triple, rustc_repo_label + "rustdoc", component_label),
            rustc = _component(rustc, triple, rustc_repo_label + "rustc", component_label),
            channel = channel,
            iso_date = iso_date,
            version = base_version,
            clippy_driver = _component(clippy_driver, triple, clippy_repo_label + "clippy_driver_bin", component_label),
            cargo_clippy = _component(cargo_clippy, triple, clippy_repo_label + "cargo_clippy_bin", component_label),
            dlltool = select({
                Label("@llvm//constraints/windows/abi:gnu"): Label("@llvm//tools:llvm-dlltool"),
                "//conditions:default": None,
            }),
            llvm_cov = Label("@llvm//tools:llvm-cov"),
            llvm_profdata = Label("@llvm//tools:llvm-profdata"),
            linker = select({
                # Bare-metal targets link with the bundled rust-lld, as the Rust target specs do.
                # The BPF toolchains below set their own linker.
                Label("@platforms//os:uefi"): lld_label,
                Label("@platforms//os:none"): lld_label,
                Label("@platforms//cpu:wasm32"): lld_label,
                Label("@platforms//cpu:wasm64"): lld_label,
                "//conditions:default": None,
            }),
            linker_type = "direct",
            rust_objcopy = _component(rust_objcopy, triple, rustc_repo_label + "rust-objcopy", component_label),
            rustc_lib = _component(rustc_lib, triple, rustc_repo_label + "rustc_lib", component_label),
            allocator_library = None,
            global_allocator_library = None,
            binary_ext = select({
                Label("//rs/platforms/config:wasm32-unknown-emscripten"): ".js",
                Label("@platforms//cpu:wasm32"): ".wasm",
                Label("@platforms//cpu:wasm64"): ".wasm",
                Label("@platforms//os:emscripten"): ".js",
                Label("@platforms//os:uefi"): ".efi",
                Label("@platforms//os:windows"): ".exe",
                "//conditions:default": "",
            }),
            staticlib_ext = select({
                Label("@llvm//constraints/windows/abi:gnu"): ".a",
                Label("@llvm//constraints/windows/abi:gnullvm"): ".a",
                Label("@llvm//constraints/windows/abi:msvc"): ".lib",
                Label("@platforms//os:emscripten"): ".js",
                Label("@platforms//os:uefi"): ".lib",
                "//conditions:default": ".a",
            }),
            dylib_ext = select({
                Label("//rs/platforms/config:wasm32-unknown-emscripten"): ".js",
                Label("@platforms//cpu:wasm32"): ".wasm",
                Label("@platforms//cpu:wasm64"): ".wasm",
                Label("@platforms//os:android"): ".so",
                Label("@platforms//os:emscripten"): ".js",
                Label("@platforms//os:fuchsia"): ".so",
                Label("@platforms//os:ios"): ".dylib",
                Label("@platforms//os:macos"): ".dylib",
                Label("@platforms//os:nixos"): ".so",
                Label("@platforms//os:uefi"): "",  # UEFI doesn't have dynamic linking
                Label("@platforms//os:windows"): ".dll",
                "//conditions:default": ".so",
            }),
            stdlib_linkflags = select({
                Label("@platforms//os:android"): ["-ldl", "-llog"],
                Label("@platforms//os:freebsd"): ["-lexecinfo", "-lpthread"],
                Label("@platforms//os:macos"): ["-lSystem"],
                Label("@platforms//os:netbsd"): ["-lpthread", "-lrt"],
                Label("@platforms//os:nixos"): ["-ldl", "-lpthread"],
                Label("@platforms//os:openbsd"): ["-lpthread"],
                Label("@platforms//os:ios"): ["-lSystem", "-lobjc", "-Wl,-framework,Security", "-Wl,-framework,Foundation", "-lresolv"],
                Label("@llvm//constraints/windows/abi:gnu"): ["-lws2_32", "-luserenv", "-lbcrypt", "-lntdll", "-lsynchronization"],
                Label("@llvm//constraints/windows/abi:gnullvm"): ["-lws2_32", "-luserenv", "-lbcrypt", "-lntdll", "-lsynchronization"],
                Label("@llvm//constraints/windows/abi:msvc"): [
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
            linker = _component(bpf_linker, triple, "@%s//:%s" % (bpf_linker_repository_name(triple), bpf_linker_binary_name(triple)), component_label),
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
                **(rust_toolchain_kwargs | overrides),
            )
            registrations = [(
                name + "_{}_{}_to_{}_targets_{}{}".format(
                    exec_triple.system,
                    exec_triple.arch,
                    target_kind,
                    version_key,
                    bootstrap_suffix,
                ),
                [target_triples_label],
            )] if shared_target_triples else []
            if target_kind == "non_bpf":
                # Separately registered triples are all ordinary targets.
                registrations += [
                    (_separate_registration_name("~bootstrap" if bootstrapping else "rustc", toolchain_prefix, triple), separate_target_settings[triple])
                    for triple in separate_target_triples
                ]
            for registration_name, target_settings in registrations:
                native.toolchain(
                    name = registration_name,
                    exec_compatible_with = exec_compatible_with,
                    target_settings = target_settings + [
                        channel_setting,
                        Label("//rs/toolchains:" + target_kind + "_targets"),
                        bootstrap_setting,
                    ],
                    toolchain = toolchain_name,
                    toolchain_type = "@rules_rust//rust:toolchain_type",
                    visibility = ["//visibility:public"],
                )

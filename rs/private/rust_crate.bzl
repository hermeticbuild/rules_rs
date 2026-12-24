load("@package_metadata//licenses:defs.bzl", "license", "license_kind")
load("@package_metadata//rules:package_metadata.bzl", "package_metadata")
load(
    "@rules_rust//rust/private:rust.bzl",
    _rust_library = "rust_library",
    _rust_proc_macro = "rust_proc_macro",
)
load("//rs:cargo_build_script.bzl", "cargo_build_script")
load("//rs:rust_binary.bzl", "rust_binary")
load("//rs:rust_library.bzl", "rust_library")
load("//rs:rust_proc_macro.bzl", "rust_proc_macro")
load(":select_utils.bzl", "platform_label")

def _is_license_expression(value):
    """Returns True when a Cargo license value is an SPDX expression, not one idstring."""
    for marker in [" ", "(", ")", "/", "+"]:
        if marker in value:
            return True
    return False

def _normalize_cargo_license_expression(value):
    """Rewrites the legacy Cargo `/` separator to the SPDX `OR` operator."""
    if "/" not in value:
        return value
    return " OR ".join([part.strip() for part in value.split("/") if part.strip()])

def rust_crate(
        name,
        crate_name,
        purl,
        version,
        aliases,
        deps,
        link_deps,
        data,
        crate_features,
        triples,
        conditional_crate_features,
        crate_root,
        edition,
        rustc_flags,
        tags,
        target_compatible_with,
        links,
        build_script,
        build_script_data,
        build_deps,
        build_script_env,
        build_script_env_files,
        allow_build_script_to_detect_nonhermetic_paths,
        build_script_toolchains,
        build_script_tools,
        build_script_tags,
        is_proc_macro,
        has_lib,
        binaries,
        use_legacy_rules_rust_platforms,
        license_expression = "",
        license_file = None,
        extra_compile_data = [],
        crate_compile_data = [],
        disable_pipelining = False,
        rustc_env = {},
        skip_deps_verification = False,
        crate_visibility = ["//visibility:public"],
        build_script_compile_data = []):
    license_attributes = []
    expression = license_expression.strip()
    if expression and _is_license_expression(expression):
        license(
            name = name + "_license",
            expression = _normalize_cargo_license_expression(expression),
            text = license_file,
        )
        license_attributes.append(":" + name + "_license")
    elif expression or license_file:
        license_kind(
            name = name + "_license_kind",
            identifier = expression or "NOASSERTION",
            full_name = expression or "License specified in Cargo license-file",
        )
        license(
            name = name + "_license",
            kind = ":" + name + "_license_kind",
            text = license_file,
        )
        license_attributes.append(":" + name + "_license")
    package_metadata(
        name = name + "_package_metadata",
        purl = purl,
        attributes = license_attributes,
        visibility = ["//visibility:public"],
    )

    native.filegroup(
        name = name + "_compile_data",
        srcs = native.glob(
            include = ["**"],
            exclude = [
                "**/* *",
                ".git",
                ".tmp_git_root/**/*",
                "BUILD",
                "BUILD.bazel",
                "REPO.bazel",
                "Cargo.toml.orig",
                "WORKSPACE",
                "WORKSPACE.bazel",
            ],
            allow_empty = True,
        ),
    )

    # CARGO_MANIFEST_PATH is derived via `$(execpath :Cargo.toml)`, and execpath only expands labels
    # the target depends on directly, so specify it here even though the ** glob above covers it
    compile_data = ["Cargo.toml", name + "_compile_data"] + extra_compile_data

    srcs = native.glob(
        include = ["**/*.rs"],
        allow_empty = True,
    )

    default_tags = [
        "crate-name=" + name,
        "manual",
        "noclippy",
        "norustfmt",
    ]
    crate_tags = default_tags + tags
    build_script_target_tags = crate_tags + build_script_tags

    if build_script:
        build_script_kwargs = dict(
            emit_warnings = False,
            deps = build_deps,
            aliases = aliases,
            compile_data = compile_data + build_script_compile_data,
            crate_name = "build_script_build",
            crate_root = build_script,
            links = links,
            data = compile_data + build_script_data,
            link_deps = deps,
            build_script_env = build_script_env,
            allow_build_script_to_detect_nonhermetic_paths = allow_build_script_to_detect_nonhermetic_paths,
            build_script_env_files = build_script_env_files,
            toolchains = build_script_toolchains,
            tools = build_script_tools,
            edition = edition,
            pkg_name = crate_name,
            rustc_env = rustc_env,
            rustc_env_files = ["cargo_toml_env_vars.env"],
            rustc_flags = ["--cap-lints=allow"],
            srcs = srcs,
            target_compatible_with = target_compatible_with,
            tags = build_script_target_tags + ["manual"],
            version = version,
        )

        if conditional_crate_features:
            branches = {}

            # The build script is cfg-exec, but the features must be selected according to the target.
            # Only stamp out one target per triple when there are per-platform feature deltas.
            for triple in triples:
                build_script_name = "_bs_" + triple
                branches[platform_label(triple, use_legacy_rules_rust_platforms)] = build_script_name

                build_script_kwargs_for_triple = dict(build_script_kwargs)
                build_script_kwargs_for_triple["rustc_flags"] = build_script_kwargs["rustc_flags"] + [
                    # Avoid metadata generation to clash under the same directory when cross-compiling to multiple targets
                    # concurrently, see https://github.com/hermeticbuild/rules_rs/issues/161
                    #
                    # Alternatively, we could also tweak the `crate_name`, but that would drift away from Cargo's
                    # convention to compile `build.rs` as `build_script_build`, which could lead to unpredictable
                    # failures for any buildscript relying on it.
                    "--codegen=metadata=-" + triple.replace("-", "_"),
                ]

                cargo_build_script(
                    name = build_script_name,
                    crate_features = crate_features + conditional_crate_features.get(triple, []),
                    **build_script_kwargs_for_triple
                )

            native.alias(
                name = "_bs",
                actual = select(branches),
                tags = build_script_target_tags,
            )

        else:
            cargo_build_script(
                name = "_bs",
                crate_features = crate_features,
                **build_script_kwargs
            )

        maybe_build_script = ["_bs"]
    else:
        maybe_build_script = []

    deps = deps + maybe_build_script

    if not has_lib:
        # HACK: create a stub target so the hub's `<crate>-<version>` alias
        # (emitted unconditionally in rs/extensions.bzl) still resolves for
        # binary-only crates. Marked as incompatible so that library use
        # fails at analysis time. The descriptive stub name & alias make the
        # error self-explanatory.
        #
        # A cleaner fix would be to make the hub skip the library alias when
        # the crate has no library, but that is non-trivial.
        stub_name = name + "_no_library_only_binary"
        native.filegroup(
            name = stub_name,
            tags = crate_tags,
            target_compatible_with = ["@platforms//:incompatible"],
            visibility = crate_visibility,
        )
        native.alias(
            name = name,
            actual = stub_name,
            tags = crate_tags,
            visibility = crate_visibility,
        )

    if has_lib:
        kwargs = dict(
            name = name,
            crate_name = crate_name,
            version = version,
            srcs = srcs,
            compile_data = compile_data + crate_compile_data,
            aliases = aliases,
            deps = deps,
            data = data,
            crate_features = crate_features + select(
                {platform_label(k, use_legacy_rules_rust_platforms): v for k, v in conditional_crate_features.items()} |
                {"//conditions:default": []},
            ),
            crate_root = crate_root,
            edition = edition,
            rustc_env = rustc_env,
            rustc_env_files = ["cargo_toml_env_vars.env"],
            rustc_flags = rustc_flags + ["--cap-lints=allow"],
            tags = crate_tags,
            target_compatible_with = target_compatible_with,
            package_metadata = [name + "_package_metadata"],
            skip_deps_verification = skip_deps_verification,
            visibility = crate_visibility,
            skip_per_crate_rustc_flags = True,
        )

        if is_proc_macro:
            # rules_rust's rust_proc_macro rule has no link_deps attribute.
            # Preserve link_deps for any binaries generated by the same package.
            (_rust_proc_macro if skip_deps_verification else rust_proc_macro)(**kwargs)
        else:
            kwargs["link_deps"] = link_deps
            if disable_pipelining:
                kwargs["disable_pipelining"] = True
            (_rust_library if skip_deps_verification else rust_library)(**kwargs)

    binary_lib_dep = [name] if has_lib else []
    for binary, crate_root in binaries.items():
        rust_binary(
            package_metadata = [name + "_package_metadata"],
            name = binary + "__bin",
            cargo_bin_name = binary,
            compile_data = compile_data + crate_compile_data,
            aliases = aliases,
            deps = binary_lib_dep + deps,
            link_deps = link_deps,
            data = data,
            crate_features = crate_features,
            crate_root = crate_root,
            edition = edition,
            rustc_env = rustc_env,
            rustc_env_files = ["cargo_toml_env_vars.env"],
            rustc_flags = rustc_flags + ["--cap-lints=allow"],
            srcs = srcs,
            tags = crate_tags,
            target_compatible_with = target_compatible_with,
            version = version,
            visibility = crate_visibility,
        )

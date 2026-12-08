load("@bazel_skylib//lib:paths.bzl", "paths")
load("@toml2json//toml:defs.bzl", "toml")
load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES")
load(
    "//rs/private:cargo_workspace_graph.bzl",
    "cargo_metadata_dep_to_dep_dict",
    "cargo_platforms",
    "fq_crate",
    "manifest_package_dir",
    "normalize_path",
    "platform_label",
    "resolve_cargo_workspace_members",
    "resolve_package_facts",
    "split_lockfile_packages",
    "workspace_dep_data",
)
load("//rs/private:repository_utils.bzl", "cargo_build_file_values", "inherit_workspace_package_fields", "render_rust_crate_call", "write_inherited_file_inputs")
load("//rs/private:rust_repository_utils.bzl", "RUST_SRC_REPOSITORY_ATTR", "download_rust_src", "rustc_src_archive")

_SOURCE_ROOT = "src"
_CRATES_IO_INDEX = "registry+https://github.com/rust-lang/crates.io-index"

_SOURCE_PACKAGE_DIRS = {
    "backtrace": "library/backtrace",
    "core_arch": "library/stdarch/crates/core_arch",
    "core_simd": "library/portable-simd/crates/core_simd",
    "libm": "library/compiler-builtins/libm",
    "std_float": "library/portable-simd/crates/std_float",
}

_EXTRA_COMPILE_DATA = {
    "compiler_builtins": [_SOURCE_PACKAGE_DIRS["libm"]],
    "core": [
        _SOURCE_PACKAGE_DIRS["core_arch"],
        _SOURCE_PACKAGE_DIRS["core_simd"],
    ],
    "std": [
        _SOURCE_PACKAGE_DIRS["backtrace"],
        _SOURCE_PACKAGE_DIRS["core_arch"],
        _SOURCE_PACKAGE_DIRS["core_simd"],
        _SOURCE_PACKAGE_DIRS["std_float"],
        "library/core",
    ],
}

def _srcs_filegroup(srcs = 'glob(["**/*"])'):
    return """\
filegroup(
    name = "srcs",
    srcs = %s,
    visibility = ["//visibility:public"],
)
""" % srcs

def _rustc_srcs_filegroup():
    return """\
filegroup(
    name = "rustc_srcs",
    srcs = [":srcs"],
    visibility = ["//visibility:public"],
)
"""

def _target_label(bazel_package, target):
    return "//%s:%s" % (bazel_package, target)

def _extra_compile_data(package_name):
    return [
        _target_label(paths.join(_SOURCE_ROOT, package_dir), "srcs")
        for package_dir in _EXTRA_COMPILE_DATA.get(package_name, [])
    ]

def _select_by_triple(by_platform):
    if not by_platform:
        return {}

    return {
        triple: by_platform.get(platform_label(triple, False), [])
        for triple in ALL_TARGET_TRIPLES
    }

def _crate_attr(
        *,
        aliases,
        build_script_deps,
        build_script_deps_select,
        crate_features,
        crate_features_select,
        deps,
        deps_select,
        extra_compile_data):
    return struct(
        allow_build_script_to_detect_nonhermetic_paths = False,
        aliases = aliases,
        build_script_data = [],
        build_script_data_select = {},
        build_script_deps = build_script_deps,
        build_script_deps_select = build_script_deps_select,
        build_script_env = {},
        build_script_env_select = {},
        build_script_tags = [],
        build_script_toolchains = [],
        build_script_tools = [],
        build_script_tools_select = {},
        crate_features = crate_features,
        crate_features_select = crate_features_select,
        crate_tags = [],
        crate_visibility = ["//visibility:public"],
        data = [],
        deps = deps,
        deps_select = deps_select,
        extra_compile_data = extra_compile_data,
        rustc_env = {"RUSTC_BOOTSTRAP": "1"},
        rustc_flags = ["-Zforce-unstable-if-unmarked"],
        rustc_flags_select = {},
        use_legacy_rules_rust_platforms = False,
    )

def _resolved_crate_attr(feature_resolutions):
    return _crate_attr(
        aliases = feature_resolutions.aliases,
        build_script_deps = [],
        build_script_deps_select = feature_resolutions.build_deps,
        crate_features = [],
        crate_features_select = feature_resolutions.features_enabled,
        deps = [],
        deps_select = feature_resolutions.deps,
        extra_compile_data = [],
    )

def _crate_name(package_name, values):
    if values["crate_name"] != "None":
        return values["crate_name"]
    return repr(package_name.replace("-", "_"))

def _cargo_build_values(rctx, bazel_package, workspace_cargo_toml, target_name, files_by_build):
    cargo_toml = toml.decode_file(rctx, paths.join(bazel_package, "Cargo.toml"))
    cargo_toml, files = inherit_workspace_package_fields(
        rctx,
        cargo_toml,
        workspace_cargo_toml,
        rctx.path(paths.join(_SOURCE_ROOT, "library")),
        rctx.path(bazel_package),
        source_root = _SOURCE_ROOT,
        generated_build_files = files_by_build,
    )
    if files:
        files_by_build[rctx.path(paths.join(bazel_package, "BUILD.bazel"))] = files
    package = cargo_toml["package"]
    cargo = cargo_build_file_values(
        rctx,
        cargo_toml,
        [],
        gen_build_script = "auto",
        package_path = bazel_package,
    )
    values = cargo.values | {
        "crate_name": _crate_name(package["name"], cargo.values),
        "name": repr(target_name),
        "purl": repr("pkg:cargo/%s@%s" % (package["name"], package["version"])),
        "version": repr(package["version"]),
    }
    if files:
        values["inherited_file_paths"] = repr(files.values())
    return struct(
        bazel_metadata = cargo.bazel_metadata,
        values = values,
    )

def _render_crate_build_file(crate_attr, cargo):
    return """\
load("@rules_rs//rs/private:rust_crate.bzl", "rust_crate")
load("//{source_root}:platforms.bzl", "RESOLVED_PLATFORMS")

{srcs_filegroup}{rust_crate_call}{package_metadata_bazel_additive_build_file_content}""".format(
        source_root = _SOURCE_ROOT,
        srcs_filegroup = _srcs_filegroup(),
        rust_crate_call = render_rust_crate_call(
            crate_attr,
            cargo.values,
            bazel_metadata = cargo.bazel_metadata,
            skip_deps_verification = True,
        ),
        package_metadata_bazel_additive_build_file_content = cargo.bazel_metadata.get("additive_build_file_content", ""),
    )

def _source_bazel_package(package, workspace_root):
    manifest_path = package["manifest_path"]
    package_dir = manifest_package_dir(manifest_path, workspace_root)
    if not package_dir.startswith(("library/", "vendor/")) or ".." in package_dir.split("/"):
        fail("rustc-src package manifest is outside library/ and vendor/: %s" % manifest_path)
    return paths.join(_SOURCE_ROOT, package_dir)

def _prune_rustc_src(rctx, files_by_build):
    root = rctx.path(_SOURCE_ROOT)
    keep = {"library": True, "vendor": True}
    for files in files_by_build.values():
        for source in files:
            for path, base in [(source, root), (source.realpath, root.realpath)]:
                keep[paths.relativize(str(path), str(base)).split("/")[0]] = True
    for path in root.readdir():
        if path.basename not in keep:
            rctx.delete(path)

def _workspace_cargo_metadata(cargo_metadata):
    packages = cargo_metadata["packages"]
    workspace_member_ids = set(cargo_metadata["workspace_members"])
    return cargo_metadata | {
        "packages": [
            package
            for package in packages
            if package["id"] in workspace_member_ids
        ],
    }

def _rustc_src_repository_impl(rctx):
    download_rust_src(rctx, rustc_src_archive(rctx.attr.version, rctx.attr.iso_date), output = _SOURCE_ROOT)

    root_build = [
        """\
load("@rules_rs//rs/private:source_stdlib.bzl", "source_stdlib")

package(default_visibility = ["//visibility:public"])

source_stdlib(
    name = "rust_std",
    crates = [
        "alloc",
        "compiler_builtins",
        "core",
    ] + select({
        "@rules_rs//rs/platforms/config:bpfeb-unknown-none": [],
        "@rules_rs//rs/platforms/config:bpfel-unknown-none": [],
        "//conditions:default": [
            "panic_abort",
            "std",
        ],
    }),
)
""",
    ]
    files_by_build = {}
    rustc_srcs = _generate_source_stdlib_build_files(rctx, root_build, files_by_build)
    root_build.extend([
        _srcs_filegroup('glob(["library/**"], exclude = ["library/vendor/**"]) + %s' % repr(rustc_srcs)),
        _rustc_srcs_filegroup(),
    ])
    rctx.file(paths.join(_SOURCE_ROOT, "BUILD.bazel"), "\n".join(root_build))
    write_inherited_file_inputs(rctx, files_by_build, source_root = _SOURCE_ROOT)

    return rctx.repo_metadata(reproducible = True)

def _generate_source_stdlib_build_files(rctx, root_build, files_by_build):
    library = rctx.path(_SOURCE_ROOT + "/library")
    manifest = library.get_child("Cargo.toml")
    result = rctx.execute(
        [rctx.path(rctx.attr.cargo), "metadata", "--manifest-path", str(manifest), "--locked", "--features", "std/backtrace", "--format-version=1", "--quiet"],
        environment = {
            "RUSTC": str(rctx.path(rctx.attr.rustc)),
            "RUSTC_BOOTSTRAP": "1",
        },
        working_directory = str(library),
    )
    if result.return_code != 0:
        fail(result.stdout + "\n" + result.stderr)

    cargo_metadata = json.decode(result.stdout)
    metadata_by_crate = {
        fq_crate(package["name"], package["version"]): package
        for package in cargo_metadata["packages"]
    }
    workspace_cargo_metadata = _workspace_cargo_metadata(cargo_metadata)
    workspace_root = normalize_path(rctx.path(_SOURCE_ROOT))
    workspace_cargo_toml = toml.decode_file(rctx, manifest)
    lock_packages = toml.decode_file(rctx, library.get_child("Cargo.lock")).get("package", [])
    lockfile_package_info = split_lockfile_packages(
        hub_name = "source_stdlib",
        cargo_metadata = workspace_cargo_metadata,
        all_packages = lock_packages,
        workspace_cargo_toml = workspace_cargo_toml,
        repo_root = workspace_root,
        workspace_package_dir = "library",
    )
    source_packages = lockfile_package_info.packages
    for package in source_packages:
        fq = fq_crate(package["name"], package["version"])
        source = package["source"]
        if source != _CRATES_IO_INDEX and not source.startswith("path+source_stdlib/"):
            fail("Unsupported rustc-src dependency source %s for %s" % (source, fq))
        package["bazel_package"] = _source_bazel_package(metadata_by_crate[fq], workspace_root)
    package_metadata_info = resolve_package_facts(
        source_packages,
        metadata_by_crate,
        dep_converter = cargo_metadata_dep_to_dep_dict,
        skip_internal_rustc_placeholder_crates = False,
    )
    platforms = cargo_platforms(ALL_TARGET_TRIPLES)
    resolve_cargo_workspace_members(
        rctx,
        cargo_metadata = workspace_cargo_metadata,
        packages = source_packages,
        workspace_members = lockfile_package_info.workspace_members,
        package_resolution = package_metadata_info,
        annotations = {
            "std": {
                "*": struct(
                    crate_features = ["backtrace"],
                    crate_features_select = {},
                ),
            },
        },
        platforms = platforms,
        materialize_workspace_members = True,
        dep_label_prefix = "//{}:".format(_SOURCE_ROOT),
        skip_internal_rustc_placeholder_crates = False,
    )

    dep_data_by_package = workspace_dep_data(
        cargo_metadata = workspace_cargo_metadata,
        feature_resolutions_by_fq_crate = package_metadata_info.feature_resolutions_by_fq_crate,
        platforms = platforms,
        repo_root = workspace_root,
        use_legacy_rules_rust_platforms = False,
        workspace_package = _SOURCE_ROOT,
    )

    crate_packages = set()

    # Ownership must include packages whose BUILD files will be written later.
    generated_packages = [_SOURCE_ROOT] + dep_data_by_package.keys() + [p["bazel_package"] for p in source_packages]
    generated_packages.extend([paths.join(_SOURCE_ROOT, directory) for directory in _SOURCE_PACKAGE_DIRS.values()])
    for directory in generated_packages:
        files_by_build[rctx.path(paths.join(directory, "BUILD.bazel"))] = {}

    def write_crate(package, bazel_package, crate_attr):
        name = package["name"]
        crate_packages.add(bazel_package)
        root_build.append("""\
alias(
    name = "{fq}",
    actual = "{actual}",
)
""".format(
            actual = _target_label(bazel_package, name),
            fq = fq_crate(name, package["version"]),
        ))
        cargo = _cargo_build_values(rctx, bazel_package, workspace_cargo_toml, name, files_by_build)
        rctx.file(paths.join(bazel_package, "BUILD.bazel"), _render_crate_build_file(crate_attr, cargo))

    for package in workspace_cargo_metadata["packages"]:
        name = package["name"]
        bazel_package = _source_bazel_package(package, workspace_root)
        dep_data = dep_data_by_package[bazel_package]
        crate_attr = _crate_attr(
            aliases = dep_data["aliases"],
            build_script_deps = dep_data["build_deps"],
            build_script_deps_select = _select_by_triple(dep_data["build_deps_by_platform"]),
            crate_features = dep_data["crate_features"],
            crate_features_select = _select_by_triple(dep_data["crate_features_by_platform"]),
            deps = dep_data["deps"],
            deps_select = _select_by_triple(dep_data["deps_by_platform"]),
            extra_compile_data = _extra_compile_data(name),
        )
        write_crate(package, bazel_package, crate_attr)
        root_build.append("""\
alias(
    name = "{name}",
    actual = "{fq}",
)
""".format(name = name, fq = fq_crate(name, package["version"])))

    for package in source_packages:
        write_crate(package, package["bazel_package"], _resolved_crate_attr(package["feature_resolutions"]))

    for package_dir in sorted(_SOURCE_PACKAGE_DIRS.values()):
        bazel_package = paths.join(_SOURCE_ROOT, package_dir)
        if bazel_package not in crate_packages:
            rctx.file(paths.join(bazel_package, "BUILD.bazel"), _srcs_filegroup())
            crate_packages.add(bazel_package)

    _prune_rustc_src(rctx, files_by_build)
    rctx.file(paths.join(_SOURCE_ROOT, "platforms.bzl"), "RESOLVED_PLATFORMS = []\n")
    return sorted([_target_label(package, "srcs") for package in crate_packages])

rustc_src_repository = repository_rule(
    implementation = _rustc_src_repository_impl,
    attrs = RUST_SRC_REPOSITORY_ATTR | {
        "cargo": attr.label(
            allow_single_file = True,
            mandatory = True,
        ),
        "rustc": attr.label(
            allow_single_file = True,
            mandatory = True,
        ),
    },
)

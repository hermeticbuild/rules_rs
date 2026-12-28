"""Tests for Cargo manifest values emitted into generated repositories."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":repository_utils.bzl", "cargo_build_file_values", "inherit_workspace_package_fields", "render_rust_crate_call")

def _cargo_values(package, files = [], gen_build_script = "auto", directories = []):
    written = []

    def get_child(name):
        return struct(exists = name in files or name in directories, is_dir = name in directories)

    def file(_path, content):
        written.append(content)

    rctx = struct(
        attr = struct(gen_build_script = gen_build_script),
        path = lambda _path: struct(get_child = get_child),
        file = file,
    )
    values = cargo_build_file_values(rctx, {"package": {"name": "sample"} | package}, [])
    return values.values, dict([line.split("=", 1) for line in written[0].splitlines()])

def _build_script_test_impl(ctx):
    env = unittest.begin(ctx)
    for package, files, expected in [
        ({}, [], "None"),
        ({}, ["build.rs"], repr("build.rs")),
        ({"build": False}, ["build.rs"], "None"),
        ({"build": True}, [], repr("build.rs")),
        ({"build": "./custom.rs"}, ["build.rs"], repr("custom.rs")),
        ({"build": "custom.rs"}, [], repr("custom.rs")),
        ({"build": True, "metadata": {"bazel": {"gen_build_script": False}}}, [], "None"),
    ]:
        values, _ = _cargo_values(package, files)
        asserts.equals(env, expected, values["build_script"])

    values, _ = _cargo_values({"build": True}, ["build.rs"], gen_build_script = "off")
    asserts.equals(env, "None", values["build_script"])
    return unittest.end(env)

def _readme_test_impl(ctx):
    env = unittest.begin(ctx)
    for package, files, expected in [
        ({}, [], ""),
        ({}, ["README", "README.txt", "README.md"], "README.md"),
        ({}, ["README", "README.txt"], "README.txt"),
        ({}, ["README"], "README"),
        ({"readme": False}, ["README.md"], ""),
        ({"readme": True}, [], "README.md"),
        ({"readme": "docs/about.md"}, ["README.md"], "docs/about.md"),
        ({"readme": ""}, ["README.md"], ""),
    ]:
        _, variables = _cargo_values(package, files)
        asserts.equals(env, expected, variables["CARGO_PKG_README"])
    _, variables = _cargo_values({}, ["README.txt"], directories = ["README.md"])
    asserts.equals(env, "README.txt", variables["CARGO_PKG_README"])
    return unittest.end(env)

def _package_metadata_test_impl(ctx):
    env = unittest.begin(ctx)
    workspace = {"workspace": {"package": {"authors": ["Alice", "Bob"], "rust-version": "1.85"}}}
    for package, authors, rust_version in [
        ({"authors": {"workspace": True}, "rust-version": {"workspace": True}}, "Alice:Bob", "1.85"),
        ({"authors": ["Carol"], "rust-version": "1.80"}, "Carol", "1.80"),
    ]:
        manifest = inherit_workspace_package_fields(None, {"package": package}, workspace, None, None)
        _, variables = _cargo_values(manifest["package"])
        asserts.equals(env, authors, variables["CARGO_PKG_AUTHORS"])
        asserts.equals(env, rust_version, variables["CARGO_PKG_RUST_VERSION"])
    return unittest.end(env)

def _crate_attr(**kwargs):
    return struct(**({
        "aliases": {},
        "allow_build_script_to_detect_nonhermetic_paths": False,
        "build_script_data": [],
        "build_script_data_select": {},
        "build_script_deps": [],
        "build_script_deps_select": {},
        "build_script_env": {},
        "build_script_env_select": {},
        "build_script_tags": [],
        "build_script_toolchains": [],
        "build_script_tools": [],
        "build_script_tools_select": {},
        "crate_features": [],
        "crate_features_select": {},
        "crate_tags": [],
        "crate_visibility": [],
        "data": [],
        "deps": [],
        "deps_select": {},
        "rustc_flags": [],
        "rustc_flags_select": {},
        "use_legacy_rules_rust_platforms": False,
    } | kwargs))

def _metadata_link_deps_test_impl(ctx):
    env = unittest.begin(ctx)
    values, _ = _cargo_values({})
    values = values | {"name": repr("sample"), "purl": repr(""), "version": repr("1.0.0")}
    metadata = {"deps": ["@//:metadata_dep"], "link_deps": ["@//:metadata_link_dep"]}

    call = render_rust_crate_call(_crate_attr(link_deps = ["@//:annotation_link_dep"]), values, bazel_metadata = metadata)
    link_deps = call[call.index("link_deps = ["):call.index("data = [")]
    asserts.true(env, '"@//:annotation_link_dep"' in link_deps, call)
    asserts.true(env, '"@//:metadata_link_dep"' in link_deps, call)
    asserts.false(env, "metadata_dep\"" in link_deps, call)

    call = render_rust_crate_call(_crate_attr(), values, extra_deps = "metadata_deps", extra_link_deps = "metadata_link_deps")
    asserts.true(env, "] + metadata_deps," in call, call)
    asserts.true(env, "] + metadata_link_deps," in call, call)
    return unittest.end(env)

_metadata_link_deps_test = unittest.make(_metadata_link_deps_test_impl)
_package_metadata_test = unittest.make(_package_metadata_test_impl)
_build_script_test = unittest.make(_build_script_test_impl)
_readme_test = unittest.make(_readme_test_impl)

def cargo_manifest_tests():
    _build_script_test(name = "repository_build_script_test")
    _readme_test(name = "repository_readme_test")
    _package_metadata_test(name = "repository_package_metadata_test")
    _metadata_link_deps_test(name = "repository_metadata_link_deps_test")
    native.test_suite(
        name = "cargo_manifest_tests",
        tests = [":repository_build_script_test", ":repository_readme_test", ":repository_package_metadata_test", ":repository_metadata_link_deps_test"],
    )

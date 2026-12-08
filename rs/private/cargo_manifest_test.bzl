"""Tests for Cargo manifest values emitted into generated repositories."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load(":repository_utils.bzl", "cargo_build_file_values", "inherit_workspace_package_fields")

def _cargo_values(package, files = [], gen_build_script = "auto"):
    written = []

    def get_child(name):
        return struct(exists = name in files)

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
    return unittest.end(env)

def _package_metadata_test_impl(ctx):
    env = unittest.begin(ctx)
    workspace = {"workspace": {"package": {"authors": ["Alice", "Bob"], "rust-version": "1.85"}}}
    for package, authors, rust_version in [
        ({"authors": {"workspace": True}, "rust-version": {"workspace": True}}, "Alice:Bob", "1.85"),
        ({"authors": ["Carol"], "rust-version": "1.80"}, "Carol", "1.80"),
    ]:
        manifest, _ = inherit_workspace_package_fields(None, {"package": package}, workspace, None, None)
        _, variables = _cargo_values(manifest["package"])
        asserts.equals(env, authors, variables["CARGO_PKG_AUTHORS"])
        asserts.equals(env, rust_version, variables["CARGO_PKG_RUST_VERSION"])
    return unittest.end(env)

def _underscore_fields_test_impl(ctx):
    env = unittest.begin(ctx)
    for package in [
        {"license_file": "LICENSE", "rust_version": "1.82"},
        {"license_file": {"workspace": True}, "rust_version": {"workspace": True}},
    ]:
        manifest, _ = inherit_workspace_package_fields(
            None,
            {"package": package},
            {"workspace": {"package": {"license-file": "LICENSE", "rust-version": "1.82"}}},
            None,
            None,
        )
        _, variables = _cargo_values(manifest["package"])
        asserts.equals(env, "", variables["CARGO_PKG_LICENSE_FILE"])
        asserts.equals(env, "", variables["CARGO_PKG_RUST_VERSION"])
    return unittest.end(env)

def _explicit_member_fields_test_impl(ctx):
    env = unittest.begin(ctx)
    member = {
        "readme": False,
        "license-file": "local.txt",
        "documentation": {"workspace": True},  # Unused by rules_rs.
    }
    workspace = {"readme": True, "license-file": "LICENSE"}
    manifest, files = inherit_workspace_package_fields(None, {"package": member}, {"workspace": {"package": workspace}}, None, None)
    _, variables = _cargo_values(manifest["package"], files = ["README.md"])
    asserts.equals(env, "", variables["CARGO_PKG_README"])
    asserts.equals(env, "local.txt", variables["CARGO_PKG_LICENSE_FILE"])
    asserts.equals(env, {}, files)
    return unittest.end(env)

def _inherited_readme_subject_impl(ctx):
    # The workspace entry exists, but its resolved target is in a sibling checkout.
    readme = struct(exists = True, is_dir = False, realpath = "/checkout-other/README.md")
    inherit_workspace_package_fields(
        rctx = struct(
            path = lambda _path: struct(realpath = "/checkout"),
            read = lambda _path: fail("unexpected file read"),
            file = lambda _path, _content, executable: None,
        ),
        cargo_toml = {"package": {"readme": {"workspace": True}}},
        workspace_cargo_toml = {"workspace": {"package": {"readme": ctx.attr.workspace_readme}}},
        workspace_dir = struct(get_child = lambda _name: readme),
        package_dir = struct(get_child = lambda name: name),
    )
    return []

def _inherited_readme_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, ctx.attr.expected_error)
    return analysistest.end(env)

_inherited_readme_subject = rule(implementation = _inherited_readme_subject_impl, attrs = {"workspace_readme": attr.bool()})
_inherited_readme_failure_test = analysistest.make(_inherited_readme_test_impl, attrs = {"expected_error": attr.string()}, expect_failure = True)
_package_metadata_test = unittest.make(_package_metadata_test_impl)
_build_script_test = unittest.make(_build_script_test_impl)
_readme_test = unittest.make(_readme_test_impl)
_underscore_fields_test = unittest.make(_underscore_fields_test_impl)
_explicit_member_fields_test = unittest.make(_explicit_member_fields_test_impl)

def _inherited_readme_test(name, workspace_readme, expected_error):
    subject = name + "_subject"
    _inherited_readme_subject(name = subject, workspace_readme = workspace_readme, tags = ["manual"])
    _inherited_readme_failure_test(name = name, target_under_test = ":" + subject, expected_error = expected_error)

def cargo_manifest_tests():
    _build_script_test(name = "repository_build_script_test")
    _readme_test(name = "repository_readme_test")
    _package_metadata_test(name = "repository_package_metadata_test")
    _underscore_fields_test(name = "repository_underscore_fields_test")
    _explicit_member_fields_test(name = "repository_explicit_member_fields_test")
    _inherited_readme_test("repository_inherited_readme_test", False, "Missing workspace.package.readme")
    _inherited_readme_test("repository_external_readme_test", True, "workspace.package.readme resolves outside the source checkout")
    native.test_suite(
        name = "cargo_manifest_tests",
        tests = [
            ":repository_build_script_test",
            ":repository_readme_test",
            ":repository_package_metadata_test",
            ":repository_underscore_fields_test",
            ":repository_explicit_member_fields_test",
            ":repository_inherited_readme_test",
            ":repository_external_readme_test",
        ],
    )

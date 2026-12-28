"""Tests for Cargo.toml manifest helpers."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":cargo_toml_utils.bzl", "cargo_toml_is_proc_macro", "is_removed_dependency", "removed_dependencies")

def _cargo_toml_is_proc_macro_test_impl(ctx):
    env = unittest.begin(ctx)

    asserts.true(env, cargo_toml_is_proc_macro({"lib": {"proc-macro": True}}))
    asserts.true(env, cargo_toml_is_proc_macro({"lib": {"proc_macro": True}}))
    asserts.true(env, cargo_toml_is_proc_macro({"lib": {"crate-type": ["proc-macro"]}}))
    asserts.true(env, cargo_toml_is_proc_macro({"lib": {"crate_type": ["proc-macro"]}}))

    asserts.false(env, cargo_toml_is_proc_macro({}))
    asserts.false(env, cargo_toml_is_proc_macro({"lib": {}}))
    asserts.false(env, cargo_toml_is_proc_macro({"lib": {"proc-macro": False}}))
    asserts.false(env, cargo_toml_is_proc_macro({"lib": {"crate-type": ["cdylib", "rlib"]}}))

    return unittest.end(env)

_cargo_toml_is_proc_macro_test = unittest.make(_cargo_toml_is_proc_macro_test_impl)

def _removed_dependencies_test_impl(ctx):
    env = unittest.begin(ctx)

    removed = removed_dependencies(
        {
            "dependencies": {"foo": "1", "kept": "1", "moved": "1", "renamed": {"package": "bar", "version": "2"}},
            "target": {"cfg(unix)": {"dependencies": {"baz": "1"}}},
        },
        {
            "build-dependencies": {"moved": "1"},
            "dependencies": {"kept": "1"},
        },
    )
    asserts.equals(env, ["bar", "baz", "foo"], sorted(removed))

    asserts.true(env, is_removed_dependency("@crates//foo-1.2.3", removed))
    asserts.true(env, is_removed_dependency("@@rules_rs++crate+crates//bar-2.0.0-rc.1:bar-2.0.0-rc.1", removed))
    asserts.false(env, is_removed_dependency("@crates//foo-derive-1.2.3", removed))
    asserts.false(env, is_removed_dependency("@crates//kept-1.0.0", removed))

    return unittest.end(env)

_removed_dependencies_test = unittest.make(_removed_dependencies_test_impl)

def cargo_toml_utils_tests():
    _cargo_toml_is_proc_macro_test(
        name = "cargo_toml_is_proc_macro_test",
    )
    _removed_dependencies_test(
        name = "removed_dependencies_test",
    )

    native.test_suite(
        name = "cargo_toml_utils_tests",
        tests = [
            ":cargo_toml_is_proc_macro_test",
            ":removed_dependencies_test",
        ],
    )

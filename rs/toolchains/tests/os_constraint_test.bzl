"""Tests that toolchain declarations name real constraint_value targets."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//rs/toolchains:declare_rust_analyzer_toolchains.bzl", "declare_rust_analyzer_toolchains")
load("//rs/toolchains:declare_rustc_toolchains.bzl", "declare_rustc_toolchains")
load("//rs/toolchains:declare_rustfmt_toolchains.bzl", "declare_rustfmt_toolchains")
load("//rs/toolchains:toolchain_utils.bzl", "os_constraint")

def _os_constraint_impl(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, "@platforms//os:osx", os_constraint("macos"))
    asserts.equals(env, "@platforms//os:linux", os_constraint("linux"))
    asserts.equals(env, "@platforms//os:windows", os_constraint("windows"))
    return unittest.end(env)

_os_constraint_test = unittest.make(_os_constraint_impl)

def _declared_constraints_impl(ctx):
    env = unittest.begin(ctx)
    names = [c.rsplit(":", 1)[-1] for c in ctx.attr.constraints]
    asserts.true(env, "osx" in names, "no toolchain requires os:osx: %s" % ctx.attr.constraints)
    for alias in ["macos", "arm64", "arm"]:
        asserts.false(env, alias in names, "toolchain declares the %s alias: %s" % (alias, ctx.attr.constraints))
    return unittest.end(env)

_declared_constraints_test = unittest.make(
    _declared_constraints_impl,
    attrs = {"constraints": attr.string_list()},
)

def os_constraint_test_suite(name):
    """Checks that macOS toolchain declarations use os:osx, not its alias.

    Args:
        name: Test suite name.
    """
    exec_triples = ["aarch64-apple-darwin", "x86_64-apple-darwin"]
    before = set(native.existing_rules().keys())
    declare_rustc_toolchains(
        name = "macos_exec",
        version = "1.92.0",
        edition = "2024",
        exec_triples = exec_triples,
        target_triples = ["aarch64-apple-darwin"],
    )
    declare_rustfmt_toolchains(
        version = "1.92.0",
        rustfmt_version = "1.92.0",
        edition = "2024",
        execs = exec_triples,
    )
    declare_rust_analyzer_toolchains(
        version = "1.92.0",
        rust_analyzer_version = "1.92.0",
        execs = exec_triples,
    )
    constraints = []
    for rule_name, rule in native.existing_rules().items():
        if rule_name not in before and rule["kind"] == "toolchain":
            constraints.extend(rule["exec_compatible_with"])
            constraints.extend(rule["target_compatible_with"])

    _os_constraint_test(name = "os_constraint_unit_test")
    _declared_constraints_test(name = "declared_constraints_test", constraints = constraints)
    native.test_suite(
        name = name,
        tests = [":os_constraint_unit_test", ":declared_constraints_test"],
    )

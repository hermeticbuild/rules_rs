"""Tests that the Clippy repository's targets run from their own runfiles."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("@rust_toolchain_labels//:defs.bzl", "rust_toolchain_component_label")

def _runfiles_test_impl(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[DefaultInfo]
    binary = info.files.to_list()[0]
    lib_dir = binary.dirname.rpartition("/")[0] + "/lib"
    driver_dirs = [
        f.dirname
        for f in info.default_runfiles.files.to_list()
        if f.basename.startswith("librustc_driver-")
    ]

    # The loader searches ../lib of the binary, which copied runfiles have only
    # when the library is listed at that path.
    asserts.equals(env, [lib_dir], driver_dirs)
    return analysistest.end(env)

_runfiles_test = analysistest.make(_runfiles_test_impl)

def clippy_repository_test_suite(name):
    """Checks where the runfiles of the Clippy binaries hold the rustc driver library.

    Args:
        name: Test suite name.
    """
    tests = []
    for binary in ["cargo_clippy_bin", "clippy_driver_bin"]:
        _runfiles_test(
            name = binary + "_runfiles_test",
            target_under_test = rust_toolchain_component_label("@clippy_linux_x86_64_1_92_0//:" + binary),
        )
        tests.append(":" + binary + "_runfiles_test")
    native.test_suite(name = name, tests = tests)

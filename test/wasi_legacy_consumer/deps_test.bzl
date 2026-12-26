"""Checks which dependencies `all_crate_deps()` selects for a platform."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _deps_test_impl(ctx):
    env = analysistest.begin(ctx)
    files = analysistest.target_under_test(env)[DefaultInfo].files.to_list()
    asserts.equals(env, sorted(ctx.attr.crates), sorted([file.owner.name for file in files]))
    return analysistest.end(env)

def _make_test(platform):
    return analysistest.make(
        _deps_test_impl,
        attrs = {"crates": attr.string_list()},
        config_settings = {"//command_line_option:platforms": str(platform)},
    )

linux_deps_test = _make_test(Label("@my_rs//rs/platforms:x86_64-unknown-linux-gnu"))
wasip1_deps_test = _make_test(Label("@rules_rust//rust/platform:wasip1"))
wasip1_threads_deps_test = _make_test(Label("//:wasip1_threads"))
wasip2_deps_test = _make_test(Label("@rules_rust//rust/platform:wasip2"))

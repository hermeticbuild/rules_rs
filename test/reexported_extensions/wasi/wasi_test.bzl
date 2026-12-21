"""Checks which crate dependencies a WASI Preview 2 platform selects."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

_SelectedInfo = provider(doc = "Selected values.", fields = ["values"])

def _selected_impl(ctx):
    return [_SelectedInfo(values = ctx.attr.values)]

selected = rule(
    implementation = _selected_impl,
    doc = "Records the values a select chose.",
    attrs = {"values": attr.string_list()},
)

def _wasip2_deps_test_impl(ctx):
    env = analysistest.begin(ctx)
    values = analysistest.target_under_test(env)[_SelectedInfo].values
    asserts.true(env, [v for v in values if "itoa" in v], "no WASI Preview 2 dependency in %s" % values)
    asserts.false(env, [v for v in values if "cfg-if" in v], "WASI Preview 1 dependency in %s" % values)
    return analysistest.end(env)

wasip2_deps_test = analysistest.make(
    _wasip2_deps_test_impl,
    config_settings = {"//command_line_option:platforms": str(Label(":wasm32_wasip2"))},
)

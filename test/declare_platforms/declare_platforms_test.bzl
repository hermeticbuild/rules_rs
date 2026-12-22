"""Checks which rules_rs config setting a platform matches."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

TRIPLES = [
    "armv7-unknown-linux-musleabihf",
    "x86_64-pc-windows-gnu",
    "x86_64-unknown-linux-musl",
]

_SelectedInfo = provider(doc = "The selected value.", fields = ["value"])

def _selected_impl(ctx):
    return [_SelectedInfo(value = ctx.attr.value)]

selected = rule(
    implementation = _selected_impl,
    doc = "Records the value a select chose.",
    attrs = {"value": attr.string()},
)

def selected_triple():
    return select({
        "@rules_rs//rs/platforms/config:" + triple: triple
        for triple in TRIPLES
    } | {"//conditions:default": "none"})

def _matches_test(triple):
    def impl(ctx):
        env = analysistest.begin(ctx)
        asserts.equals(env, triple, analysistest.target_under_test(env)[_SelectedInfo].value)
        return analysistest.end(env)

    return analysistest.make(
        impl,
        config_settings = {"//command_line_option:platforms": str(Label("@renamed_rules_rs//:" + triple))},
    )

armv7_musleabihf_test = _matches_test("armv7-unknown-linux-musleabihf")
x86_64_windows_gnu_test = _matches_test("x86_64-pc-windows-gnu")
x86_64_musl_test = _matches_test("x86_64-unknown-linux-musl")

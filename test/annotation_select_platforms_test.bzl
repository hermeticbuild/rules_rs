"""Checks which platforms get the features and flags of a crate.annotation_select for macOS."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _annotation_select_platforms_test_impl(ctx):
    env = analysistest.begin(ctx)
    argv = [action for action in analysistest.target_actions(env) if action.mnemonic == "Rustc"][0].argv
    for cfg in ['feature="native"', "word_backend"]:
        asserts.equals(env, ctx.attr.selected, any([cfg in arg for arg in argv]), cfg)
    return analysistest.end(env)

def _make_test(target_triple):
    return analysistest.make(
        _annotation_select_platforms_test_impl,
        attrs = {"selected": attr.bool()},
        config_settings = {
            "//command_line_option:platforms": str(Label("@rules_rs//rs/platforms:" + target_triple)),
            str(Label("@rules_rs//rs/private:source_stdlib_building")): True,
            str(Label("@rules_rust//rust/settings:default_allocator_library")): str(Label("@rules_rust//rust/private/cc:empty")),
        },
    )

_macos_arm64_test = _make_test("aarch64-apple-darwin")
_macos_x86_64_test = _make_test("x86_64-apple-darwin")
_catalyst_arm64_test = _make_test("aarch64-apple-ios-macabi")
_catalyst_x86_64_test = _make_test("x86_64-apple-ios-macabi")
_linux_x86_64_test = _make_test("x86_64-unknown-linux-gnu")

def annotation_select_platforms_test(name, target):
    tests = {
        "macos_arm64": (_macos_arm64_test, True),
        "macos_x86_64": (_macos_x86_64_test, True),
        # Mac Catalyst also matches the condition of macOS, unlike in Cargo. It must not get only one of them.
        "catalyst_arm64": (_catalyst_arm64_test, True),
        "catalyst_x86_64": (_catalyst_x86_64_test, True),
        "linux_x86_64": (_linux_x86_64_test, False),
    }
    for platform, (test, selected) in tests.items():
        test(
            name = "%s_%s" % (name, platform),
            selected = selected,
            target_under_test = target,
        )
    native.test_suite(
        name = name,
        tests = ["%s_%s" % (name, platform) for platform in tests],
    )

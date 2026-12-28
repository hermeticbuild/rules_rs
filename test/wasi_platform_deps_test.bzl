"""Builds a crate with WASI-specific dependencies for each WASI target."""

load("@bazel_skylib//rules:build_test.bzl", "build_test")

_EXTRA_TOOLCHAINS = "//command_line_option:extra_toolchains"
_PLATFORMS = "//command_line_option:platforms"

def _wasi_transition_impl(settings, attr):
    return {
        _EXTRA_TOOLCHAINS: settings[_EXTRA_TOOLCHAINS] + attr.extra_toolchains,
        _PLATFORMS: [str(attr.platform)],
    }

_wasi_transition = transition(
    implementation = _wasi_transition_impl,
    inputs = [_EXTRA_TOOLCHAINS],
    outputs = [
        _EXTRA_TOOLCHAINS,
        _PLATFORMS,
    ],
)

def _wasi_build_impl(ctx):
    return [DefaultInfo(files = depset(transitive = [crate[DefaultInfo].files for crate in ctx.attr.crate]))]

_wasi_build = rule(
    implementation = _wasi_build_impl,
    attrs = {
        "crate": attr.label(
            cfg = _wasi_transition,
            mandatory = True,
        ),
        "extra_toolchains": attr.string_list(),
        "platform": attr.label(mandatory = True),
    },
)

def wasi_platform_deps_test(name = "wasi_platform_deps_test"):
    # A platform from before rules_rs, which does not set the threads constraint.
    native.platform(
        name = "legacy_wasip1",
        constraint_values = [
            "@platforms//cpu:wasm32",
            "@platforms//os:wasi",
            "@rules_rust//rust/platform:wasi_preview_1",
        ],
    )

    targets = []
    for hub, platform, extra_toolchains in [
        ("wasi_platform_deps", "@rules_rs//rs/platforms:wasm32-wasip1", []),
        ("wasi_platform_deps", "@rules_rs//rs/platforms:wasm32-wasip1-threads", []),
        ("wasi_platform_deps", "@rules_rs//rs/platforms:wasm32-wasip2", []),
        ("wasi_platform_deps_both_plain", ":legacy_wasip1", []),
        ("wasi_platform_deps_both_plain", "@rules_rs//rs/platforms:wasm32-wasip2", []),
        ("wasi_platform_deps_both_plain_and_threads", ":legacy_wasip1", []),
        ("wasi_platform_deps_both_plain_and_threads", "@rules_rs//rs/platforms:wasm32-wasip1-threads", []),
        ("wasi_platform_deps_legacy", ":legacy_wasip1", []),
        ("wasi_platform_deps_legacy", "@rules_rs//rs/platforms:wasm32-wasip1-threads", []),
        ("wasi_platform_deps_nightly_2024_06_12", ":legacy_wasip1", ["@legacy_rust_1_80_toolchains//:all"]),
        ("wasi_platform_deps_rust_1_80", ":legacy_wasip1", ["@legacy_rust_1_80_toolchains//:all"]),
        ("wasi_platform_deps_wasi_rust_1_80", ":legacy_wasip1", ["@legacy_rust_1_80_toolchains//:all"]),
        ("wasi_platform_deps_wasi_rust_1_81", ":legacy_wasip1", []),
    ]:
        target = "%s_%s" % (hub, platform.rpartition(":")[2])
        _wasi_build(
            name = target,
            crate = "@%s//consumer-0.1.0" % hub,
            extra_toolchains = extra_toolchains,
            platform = platform,
            tags = ["manual"],
        )
        targets.append(target)

    # The build script of info must get the features and annotations that the library gets.
    # codec forwards a feature to a dependency that only the other plain name enables.
    # split_codec requires a dependency for one plain name that is optional for the other.
    for hub, crate in [
        ("wasi_platform_deps_both_plain", "codec"),
        ("wasi_platform_deps_both_plain", "info"),
        ("wasi_platform_deps_both_plain", "split_codec"),
        ("wasi_platform_deps_both_plain_and_threads", "codec"),
        ("wasi_platform_deps_both_plain_and_threads", "info"),
        ("wasi_platform_deps_both_plain_and_threads", "split_codec"),
        ("wasi_platform_deps_wasi_rust_1_81", "info"),
    ]:
        target = "%s_%s" % (hub, crate)
        _wasi_build(
            name = target,
            crate = "@%s//%s-0.1.0" % (hub, crate),
            platform = ":legacy_wasip1",
            tags = ["manual"],
        )
        targets.append(target)

    build_test(
        name = name,
        targets = targets,
    )

"""Expose a Cargo dependency under its local Rust name without recompiling it."""

load("@bazel_skylib//lib:structs.bzl", "structs")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_rust//rust:defs.bzl", "rust_common")

def _renamed_crate_impl(ctx):
    actual = ctx.attr.actual
    info = structs.to_dict(actual[rust_common.crate_info])

    # Keep the original owner so explicit aliases still take precedence.
    info["name"] = ctx.attr.crate_name
    providers = [
        actual[DefaultInfo],
        rust_common.create_crate_info(**info),
        actual[rust_common.dep_info],
    ]
    if CcInfo in actual:
        providers.append(actual[CcInfo])
    return providers

renamed_crate = rule(
    implementation = _renamed_crate_impl,
    attrs = {
        "actual": attr.label(mandatory = True, providers = [rust_common.crate_info, rust_common.dep_info]),
        "crate_name": attr.string(mandatory = True),
    },
)

"""Builds with toolchains from a toolchains extension re-exported by another module."""

load("@aliased_rules_rust//:defs.bzl", ALIASED_RUST_TOOLCHAIN_TYPE = "RUST_TOOLCHAIN_TYPE")
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("@reexported_extensions//:defs.bzl", "RUSTFMT_TOOLCHAIN_TYPE", "RUST_TOOLCHAIN_TYPE", "StdLibInfo")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

_EXTRA_TOOLCHAINS = "//command_line_option:extra_toolchains"
_PLATFORMS = "//command_line_option:platforms"
_RUST_TOOLCHAIN_TYPE = Label("@rules_rust//rust:toolchain_type")
_REEXPORTED_TOOLCHAINS = [
    "@reexported_rust_toolchains//rustc:all",
    "@reexported_rust_toolchains//rustfmt:all",
]

def _with_reexported_toolchains_impl(settings, attr):
    return {
        _EXTRA_TOOLCHAINS: _REEXPORTED_TOOLCHAINS + settings[_EXTRA_TOOLCHAINS],
        _PLATFORMS: [attr.platform] if attr.platform else settings[_PLATFORMS],
    }

_with_reexported_toolchains = transition(
    implementation = _with_reexported_toolchains_impl,
    inputs = [_EXTRA_TOOLCHAINS, _PLATFORMS],
    outputs = [_EXTRA_TOOLCHAINS, _PLATFORMS],
)

_InputReposInfo = provider(
    doc = "The repositories of the files that a target's actions read.",
    fields = ["repos"],
)

_RustcOutputsInfo = provider(
    doc = "The crate name and output directory of each rustc action of a target.",
    fields = ["outputs"],
)

def _input_repos_aspect_impl(target, _ctx):
    repos = {}
    outputs = []
    for action in target.actions:
        for f in action.inputs.to_list():
            repos[f.owner.repo_name if f.owner else ""] = None
        if action.mnemonic == "Rustc":
            flags = {}
            for arg in action.argv:
                for flag in ("--crate-name=", "--out-dir="):
                    if arg.startswith(flag):
                        flags[flag] = arg.removeprefix(flag)
            outputs.append((flags.get("--crate-name="), flags.get("--out-dir=")))
    return [_InputReposInfo(repos = sorted(repos)), _RustcOutputsInfo(outputs = outputs)]

_input_repos_aspect = aspect(implementation = _input_repos_aspect_impl)

def _reexported_toolchains_binary_impl(ctx):
    binary = ctx.attr.binary[0]
    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(output = executable, target_file = binary[DefaultInfo].files_to_run.executable)
    return [
        DefaultInfo(
            executable = executable,
            runfiles = ctx.runfiles([executable]).merge(binary[DefaultInfo].default_runfiles),
        ),
        binary[_InputReposInfo],
        binary[_RustcOutputsInfo],
    ]

reexported_toolchains_binary = rule(
    implementation = _reexported_toolchains_binary_impl,
    doc = "Builds a binary with the re-exported extension's toolchains registered first, optionally for another platform.",
    attrs = {
        "binary": attr.label(
            aspects = [_input_repos_aspect],
            cfg = _with_reexported_toolchains,
            executable = True,
            mandatory = True,
        ),
        "platform": attr.label(doc = "The target platform, if not the default."),
    },
    executable = True,
)

_ResolvedTargetInfo = provider(
    doc = "The target of the Rust toolchain resolved for a platform, if any.",
    fields = ["target"],
)

def _resolved_rust_target_impl(toolchain_type):
    def impl(ctx):
        toolchain = ctx.toolchains[toolchain_type]
        return [_ResolvedTargetInfo(target = toolchain.target_flag_value if toolchain else None)]

    return impl

_resolved_reexported_rust_target = rule(
    implementation = _resolved_rust_target_impl(RUST_TOOLCHAIN_TYPE),
    toolchains = [config_common.toolchain_type(RUST_TOOLCHAIN_TYPE, mandatory = False)],
)

_resolved_aliased_rust_target = rule(
    implementation = _resolved_rust_target_impl(ALIASED_RUST_TOOLCHAIN_TYPE),
    toolchains = [config_common.toolchain_type(ALIASED_RUST_TOOLCHAIN_TYPE, mandatory = False)],
)

def _with_extra_toolchains_impl(settings, attr):
    return {
        _EXTRA_TOOLCHAINS: attr.extra_toolchains + settings[_EXTRA_TOOLCHAINS],
        _PLATFORMS: [attr.platform],
    }

_with_extra_toolchains = transition(
    implementation = _with_extra_toolchains_impl,
    inputs = [_EXTRA_TOOLCHAINS],
    outputs = [_EXTRA_TOOLCHAINS, _PLATFORMS],
)

def _rust_target_for_platform_impl(ctx):
    return [ctx.attr.resolved[0][_ResolvedTargetInfo]]

_rust_target_for_platform = rule(
    implementation = _rust_target_for_platform_impl,
    attrs = {
        "extra_toolchains": attr.string_list(mandatory = True),
        "platform": attr.label(mandatory = True),
        "resolved": attr.label(cfg = _with_extra_toolchains, mandatory = True),
    },
)

def _resolved_target_test_impl(ctx):
    env = analysistest.begin(ctx)
    target = analysistest.target_under_test(env)[_ResolvedTargetInfo].target
    asserts.equals(env, ctx.attr.want or None, target)
    return analysistest.end(env)

_resolved_target_test = analysistest.make(
    _resolved_target_test_impl,
    attrs = {"want": attr.string()},
)

# For each re-exported toolchains extension, the rule that resolves its copy of
# rules_rust's Rust toolchain type, and its toolchains.
_TOOLCHAINS = {
    "aliased": (_resolved_aliased_rust_target, ["@aliased_rust_toolchains//rustc:all"]),
    "reexported": (_resolved_reexported_rust_target, ["@reexported_rust_toolchains//rustc:all"]),
}

def resolved_target_test(name, platform, want, toolchains = "reexported"):
    """Checks the target of a re-exported Rust toolchain resolved for a platform.

    Args:
      name: Name of the test.
      platform: The target platform. The host platform's doesn't matter.
      want: The toolchain's target, or "" for none.
      toolchains: The re-exported toolchains, "reexported" or "aliased".
    """
    resolved_rule, extra_toolchains = _TOOLCHAINS[toolchains]
    resolved_rule(name = name + "_resolved", tags = ["manual"])
    _rust_target_for_platform(
        name = name + "_target",
        extra_toolchains = extra_toolchains,
        platform = platform,
        resolved = ":" + name + "_resolved",
        tags = ["manual"],
    )
    _resolved_target_test(name = name, target_under_test = ":" + name + "_target", want = want)

def _resolved_rustfmt_impl(ctx):
    rustfmt = ctx.toolchains[RUSTFMT_TOOLCHAIN_TYPE].rustfmt
    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(output = executable, target_file = rustfmt, is_executable = True)
    return [DefaultInfo(executable = executable)]

resolved_rustfmt = rule(
    implementation = _resolved_rustfmt_impl,
    doc = "Links the rustfmt of the re-exported module's rules_rust.",
    executable = True,
    toolchains = [RUSTFMT_TOOLCHAIN_TYPE],
)

def _input_repos_test_impl(ctx):
    env = analysistest.begin(ctx)
    repos = analysistest.target_under_test(env)[_InputReposInfo].repos
    for prefix in ctx.attr.expected_prefixes:
        asserts.true(env, [r for r in repos if r.startswith(prefix)], "no input from %s in %s" % (prefix, repos))
    for prefix in ctx.attr.unexpected_prefixes:
        asserts.false(env, [r for r in repos if r.startswith(prefix)], "input from %s in %s" % (prefix, repos))
    return analysistest.end(env)

input_repos_test = analysistest.make(
    _input_repos_test_impl,
    doc = "Checks which repositories the actions building a binary read from.",
    attrs = {
        "expected_prefixes": attr.string_list(),
        "unexpected_prefixes": attr.string_list(),
    },
)

def _stdlib_provider_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.true(env, StdLibInfo in analysistest.target_under_test(env), "no StdLibInfo of the re-exporting module's rules_rust")
    return analysistest.end(env)

stdlib_provider_test = analysistest.make(
    _stdlib_provider_test_impl,
    doc = "Checks that the re-exporting module's own rust_toolchain accepts a standard library.",
)

def _stdlib_owner_test_impl(ctx):
    env = unittest.begin(ctx)
    ccinfo = ctx.toolchains[_RUST_TOOLCHAIN_TYPE].libstd_and_allocator_ccinfo
    owners = [i.owner for i in ccinfo.linking_context.linker_inputs.to_list()]
    asserts.true(
        env,
        [o for o in owners if "+toolchains+rust_stdlib_" in o.repo_name and o.name.startswith("rust_std-")],
        "no linker input owned by a public standard library target in %s" % owners,
    )
    return unittest.end(env)

stdlib_owner_test = unittest.make(
    _stdlib_owner_test_impl,
    doc = "Checks that the public standard library target owns the linker inputs of the resolved toolchain.",
    toolchains = [_RUST_TOOLCHAIN_TYPE],
)

def _rustc_outputs_impl(ctx):
    return [_RustcOutputsInfo(outputs = [o for b in ctx.attr.binaries for o in b[_RustcOutputsInfo].outputs])]

rustc_outputs = rule(
    implementation = _rustc_outputs_impl,
    doc = "Collects the rustc outputs of binaries built with reexported_toolchains_binary.",
    attrs = {"binaries": attr.label_list(providers = [_RustcOutputsInfo])},
)

def _distinct_rustc_outputs_test_impl(ctx):
    env = analysistest.begin(ctx)
    outputs = analysistest.target_under_test(env)[_RustcOutputsInfo].outputs
    asserts.true(env, outputs, "no rustc actions")
    for crate_name, out_dir in outputs:
        asserts.true(env, crate_name and out_dir, "rustc action without a crate name and output directory in %s" % outputs)
    seen = {}
    for output in outputs:
        asserts.false(env, output in seen, "rustc actions share a crate name and output directory, and so their intermediate files: %s" % (output,))
        seen[output] = None
    return analysistest.end(env)

distinct_rustc_outputs_test = analysistest.make(
    _distinct_rustc_outputs_test_impl,
    doc = "Checks that no two rustc actions write intermediate files with the same names to the same directory.",
)

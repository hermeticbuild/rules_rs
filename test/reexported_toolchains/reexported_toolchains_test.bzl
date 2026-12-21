"""Builds with toolchains from a toolchains extension re-exported by another module."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load("@reexported_extensions//:defs.bzl", "RUSTFMT_TOOLCHAIN_TYPE", "StdLibInfo")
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

def _input_repos_aspect_impl(target, _ctx):
    repos = {}
    for action in target.actions:
        for f in action.inputs.to_list():
            repos[f.owner.repo_name if f.owner else ""] = None
    return [_InputReposInfo(repos = sorted(repos))]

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

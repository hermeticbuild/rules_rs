"""Analysis tests for workspace-declared Rustfmt and rust-analyzer toolchains."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//rs/toolchains:declare_rust_analyzer_toolchains.bzl", "declare_rust_analyzer_toolchains")
load("//rs/toolchains:declare_rustfmt_toolchains.bzl", "declare_rustfmt_toolchains")

_RUSTFMT_TOOLCHAIN = "@rules_rust//rust/rustfmt:toolchain_type"
_RUST_ANALYZER_TOOLCHAIN = "@rules_rust//rust/rust_analyzer:toolchain_type"
_PLATFORM = "//command_line_option:platforms"
_PACKAGE = "//rs/toolchains/tests:"

_ResolvedToolToolchains = provider(fields = ["rustfmt", "rust_analyzer"])

def _resolved_tool_toolchains_impl(ctx):
    return [_ResolvedToolToolchains(
        rustfmt = ctx.toolchains[_RUSTFMT_TOOLCHAIN],
        rust_analyzer = ctx.toolchains[_RUST_ANALYZER_TOOLCHAIN],
    )]

_resolved_tool_toolchains = rule(
    implementation = _resolved_tool_toolchains_impl,
    toolchains = [_RUSTFMT_TOOLCHAIN, _RUST_ANALYZER_TOOLCHAIN],
)

def _selection_test_impl(ctx):
    env = analysistest.begin(ctx)
    resolved = analysistest.target_under_test(env)[_ResolvedToolToolchains]

    rustfmt = resolved.rustfmt
    asserts.equals(env, "rustfmt", rustfmt.rustfmt.basename)
    asserts.equals(env, "rustc", rustfmt.rustc.basename)
    asserts.true(env, bool(rustfmt.rustc_lib.to_list()))

    rust_analyzer = resolved.rust_analyzer
    asserts.equals(env, "rust-analyzer", rust_analyzer.rust_analyzer.basename)
    asserts.equals(env, "rustc", rust_analyzer.rustc.basename)
    asserts.true(env, bool(rust_analyzer.rustc_srcs[DefaultInfo].files.to_list()))
    asserts.equals(env, "rust-analyzer-proc-macro-srv", rust_analyzer.proc_macro_srv.basename)

    return analysistest.end(env)

def _selection_test(exec_triple = "x86_64-unknown-linux-gnu"):
    return analysistest.make(
        _selection_test_impl,
        config_settings = {
            _PLATFORM: str(Label("//rs/platforms:" + exec_triple)),
            "//command_line_option:extra_execution_platforms": [str(Label("//rs/platforms:" + exec_triple))],
            "//command_line_option:extra_toolchains": [
                str(Label(_PACKAGE + "linux_x86_64_rustfmt_1_92_0")),
                str(Label(_PACKAGE + "linux_x86_64_rust_analyzer_1_92_0")),
            ],
        },
    )

_linux_x86_64_test = _selection_test()

def declare_tool_toolchains_test_suite(name):
    """Checks resolution of workspace-declared Rustfmt and rust-analyzer toolchains.

    Args:
        name: Test suite name.
    """
    declare_rustfmt_toolchains(
        version = "1.92.0",
        rustfmt_version = "1.92.0",
        edition = "2024",
        execs = ["x86_64-unknown-linux-gnu"],
    )
    declare_rust_analyzer_toolchains(
        version = "1.92.0",
        rust_analyzer_version = "1.92.0",
        execs = ["x86_64-unknown-linux-gnu"],
    )
    _resolved_tool_toolchains(name = "resolved_tool_toolchains", tags = ["manual"])

    _linux_x86_64_test(
        name = "tool_toolchains_selection_test",
        target_under_test = ":resolved_tool_toolchains",
    )
    native.test_suite(
        name = name,
        tests = [":tool_toolchains_selection_test"],
    )

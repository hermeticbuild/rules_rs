"""Checks that each Rust tool's actions stage the rustc libraries where the tool loads them."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

_MIRI_TOOLCHAIN = "@rules_rs//rs/experimental/miri:sysroot_toolchain_type"
_RUST_TOOLCHAIN = "@rules_rust//rust:toolchain_type"
_RUSTFMT_TOOLCHAIN = "@rules_rust//rust/rustfmt:toolchain_type"

_ToolFilesInfo = provider(
    doc = "A tool binary and the files an action that runs it stages.",
    fields = ["binary", "files"],
)

def _miri_files_impl(ctx):
    toolchain = ctx.toolchains[_MIRI_TOOLCHAIN]
    return [_ToolFilesInfo(binary = toolchain.miri, files = toolchain.all_files)]

def _rustfmt_files_impl(ctx):
    toolchain = ctx.toolchains[_RUSTFMT_TOOLCHAIN]
    return [_ToolFilesInfo(binary = toolchain.rustfmt, files = toolchain.all_files)]

def _clippy_files_impl(ctx):
    toolchain = ctx.toolchains[_RUST_TOOLCHAIN]
    return [_ToolFilesInfo(binary = toolchain.clippy_driver, files = toolchain.all_files)]

miri_files = rule(
    implementation = _miri_files_impl,
    toolchains = [_MIRI_TOOLCHAIN],
)

rustfmt_files = rule(
    implementation = _rustfmt_files_impl,
    toolchains = [_RUSTFMT_TOOLCHAIN],
)

clippy_files = rule(
    implementation = _clippy_files_impl,
    toolchains = [_RUST_TOOLCHAIN],
)

def _tool_rustc_lib_test_impl(ctx):
    env = analysistest.begin(ctx)
    info = analysistest.target_under_test(env)[_ToolFilesInfo]
    binary = info.binary

    # A sandbox or remote executor stages only these files, so the driver
    # library must be among them at the path the binary's loader searches:
    # ../lib on Unix, the binary's own directory on Windows.
    if binary.extension == "exe":
        lib_dir = binary.dirname
    else:
        lib_dir = binary.dirname.rpartition("/")[0] + "/lib"
    driver_dirs = [
        f.dirname
        for f in info.files.to_list()
        if f.basename.startswith(("librustc_driver-", "rustc_driver-"))
    ]
    asserts.true(env, len(driver_dirs) > 0, "Expected a rustc driver library in the files for {}".format(binary.path))
    asserts.true(
        env,
        lib_dir in driver_dirs,
        "Expected the rustc driver library in {}, where {} loads it from, got {}".format(lib_dir, binary.path, driver_dirs),
    )
    return analysistest.end(env)

tool_rustc_lib_test = analysistest.make(_tool_rustc_lib_test_impl)

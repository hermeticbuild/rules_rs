load(":rust_repository_utils.bzl", "RUST_PREVIEW_REPOSITORY_ATTR", "install_rust_preview")

_build_file_tmpl = """\
filegroup(
    name = "clippy_driver_bin",
    srcs = ["bin/clippy-driver{binary_ext}"],
    data = [":rustc_lib"],
    visibility = ["//visibility:public"],
)

filegroup(
    name = "cargo_clippy_bin",
    srcs = ["bin/cargo-clippy{binary_ext}"],
    data = [":rustc_lib"],
    visibility = ["//visibility:public"],
)

{rustc_lib}
"""

def _clippy_repository_impl(rctx):
    # rust_toolchain runs clippy-driver and cargo-clippy from its sysroot.
    return install_rust_preview(rctx, "clippy", _build_file_tmpl, runs_from_sysroot = True)

clippy_repository = repository_rule(
    implementation = _clippy_repository_impl,
    attrs = RUST_PREVIEW_REPOSITORY_ATTR,
)

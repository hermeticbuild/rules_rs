load(":rust_repository_utils.bzl", "RUST_PREVIEW_REPOSITORY_ATTR", "install_rust_preview")

_build_file_tmpl = """\
# rust_toolchain runs copies of these files next to the libraries of its own
# sysroot, so it takes them without the data of the filegroups below.
exports_files([
    "bin/cargo-clippy{binary_ext}",
    "bin/clippy-driver{binary_ext}",
])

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
    return install_rust_preview(rctx, "clippy", _build_file_tmpl)

clippy_repository = repository_rule(
    implementation = _clippy_repository_impl,
    attrs = RUST_PREVIEW_REPOSITORY_ATTR,
)

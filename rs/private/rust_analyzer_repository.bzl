load(":rust_repository_utils.bzl", "RUST_PREVIEW_REPOSITORY_ATTR", "install_rust_preview")

_build_file_tmpl = """\
filegroup(
    name = "rust_analyzer",
    srcs = ["bin/rust-analyzer{binary_ext}"],
    data = [":rustc_lib"],
    visibility = ["//visibility:public"],
)

{rustc_lib}
"""

def _rust_analyzer_repository_impl(rctx):
    return install_rust_preview(rctx, "rust-analyzer", _build_file_tmpl)

rust_analyzer_repository = repository_rule(
    implementation = _rust_analyzer_repository_impl,
    attrs = RUST_PREVIEW_REPOSITORY_ATTR,
)

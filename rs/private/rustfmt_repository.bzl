load(":canonical_labels.bzl", "canonicalize_labels")
load(":rust_repository_utils.bzl", "RUST_PREVIEW_REPOSITORY_ATTR", "install_rust_preview")

_build_file_tmpl = canonicalize_labels("""\
load("@rules_shell//shell:sh_binary.bzl", "sh_binary")

filegroup(
    name = "rustfmt_bin",
    srcs = ["bin/rustfmt{binary_ext}"],
    data = [":rustc_lib"],
    visibility = ["//visibility:public"],
)

sh_binary(
    name = "rustfmt",
    srcs = [":rustfmt_bin"],
    data = [":rustc_lib"],
    visibility = ["//visibility:public"],
)

{rustc_lib}
""")

def _rustfmt_repository_impl(rctx):
    return install_rust_preview(rctx, "rustfmt", _build_file_tmpl)

rustfmt_repository = repository_rule(
    implementation = _rustfmt_repository_impl,
    attrs = RUST_PREVIEW_REPOSITORY_ATTR,
)

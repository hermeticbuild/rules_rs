load("//rs/private:rust_repository_utils.bzl", "RUST_PREVIEW_REPOSITORY_ATTR", "install_rust_preview")

_BUILD_FOR_MIRI_TEMPLATE = """\
filegroup(
    name = "miri",
    srcs = ["bin/miri{binary_ext}"],
    visibility = ["//visibility:public"],
)

{rustc_lib}"""

def _miri_repository_impl(rctx):
    return install_rust_preview(rctx, "miri", _BUILD_FOR_MIRI_TEMPLATE)

miri_repository = repository_rule(
    implementation = _miri_repository_impl,
    attrs = RUST_PREVIEW_REPOSITORY_ATTR,
)

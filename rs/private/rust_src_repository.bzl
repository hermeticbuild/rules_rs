load(":rust_repository_utils.bzl", "RUST_SRC_REPOSITORY_ATTR", "download_rust_src", "rust_src_archive")

def _rust_src_repository_impl(rctx):
    archive = rust_src_archive(rctx.attr.version, rctx.attr.iso_date)
    download_rust_src(rctx, archive, output = "lib/rustlib/src")
    rctx.file(
        "lib/rustlib/src/BUILD.bazel",
        """\
filegroup(
    name = "rustc_srcs",
    srcs = glob(["**/*"]),
    visibility = ["//visibility:public"],
)
""",
    )

    return rctx.repo_metadata(reproducible = True)

rust_src_repository = repository_rule(
    implementation = _rust_src_repository_impl,
    attrs = RUST_SRC_REPOSITORY_ATTR,
)

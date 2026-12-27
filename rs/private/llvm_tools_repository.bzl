"""llvm-tools component of a Rust release.

rustc writes coverage profiles with the LLVM it was built against.
@llvm//tools:llvm-profdata is a separate LLVM and rejects profiles whose
version it does not understand. The llvm-tools component shipped with rustc
merges the profiles rustc writes.
"""

load("@rules_rust//rust/platform:triple.bzl", "triple")
load("@rules_rust//rust/platform:triple_mappings.bzl", "system_to_binary_ext")
load(":rust_repository_utils.bzl", "RUST_REPOSITORY_COMMON_ATTR", "download_and_extract")

_build_file_tmpl = """\
filegroup(
    name = "llvm_cov",
    srcs = ["lib/rustlib/{target_triple}/bin/llvm-cov{binary_ext}"],
    visibility = ["//visibility:public"],
)

filegroup(
    name = "llvm_profdata",
    srcs = ["lib/rustlib/{target_triple}/bin/llvm-profdata{binary_ext}"],
    visibility = ["//visibility:public"],
)

filegroup(
    name = "llvm_lib",
    srcs = glob(
        [
            "lib/rustlib/{target_triple}/lib/libLLVM*.so*",
            "lib/rustlib/{target_triple}/lib/libLLVM*.dylib",
            "lib/rustlib/{target_triple}/lib/*.dll",
            "lib/rustlib/{target_triple}/bin/*.dll",
        ],
        allow_empty = True,
    ),
    visibility = ["//visibility:public"],
)
"""

def _llvm_tools_repository_impl(rctx):
    exec_triple = triple(rctx.attr.triple)

    # The component archive is llvm-tools-<version>-<triple> and the tools live
    # under the inner llvm-tools-preview directory, next to the libLLVM they
    # load via $ORIGIN/../lib.
    download_and_extract(rctx, "llvm-tools", "llvm-tools-preview", exec_triple)
    rctx.file(
        "BUILD.bazel",
        _build_file_tmpl.format(
            binary_ext = system_to_binary_ext(exec_triple.system),
            target_triple = exec_triple.str,
        ),
    )

    return rctx.repo_metadata(reproducible = True)

llvm_tools_repository = repository_rule(
    implementation = _llvm_tools_repository_impl,
    attrs = RUST_REPOSITORY_COMMON_ATTR,
)

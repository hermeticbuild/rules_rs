# Load the macros through Labels evaluated here, so that they come from this
# rules_rs even when the extension is re-exported from a module that maps the
# name rules_rs differently.
_DECLARE_RUSTC_TOOLCHAINS_BZL = str(Label("//rs/toolchains:declare_rustc_toolchains.bzl"))
_DECLARE_RUSTFMT_TOOLCHAINS_BZL = str(Label("//rs/toolchains:declare_rustfmt_toolchains.bzl"))
_DECLARE_RUST_ANALYZER_TOOLCHAINS_BZL = str(Label("//rs/toolchains:declare_rust_analyzer_toolchains.bzl"))
_RUST_STD_ADAPTER_BZL = str(Label("//rs/private:rust_std_adapter.bzl"))

def _toolchains_repository_impl(rctx):
    rctx.file(
        "BUILD.bazel",
        """\
alias(
    name = "library_notice",
    actual = "{library_notice}",
    tags = ["manual"],
    visibility = ["//visibility:public"],
)
""".format(library_notice = rctx.attr.library_notice),
    )

    # The standard library repositories use the rules_rust that this repository
    # sees, which may not be the one rules_rs itself uses.
    rctx.file(
        "rustc/rust_std_adapter.bzl",
        """\
load("@rules_rust//rust:rust_common.bzl", "rust_common")
load("{rust_std_adapter_bzl}", _rust_std_adapter = "rust_std_adapter")

rust_std_adapter = _rust_std_adapter(rust_common.stdlib_info)
""".format(rust_std_adapter_bzl = _RUST_STD_ADAPTER_BZL),
    )

    rctx.file(
        "rustc/BUILD.bazel",
        """\
load("{declare_rustc_toolchains_bzl}", "declare_rustc_toolchains")
load(":rust_std_adapter.bzl", "rust_std_adapter")

declare_rustc_toolchains(
    name = "default",
    version = {version},
    edition = {edition},
    extra_rustc_flags = {extra_rustc_flags},
    extra_exec_rustc_flags = {extra_exec_rustc_flags},
    target_triples = {target_triples},
    # Resolve default components among this extension's repositories, which
    # may not be the ones rules_rs itself uses.
    component_label = package_relative_label,
    rust_std_adapter = rust_std_adapter,
)
""".format(
            declare_rustc_toolchains_bzl = _DECLARE_RUSTC_TOOLCHAINS_BZL,
            version = repr(rctx.attr.version),
            edition = repr(rctx.attr.edition),
            extra_rustc_flags = repr(rctx.attr.extra_rustc_flags),
            extra_exec_rustc_flags = repr(rctx.attr.extra_exec_rustc_flags),
            target_triples = repr(rctx.attr.target_triples),
        ),
    )

    rctx.file(
        "rustfmt/BUILD.bazel",
        """\
load("{declare_rustfmt_toolchains_bzl}", "declare_rustfmt_toolchains")

declare_rustfmt_toolchains(
    version = {version},
    rustfmt_version = {rustfmt_version},
    edition = {edition},
    component_label = package_relative_label,
)
""".format(
            declare_rustfmt_toolchains_bzl = _DECLARE_RUSTFMT_TOOLCHAINS_BZL,
            version = repr(rctx.attr.version),
            rustfmt_version = repr(rctx.attr.rustfmt_version),
            edition = repr(rctx.attr.edition),
        ),
    )

    rctx.file(
        "rust-analyzer/BUILD.bazel",
        """\
load("{declare_rust_analyzer_toolchains_bzl}", "declare_rust_analyzer_toolchains")

declare_rust_analyzer_toolchains(
    version = {version},
    rust_analyzer_version = {rust_analyzer_version},
    component_label = package_relative_label,
)
""".format(
            declare_rust_analyzer_toolchains_bzl = _DECLARE_RUST_ANALYZER_TOOLCHAINS_BZL,
            version = repr(rctx.attr.version),
            rust_analyzer_version = repr(rctx.attr.rust_analyzer_version),
        ),
    )

    return rctx.repo_metadata(reproducible = True)

toolchains_repository = repository_rule(
    implementation = _toolchains_repository_impl,
    attrs = {
        "version": attr.string(mandatory = True),
        "library_notice": attr.label(allow_single_file = True, mandatory = True),
        "rustfmt_version": attr.string(mandatory = True),
        "rust_analyzer_version": attr.string(mandatory = True),
        "edition": attr.string(mandatory = True),
        "extra_rustc_flags": attr.string_list_dict(),
        "extra_exec_rustc_flags": attr.string_list_dict(),
        "target_triples": attr.string_list(mandatory = True),
    },
)

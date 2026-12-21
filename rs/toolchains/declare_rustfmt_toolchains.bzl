load("@rules_rust//rust:rustfmt_toolchain.bzl", "rustfmt_toolchain")
load("@rules_rust//rust/platform:triple.bzl", _parse_triple = "triple")
load("@rust_toolchain_labels//:defs.bzl", "rust_toolchain_component_label")
load("//rs/platforms:triples.bzl", "SUPPORTED_EXEC_TRIPLES")
load("//rs/toolchains:toolchain_utils.bzl", "rust_channel", "sanitize_version")

def declare_rustfmt_toolchains(
        *,
        version,
        rustfmt_version,
        edition,
        execs = SUPPORTED_EXEC_TRIPLES,
        component_label = None):
    if component_label == None:
        component_label = rust_toolchain_component_label
    version_key = sanitize_version(version)
    rustfmt_version_key = sanitize_version(rustfmt_version)
    channel = rust_channel(version)

    for triple in execs:
        exec_triple = _parse_triple(triple)
        triple_suffix = exec_triple.system + "_" + exec_triple.arch

        rustc_repo_label = "@rustc_{}_{}//:".format(triple_suffix, version_key)
        rustfmt_repo_label = "@rustfmt_{}_{}//:".format(triple_suffix, rustfmt_version_key)

        rustfmt_toolchain_name = "{}_{}_{}_rustfmt_toolchain".format(
            exec_triple.system,
            exec_triple.arch,
            version_key,
        )

        rustfmt_toolchain(
            name = rustfmt_toolchain_name,
            rustfmt = component_label("{}rustfmt_bin".format(rustfmt_repo_label)),
            rustc = component_label("{}rustc".format(rustc_repo_label)),
            rustc_lib = component_label("{}rustc_lib".format(rustfmt_repo_label)),
            visibility = ["//visibility:public"],
            tags = ["manual", "rust_version={}".format(version)],
        )

        native.toolchain(
            name = "{}_{}_rustfmt_{}".format(exec_triple.system, exec_triple.arch, version_key),
            exec_compatible_with = [
                Label("@platforms//os:" + exec_triple.system),
                Label("@platforms//cpu:" + exec_triple.arch),
            ],
            target_compatible_with = [],
            target_settings = [
                "@rules_rust//rust/toolchain/channel:" + channel,
            ],
            toolchain = rustfmt_toolchain_name,
            toolchain_type = "@rules_rust//rust/rustfmt:toolchain_type",
            visibility = ["//visibility:public"],
        )

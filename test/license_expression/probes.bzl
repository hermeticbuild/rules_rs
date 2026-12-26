"""Cargo license metadata probes that need no Rust toolchain."""

load("@rules_rs//rs/private:rust_crate.bzl", "rust_crate")

def cargo_license_probe(name, license_expression = "", license_file = None):
    """Declares a crate with license metadata and no library."""
    rust_crate(
        name = name,
        crate_name = name,
        purl = "pkg:cargo/{}@0.0.0".format(name),
        version = "0.0.0",
        aliases = {},
        deps = [],
        link_deps = [],
        data = [],
        crate_features = [],
        triples = [],
        conditional_crate_features = {},
        crate_root = "lib.rs",
        edition = "2021",
        rustc_flags = [],
        tags = [],
        target_compatible_with = [],
        links = "",
        build_script = False,
        build_script_data = [],
        build_deps = [],
        build_script_env = {},
        build_script_env_files = [],
        allow_build_script_to_detect_nonhermetic_paths = False,
        build_script_toolchains = [],
        build_script_tools = [],
        build_script_tags = [],
        is_proc_macro = False,
        has_lib = False,
        binaries = {},
        use_legacy_rules_rust_platforms = False,
        license_expression = license_expression,
        license_file = license_file,
    )

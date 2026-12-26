"""Config settings for Rust target triples."""

load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES", "triple_to_rust_constraint_set")

def declare_config_settings(targets = ALL_TARGET_TRIPLES):
    for target_triple in targets:
        native.config_setting(
            name = target_triple,
            constraint_values = triple_to_rust_constraint_set(target_triple),
            visibility = ["//visibility:public"],
        )

    # Matches every WASI target. See consumer_platform_label in //rs/private:select_utils.bzl.
    native.config_setting(
        name = "wasm32-wasi-fallback",
        constraint_values = [
            "@platforms//cpu:wasm32",
            "@platforms//os:wasi",
        ],
        visibility = ["//visibility:public"],
    )

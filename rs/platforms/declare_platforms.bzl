"""Platform definitions for Rust target triples."""

load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES", "llvm_repository", "triple_to_constraint_set", "unique_constraints")

def declare_platforms(targets = ALL_TARGET_TRIPLES, llvm = None):
    """Declares a platform for each target triple, named for the triple.

    The constraints of rules_rs and of the modules it depends on resolve as
    rules_rs sees them, whatever the calling module calls those modules. The
    rules_rust constraints, such as the WASI version, and any that a rules_rust
    patch adds, resolve in the calling package, so they belong to the copy of
    rules_rust the caller sees.

    rules_rs's config settings and toolchains check the WASI version in
    rules_rs's copy of rules_rust. A module with a copy of its own, such as one
    that re-exports rules_rs's rules_rust extension, should alias that copy's
    `//rust/platform:wasi_version` setting and its `wasi_preview_1` and
    `wasi_preview_2` values to rules_rs's copy's, for example with
    `rules_rust.patch`, or use rules_rs's published platforms in
    `@rules_rs//rs/platforms`. Otherwise its WASI Preview 2 platforms leave
    rules_rs's copy at its default, Preview 1. Toolchains that the module
    re-exports from rules_rs's toolchains extension reject such a platform, but
    rules_rs's own rules, such as its `rust_binary`, still compile for Preview 1
    on it. Alias the constraints wherever both copies' rules must agree.

    Args:
      targets: The target triples.
      llvm: The repository of the LLVM module whose C/C++ toolchains are
        registered, as the calling package sees it, such as `"@llvm"`, if it
        isn't the one rules_rs uses: for example, when the root module
        registers another version with `multiple_version_override`. Every
        apparent `@llvm//` label in the platforms' constraints then names that
        module's constraint instead of rules_rs's LLVM's: the libc, PIE and
        Windows ABI and CRT, and any that a rules_rust patch adds, such as an
        FPU. A canonical label, such as one a patch writes as
        `str(Label(...))`, is a pin and stays as it is. rules_rs's config
        settings and Rust toolchains check the Windows ABI and CRT in
        rules_rs's LLVM, so on Windows that module must alias its ABI and CRT
        settings and values to rules_rs's LLVM's; otherwise no Rust toolchain
        matches. On Bazel 8, a rules_rust patch should list that module's
        constraint itself, not an alias of it: Bazel 8 rejects a platform that
        sets a constraint both directly and through an alias. Pass the same
        `llvm` to `declare_config_settings`.
    """
    repository = llvm_repository(llvm)
    for target_triple in targets:
        native.platform(
            name = target_triple,
            constraint_values = unique_constraints(triple_to_constraint_set(target_triple, llvm_repository = repository)),
            visibility = ["//visibility:public"],
        )

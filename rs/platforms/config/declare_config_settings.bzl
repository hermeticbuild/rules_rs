"""Config settings for Rust target triples."""

load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES", "llvm_repository", "triple_to_rust_constraint_set", "unique_constraints")

def declare_config_settings(targets = ALL_TARGET_TRIPLES, llvm = None):
    """Declares a config setting for each target triple, named for the triple.

    Args:
      targets: The target triples.
      llvm: The repository of the LLVM module whose constraints apparent
        `@llvm//` labels name, as in `declare_platforms`. Pass the same `llvm`
        as to `declare_platforms`, so the settings match its platforms.
    """
    repository = llvm_repository(llvm)
    for target_triple in targets:
        native.config_setting(
            name = target_triple,
            constraint_values = unique_constraints(triple_to_rust_constraint_set(target_triple, llvm_repository = repository)),
            visibility = ["//visibility:public"],
        )

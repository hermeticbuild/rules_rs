"""Resolve compiler component labels in the toolchains extension's repositories.

These are the repositories of the extension that rules_rs uses, also for the
toolchains of an extension that another module re-exports.
TODO(https://github.com/hermeticbuild/rules_rs/issues/451): Use the
components of the generating extension.
"""

_DEFS = """\
_STDLIB_TARGET_TRIPLES = {stdlib_target_triples}

def rust_toolchain_component_label(label):
    return Label(label)

def rust_stdlib_target_triples(version):
    \"\"\"Returns the tier 1 and 2 triples whose standard library the extension declared for a version, or None.\"\"\"
    return _STDLIB_TARGET_TRIPLES.get(version)
"""

def _toolchain_labels_repository_impl(rctx):
    rctx.file(
        "defs.bzl",
        _DEFS.format(stdlib_target_triples = repr(rctx.attr.stdlib_target_triples)),
    )
    rctx.file("BUILD.bazel", 'exports_files(["defs.bzl"])')
    return rctx.repo_metadata(reproducible = True)

toolchain_labels_repository = repository_rule(
    implementation = _toolchain_labels_repository_impl,
    attrs = {
        "stdlib_target_triples": attr.string_list_dict(
            doc = "Tier 1 and 2 target triples with a declared standard library, keyed by Rust version.",
        ),
    },
)

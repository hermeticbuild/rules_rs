"""Renders labels of rules_rs's dependencies canonically in generated files."""

# A generated repository resolves apparent names through the mapping of the
# module hosting the extension that generated it. When another module
# re-exports the extension, that mapping need not hold these names.
_REPOSITORIES = {
    "bazel_skylib": Label("@bazel_skylib//:BUILD"),
    "rules_cc": Label("@rules_cc//cc:BUILD"),
    "rules_rs": Label("//:BUILD"),
    "rules_shell": Label("@rules_shell//shell:BUILD"),
}

def canonicalize_labels(content):
    """Rewrites labels in rules_rs's own dependencies to canonical labels.

    Labels in rules_rust stay apparent: the toolchains and rules they
    declare must match the caller's rules_rust.

    Args:
        content: The content of a generated file.

    Returns:
        The content, with `"@<name>//` rewritten for each dependency.
    """
    for name, label in _REPOSITORIES.items():
        content = content.replace('"@%s//' % name, '"@@%s//' % label.repo_name)
    return content

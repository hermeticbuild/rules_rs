"""Shared helpers for toolchain generation."""

def sanitize_triple(triple_str):
    return triple_str.replace("-", "_").replace(".", "_")

def sanitize_version(version):
    return version.replace("/", "_").replace(".", "_").replace("-", "_")

def os_constraint(system):
    """Returns the `@platforms//os` constraint_value label for a triple's system.

    rules_rust parses `darwin` as `macos`, which is an alias of `osx`. A toolchain()
    whose constraints are all constraint_value targets is analyzed once, not once
    per configuration.

    Args:
        system: The system of a parsed triple, such as `linux` or `macos`.

    Returns:
        The label string of the constraint_value target.
    """
    return "@platforms//os:" + ("osx" if system == "macos" else system)

def rust_channel(version):
    for channel in ("nightly", "beta"):
        if version.startswith(channel):
            return channel
    return "stable"

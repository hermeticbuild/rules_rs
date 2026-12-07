"""Finds the Cargo examples of the package whose BUILD file is being loaded."""

def resolve_cargo_examples(srcs, *, autodiscover, declared, edition):
    """Combines declared examples with source files, by the rules of Cargo.

    Args:
      srcs: The files in the package that match `examples/*.rs` and `examples/*/main.rs`.
      autodiscover: Whether files that Cargo.toml does not mention are examples.
      declared: The examples in Cargo.toml by name. `src` is None if it has no path.
      edition: The edition of the package.

    Returns:
      A dictionary from example names to their src, edition, crate_types and required_features.
    """
    srcs_by_name = {}
    for src in srcs:
        name = src.removeprefix("examples/")
        name = name.removesuffix("/main.rs") if "/" in name else name.removesuffix(".rs")
        if not name.startswith("."):
            srcs_by_name.setdefault(name, []).append(src)

    examples = {
        name: example | {"src": example["src"] or _only_src(name, srcs_by_name.get(name, []))}
        for name, example in declared.items()
    }
    if autodiscover:
        declared_srcs = [example["src"] for example in examples.values()]
        for name, candidates in srcs_by_name.items():
            candidates = [src for src in candidates if src not in declared_srcs]
            if name in declared or not candidates:
                continue
            examples[name] = {
                "crate_types": ["bin"],
                "edition": edition,
                "required_features": [],
                "src": _only_src(name, candidates),
            }

    return {name: examples[name] for name in sorted(examples)}

def _only_src(name, candidates):
    if len(candidates) != 1:
        fail("Cargo example %r needs exactly one of examples/%s.rs and examples/%s/main.rs in this Bazel package, found %s" % (name, name, name, candidates))
    return candidates[0]

def example_patterns(*, autodiscover, declared):
    """Returns the glob patterns for the source files that Cargo.toml gives no path for."""
    names = ["*"] if autodiscover else [name for name, example in declared.items() if not example["src"]]
    return [pattern % name for name in names for pattern in ("examples/%s.rs", "examples/%s/main.rs")]

def cargo_examples(bazel_package, *, autodiscover, declared, edition):
    """Returns the examples of a Cargo package. Its BUILD file must be the caller.

    The crate extension only records what Cargo.toml declares. Using a glob for
    the source files means that Bazel notices when an example is added, moved or
    removed, without the extension watching any directory.

    Args:
      bazel_package: The canonical label of the Bazel package that contains Cargo.toml.
      autodiscover: Whether files that Cargo.toml does not mention are examples.
      declared: The examples in Cargo.toml by name.
      edition: The edition of the package.
    """
    caller = "@@%s//%s" % (native.repo_name(), native.package_name())
    if caller != bazel_package:
        fail("Call examples() from the BUILD file of %s, which contains the Cargo package. It cannot find files from %s." % (bazel_package, caller))

    return resolve_cargo_examples(
        native.glob(
            example_patterns(autodiscover = autodiscover, declared = declared),
            allow_empty = True,
        ),
        autodiscover = autodiscover,
        declared = declared,
        edition = edition,
    )

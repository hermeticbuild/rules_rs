# rules_rust defines wasm32-wasi as an alias of wasm32-wasip1.
_PLAIN_WASIP1_TRIPLES = ["wasm32-wasi", "wasm32-wasip1"]
_THREADED_WASIP1_TRIPLE = "wasm32-wasip1-threads"

def _config_label(name):
    # A canonical label resolves in every repository, whatever name the caller gave rules_rs.
    return str(Label("//rs/platforms/config:" + name))

def _legacy_config_label(triple):
    # An apparent label resolves to the rules_rust of the repository that uses it.
    return "@rules_rust//rust/platform:" + triple.replace("-musl", "-gnu").replace("-gnullvm", "-msvc")

_PLAIN_WASIP1_LABEL = _config_label("wasm32-wasip1")
_THREADED_WASIP1_LABEL = _config_label(_THREADED_WASIP1_TRIPLE)
_WASI_FALLBACK_LABEL = _config_label("wasm32-wasi-fallback")
_LEGACY_WASIP2_LABEL = _legacy_config_label("wasm32-wasip2")

def canonical_triple(triple, use_legacy_rules_rust_platforms, platform_triples):
    """Returns wasm32-wasip1 for wasm32-wasi if a legacy hub or select has both, as they match the same targets."""
    if use_legacy_rules_rust_platforms and triple == "wasm32-wasi" and "wasm32-wasip1" in platform_triples:
        return "wasm32-wasip1"
    return triple

def merge_plain_wasip1(platform_values, use_legacy_rules_rust_platforms, merge):
    """Merges the values of wasm32-wasi into wasm32-wasip1 when a legacy select has both.

    An annotation can name triples that the closure does not resolve for, so this
    tests the keys of `platform_values` instead of the triples of the closure.
    Other triples can share a legacy label too, such as GNU and musl. They stay separate.

    Args:
        platform_values: Dictionary of target triples to values.
        use_legacy_rules_rust_platforms: Whether to prefer the rules_rust settings.
        merge: Function that combines two values.

    Returns:
        A dictionary like `platform_values`, with at most one plain Preview 1 triple
        if `use_legacy_rules_rust_platforms` is set.
    """
    merged = {}
    for triple, value in platform_values.items():
        triple = canonical_triple(triple, use_legacy_rules_rust_platforms, platform_values)
        merged[triple] = merge(merged[triple], value) if triple in merged else value
    return merged

def merge_items(a, b):
    return sorted(set(a) | set(b))

def platform_label(triple, use_legacy_rules_rust_platforms, platform_triples):
    """Returns the label of the `config_setting` that matches a target triple.

    Args:
        triple: The target triple.
        use_legacy_rules_rust_platforms: Whether to prefer the rules_rust settings.
        platform_triples: Every triple that the closure resolves for.

    Returns:
        The label of a `config_setting`, for use as a `select()` key in a generated repository.
    """
    if not use_legacy_rules_rust_platforms:
        return _config_label(triple)

    triple = canonical_triple(triple, use_legacy_rules_rust_platforms, platform_triples)

    # The rules_rust settings for plain and threaded Preview 1 have identical constraints,
    # so a select() on both is ambiguous. Only the rules_rs settings test for threads.
    if _THREADED_WASIP1_TRIPLE in platform_triples and any([t in platform_triples for t in _PLAIN_WASIP1_TRIPLES]):
        if triple in _PLAIN_WASIP1_TRIPLES:
            return _PLAIN_WASIP1_LABEL
        if triple == _THREADED_WASIP1_TRIPLE:
            return _config_label(triple)
    return _legacy_config_label(triple)

def consumer_platform_label(triple, use_legacy_rules_rust_platforms, platform_triples):
    """Like `platform_label`, but for `select()` keys that a consumer's package uses.

    The consumer can have a different copy of rules_rust, with its own WASI version
    constraint. The rules_rs setting for plain Preview 1 tests the copy that rules_rs
    uses, so it also matches the consumer's Preview 2 platforms. The fallback setting
    tests neither copy, nor threads. `compute_select` pairs it with the consumer's Preview 2
    setting and the threaded setting, which are more specific and therefore win.

    Args:
        triple: The target triple.
        use_legacy_rules_rust_platforms: Whether to prefer the rules_rust settings.
        platform_triples: Every triple that the closure resolves for.

    Returns:
        The label of a `config_setting`.
    """
    label = platform_label(triple, use_legacy_rules_rust_platforms, platform_triples)
    if use_legacy_rules_rust_platforms and label == _PLAIN_WASIP1_LABEL:
        return _WASI_FALLBACK_LABEL
    return label

def compute_select(non_platform_items, platform_items):
    if not platform_items:
        return non_platform_items, {}

    item_values = platform_items.values()
    common_items = set(item_values[0])
    for values in item_values[1:]:
        common_items.intersection_update(values)
        if not common_items:
            break

    common_items.update(non_platform_items)

    branches = {}
    for platform, items in platform_items.items():
        items = set(items)
        items.difference_update(non_platform_items)
        items.difference_update(common_items)
        if items:
            branches[platform] = sorted(items)

    # Without their own branches, these targets would use the plain Preview 1 items.
    if _WASI_FALLBACK_LABEL in branches:
        branches.setdefault(_THREADED_WASIP1_LABEL, [])
        branches.setdefault(_LEGACY_WASIP2_LABEL, [])

    return common_items, branches

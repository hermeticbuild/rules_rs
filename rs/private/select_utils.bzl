_WASIP1_TRIPLES = ["wasm32-wasip1", "wasm32-wasip1-threads"]

def platform_label(triple, use_legacy_rules_rust_platforms, platform_triples):
    """Returns the label of the `config_setting` that matches a target triple.

    Args:
        triple: The target triple.
        use_legacy_rules_rust_platforms: Whether to prefer the rules_rust settings.
        platform_triples: Every triple that the closure resolves for.

    Returns:
        The label of a `config_setting`, for use as a `select()` key.
    """

    # The rules_rust settings for these triples have identical constraints, so a
    # select() on both is ambiguous. Only the rules_rs settings test for threads.
    is_ambiguous = triple in _WASIP1_TRIPLES and all([t in platform_triples for t in _WASIP1_TRIPLES])
    if use_legacy_rules_rust_platforms and not is_ambiguous:
        return "@rules_rust//rust/platform:" + triple.replace("-musl", "-gnu").replace("-gnullvm", "-msvc")
    return "@rules_rs//rs/platforms/config:" + triple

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

    return common_items, branches

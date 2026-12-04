def is_config_setting_label(key):
    """Whether a select key is a config_setting label rather than a platform triple."""
    return key.startswith("@") or key.startswith("//")

def platform_label(triple, use_legacy_rules_rust_platforms):
    if is_config_setting_label(triple):
        return triple
    if use_legacy_rules_rust_platforms:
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

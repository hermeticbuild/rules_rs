load("@rules_rust//rust/platform:triple_mappings.bzl", "ALL_PLATFORM_TRIPLES")
load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES")

# rules_rust declares these legacy config settings as aliases.
_LEGACY_PLATFORM_ALIASES = [
    "aarch64-fuchsia",
    "armv7-unknown-linux-gnueabihf",
    "wasm32-wasi",
    "x86_64-fuchsia",
]

# Generated repositories, and macros they call, resolve string labels in their
# own repository mapping, which is that of the module hosting the extension,
# and generated selects also reach the consumer's packages. Labels of rules_rs's
# own config settings are canonical, since those mappings need not see rules_rs
# under this name. The legacy rules_rust config settings stay apparent: they
# check constraints, such as the WASI version, that each rules_rust copy owns,
# so they must be the copy that the consumer's platforms use.
def platform_label(triple, use_legacy_rules_rust_platforms):
    if use_legacy_rules_rust_platforms:
        legacy_triple = triple.replace("-musl", "-gnu").replace("-gnullvm", "-msvc")

        # rules_rust declares config settings for only some triples. Fall back
        # only where rules_rs declares one.
        if (legacy_triple in ALL_PLATFORM_TRIPLES or
            legacy_triple in _LEGACY_PLATFORM_ALIASES or
            triple not in ALL_TARGET_TRIPLES):
            return "@rules_rust//rust/platform:" + legacy_triple
    return str(Label("//rs/platforms/config:" + triple))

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

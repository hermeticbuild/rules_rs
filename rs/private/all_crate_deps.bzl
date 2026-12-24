load(":select_utils.bzl", "compute_select")

def _filter_by_prefix(deps, prefix):
    return [dep for dep in deps if dep.startswith(prefix)]

def _kind_dep_spec(dep_data, kind):
    return (
        dep_data.get(kind, []),
        dep_data.get(kind + "_by_platform", {}),
    )

def merge_structured_dep_specs(specs, platforms, filter_prefix):
    merged_by_platform = {}
    merged_deps = set()

    for platform in platforms:
        merged_by_platform[platform] = set()

    for shared_items, per_platform_items in specs:
        for dep in shared_items:
            if not filter_prefix or dep.startswith(filter_prefix):
                merged_deps.add(dep)

        for platform, deps in per_platform_items.items():
            filtered = _filter_by_prefix(deps, filter_prefix) if filter_prefix else deps
            if not filtered:
                continue

            existing = merged_by_platform.get(platform)
            if existing == None:
                merged_by_platform[platform] = set(filtered)
                continue

            existing.update(filtered)

    deps, per_platform = compute_select(merged_deps, merged_by_platform)
    return sorted(deps), per_platform

def _select(branches, default):
    # A string would be resolved in the calling package, where rules_rs can have another name. The
    # legacy rules_rust platforms stay strings, since the caller can use another copy of rules_rust.
    return select({
        Label(platform) if platform.startswith("@rules_rs//") else platform: branches[platform]
        for platform in sorted(branches)
    } | {"//conditions:default": default})

def _check_names(names, deps):
    crates = {}
    for dep in deps:
        if dep in names:
            continue

        # Only crates of a hub have no alias. Their label ends with <name>-<version>, and a name has no dots.
        crate = dep.rpartition("/")[2]
        name = crate.partition(".")[0].rpartition("-")[0]
        if crates.setdefault(name, crate) != crate:
            fail("aliases(): the dependencies %s and %s would both be named %s. Rename one of them in Cargo.toml" % (crates[name], crate, name.replace("-", "_")))

def crate_aliases(dep_data, platforms, normal = False, normal_dev = False, build = False):
    """Returns the aliases of the dependencies of the given kinds, or of every kind by default.

    With kinds, the result contains a select() if the aliases depend on the platform.
    """
    if not (normal or normal_dev or build):
        return dep_data["aliases"]
    if "aliases_by_kind" not in dep_data:
        fail("aliases() does not support `normal`, `normal_dev` and `build` with `use_legacy_rules_rust_platforms`")

    kinds = [kind for kind, selected in [("deps", normal), ("dev_deps", normal_dev), ("build_deps", build)] if selected]
    names, per_platform = merge_structured_dep_specs([dep_data["aliases_by_kind"][kind] for kind in kinds], platforms, None)
    deps, deps_per_platform = merge_structured_dep_specs([_kind_dep_spec(dep_data, kind) for kind in kinds], platforms, None)
    for platform in platforms:
        _check_names(dict(names + per_platform.get(platform, [])), deps + deps_per_platform.get(platform, []))
    if not per_platform:
        return dict(names)
    return dict(names) | _select({platform: dict(names) for platform, names in per_platform.items()}, {})

def all_crate_deps(
        dep_data,
        platforms,
        normal = False,
        normal_dev = False,
        build = False,
        filter_prefix = None):
    specs = []

    if normal_dev:
        specs.append(_kind_dep_spec(dep_data, "dev_deps"))

    if build:
        specs.append(_kind_dep_spec(dep_data, "build_deps"))

    if normal or not specs:
        specs.append(_kind_dep_spec(dep_data, "deps"))

    deps, per_platform = merge_structured_dep_specs(
        specs,
        platforms,
        filter_prefix,
    )
    if not per_platform:
        return deps

    return deps + _select(per_platform, [])

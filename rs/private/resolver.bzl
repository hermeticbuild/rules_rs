load("//rs/private:cfg_parser.bzl", "cfg_matches_ast")

def _count(states):
    count = 0
    for state in states:
        resolution = state.resolution
        for by_triple in [resolution.features_enabled, resolution.deps, resolution.build_deps]:
            for items in by_triple.values():
                count += len(items)
    return count

def _cfg_platforms(ast, mask, features, platforms):
    for triple, bit in platforms.bits.items():
        if mask & bit:
            if not cfg_matches_ast(ast, platforms.attrs[triple], lambda name: bool(features.get(name, 0) & bit)):
                mask ^= bit
    return mask

def _enable(state, name, mask, dirty):
    previous = state.features.get(name, 0)
    added = mask & ~previous
    if not added:
        return
    dirty.add(state.resolution.package_index)
    state.features[name] = previous | added
    implications = state.resolution.possible_features.get(name)
    if implications:
        # Preserve each platform's feature order for cfg(not(feature = "...")).
        state.implications.append((implications, added))

def _activate(state, mask, dirty):
    """Adds a crate to the graph on the platforms in mask."""
    added = mask & ~state.active[0]
    if not added:
        return
    state.active[0] |= added
    dirty.add(state.resolution.package_index)
    for names, seed_mask in state.resolution.feature_seeds:
        for name in names:
            _enable(state, name, seed_mask & added, dirty)

def _request(state, dep, dependency, features, mask, dirty):
    """Requests a dependency and its features on the platforms in mask, for the crate in state."""

    # A crate that a native build does not use must not change one that it uses.
    mask &= ~state.foreign | dependency.foreign
    if mask and dep.get("kind") != "build":
        # Only other platforms use this crate here, as a build tool or for its build script.
        mask |= dependency.foreign
    _activate(dependency, mask, dirty)
    for feature in features:
        _enable(dependency, feature, mask, dirty)

def _resolve_features(state, states, dirty, platforms, debug):
    features = state.features
    for implications, mask in state.implications[:]:
        for implication in implications:
            dep_name, slash, feature = implication.partition("/")
            if not slash:
                _enable(state, implication, mask, dirty)
                continue

            weak = dep_name.endswith("?")
            if weak:
                dep_name = dep_name[:-1]
            unmatched = mask
            for dep in state.deps_by_name.get(dep_name, []):
                matches = unmatched & dep["platforms"]
                feature_cfg = matches and dep.get("feature_cfg")
                if feature_cfg:
                    matches = _cfg_platforms(feature_cfg, matches, features, platforms)
                if not matches:
                    continue
                if dep.get("kind") != "dev":
                    unmatched ^= matches
                optional = dep.get("optional")
                if optional and weak:
                    matches &= features.get(dep_name, 0) | features.get("dep:" + dep_name, 0)
                    if not matches:
                        continue
                _request(state, dep, states[dep["package_index"]], [feature], matches, dirty)
                if optional and not weak:
                    _enable(state, dep_name, matches, dirty)
                if not unmatched:
                    break
            if debug and unmatched:
                print("Skipping enabling subfeature", implication, "for", state.package["name"], "@", state.package["version"], "on", [t for t, bit in platforms.bits.items() if unmatched & bit])

def _resolve_dependencies(state, pending, states, dirty, platforms):
    remaining = []
    for dep, mask in pending:
        active = mask & state.active[0]
        name = dep["name"]
        if dep.get("optional"):
            active &= state.features.get(name, 0) | state.features.get("dep:" + name, 0)
        feature_cfg = active and dep.get("feature_cfg")
        if feature_cfg:
            active = _cfg_platforms(feature_cfg, active, state.features, platforms)
        if active != mask:
            remaining.append((dep, mask ^ active))
        if not active:
            continue

        target = dep["bazel_target"]
        output = state.deps if dep.get("kind", "normal") == "normal" else state.build_deps
        output[target] = output.get(target, 0) | active
        if "package" in dep:
            state.resolution.aliases[target] = name.replace("-", "_")
        _request(state, dep, states[dep["package_index"]], dep.get("features", []), active, dirty)
    return remaining

def _sorted_by_triple(masks, bits):
    items = sorted(masks)
    if len(set(masks.values())) == 1:
        mask = masks[items[0]]
        return {triple: items if mask & bit else [] for triple, bit in bits.items()}

    return {
        triple: [item for item in items if masks[item] & bit]
        for triple, bit in bits.items()
    }

# Starlark has no unbounded loops. Each round but the last enables something, so resolution ends.
_MAX_ROUNDS = 1 << 30

def _resolve(mctx, packages, platforms, debug, roots, native):
    # Each feature maps to the platforms that enable it. Propagate those
    # platforms together, then expand them into the per-triple repository attributes.
    states = []
    pending = []
    dirty = set()
    for package in packages:
        resolution = package["feature_resolutions"]

        deps_by_name = {}
        dependencies = []
        for dep in resolution.possible_deps:
            if "package_index" not in dep:
                continue
            dependencies.append((dep, dep["platforms"]))
            deps_by_name.setdefault(dep["name"], []).append(dep)
        pending.append(dependencies)
        state = struct(
            package = package,
            resolution = resolution,
            # The platforms where the crate is in the graph.
            active = [0],
            # The platforms where a native build does not use the crate.
            foreign = platforms.all_mask & ~native[len(states)],
            features = {},
            implications = [],
            deps = {},
            build_deps = {},
            deps_by_name = deps_by_name,
        )
        states.append(state)

    for index in range(len(states)) if roots == None else roots:
        _activate(states[index], platforms.all_mask, dirty)

    for i in range(_MAX_ROUNDS):
        if mctx:
            mctx.report_progress("Running round %s of dependency/feature resolution" % i)
        changed = set()
        for index in dirty:
            state = states[index]
            _resolve_features(state, states, changed, platforms, debug)
            if pending[index]:
                pending[index] = _resolve_dependencies(state, pending[index], states, changed, platforms)
        if not changed:
            break
        dirty = sorted(changed)

    if debug:
        print("Got count", _count(states), "in", i + 1, "rounds")
    return states

def resolve(mctx, packages, platforms, debug, roots = None):
    """Resolves the dependencies and features of each package in place.

    Each platform is resolved like a native Cargo build on it, whatever the other platforms are.

    Args:
      mctx: The module or repository context for progress reports, or None.
      packages: The packages, each with its `feature_resolutions`.
      platforms: The result of cargo_platforms().
      debug: Whether to print details.
      roots: The indexes of the packages to start from. By default every package is in the graph.
    """
    states = _resolve(mctx, packages, platforms, debug, roots, [platforms.all_mask] * len(packages))
    if roots != None:
        # A cross build also needs build tools for crates that only the target uses. Add them where
        # a native build does not use them, with the features that the target requests.
        states = _resolve(mctx, packages, platforms, debug, roots, [state.active[0] for state in states])

    for state in states:
        resolution = state.resolution
        resolution.features_enabled.update(_sorted_by_triple(state.features, platforms.bits))
        resolution.deps.update(_sorted_by_triple(state.deps, platforms.bits))
        resolution.build_deps.update(_sorted_by_triple(state.build_deps, platforms.bits))

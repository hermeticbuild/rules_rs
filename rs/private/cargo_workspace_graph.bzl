load("@bazel_skylib//lib:paths.bzl", "paths")
load("//rs/private:cfg_parser.bzl", "cfg_matches_expr_for_cfg_attrs", "triple_to_cfg_attrs")
load("//rs/private:resolver.bzl", "resolve")
load("//rs/private:select_utils.bzl", "compute_select", "items_by_platform_label", _platform_label = "platform_label")
load("//rs/private:semver.bzl", "select_matching_version")

platform_label = _platform_label

def fq_crate(name, version):
    return name + "-" + version

def normalize_path(path):
    return str(path).replace("\\", "/")

def manifest_package_dir(manifest_path, repo_root):
    package_dir = normalize_path(manifest_path).removeprefix(repo_root + "/")
    if package_dir == "Cargo.toml":
        return ""

    return package_dir.removesuffix("/Cargo.toml")

def exclude_deps_from_features(features):
    return [f for f in features if not f.startswith("dep:")]

def shared_and_per_platform(platform_items, use_legacy_rules_rust_platforms):
    items, per_platform = compute_select([], items_by_platform_label(platform_items, use_legacy_rules_rust_platforms))
    return sorted(items), per_platform

def render_string_list(items):
    return ",\n            ".join(['"%s"' % item for item in sorted(items)])

def cargo_platforms(triples):
    attrs = {triple: triple_to_cfg_attrs(triple) for triple in triples}
    bits = {}
    bit = 1
    for triple in attrs:
        bits[triple] = bit
        bit <<= 1
    all_platforms = bit - 1
    return struct(
        attrs = attrs,
        all_mask = all_platforms,
        bits = bits,
        targets = {None: struct(matches = attrs.keys(), mask = all_platforms, feature_cfg = None)},
    )

def _match_target(target, platforms):
    info = platforms.targets.get(target)
    if info == None:
        match = cfg_matches_expr_for_cfg_attrs(target, platforms.attrs.values())
        mask = 0
        for triple in match.matches:
            mask |= platforms.bits[triple]
        info = struct(matches = match.matches, mask = mask, feature_cfg = match.feature_cfg)
        platforms.targets[target] = info
    return info

def new_feature_resolutions(package_index, possible_deps, possible_features):
    return struct(
        feature_seeds = [],
        features_enabled = {},
        build_deps = {},
        deps = {},
        aliases = {},
        package_index = package_index,
        possible_deps = possible_deps,
        possible_features = possible_features,
    )

_INTERNAL_RUSTC_PLACEHOLDER_CRATES = [
    "rustc-std-workspace-alloc",
    "rustc-std-workspace-core",
    "rustc-std-workspace-std",
]

def cargo_metadata_dep_to_dep_dict(dep):
    rename = dep.get("rename")
    converted = {
        "name": rename or dep["name"],
        "optional": dep.get("optional", False),
        "default_features": dep.get("uses_default_features", True),
        "features": dep.get("features", []),
    }

    req = dep.get("req")
    if req:
        converted["req"] = req

    if "locked_versions" in dep:
        converted["locked_versions"] = dep["locked_versions"]

    kind = dep.get("kind")
    if kind and kind != "normal":
        converted["kind"] = kind

    target = dep.get("target")
    if target:
        converted["target"] = target

    if rename:
        converted["package"] = dep["name"]

    return converted

def _cargo_toml_dep_to_dep_dict_inner(dep, spec, is_build = False, target = None):
    if type(spec) == "string":
        converted = {
            "name": dep,
            "req": spec,
        }
    else:
        converted = {
            "name": dep,
            "optional": spec.get("optional", False),
            "default_features": spec.get("default_features", spec.get("default-features", True)),
            "features": spec.get("features", []),
        }
        if "package" in spec:
            converted["package"] = spec["package"]
        if spec.get("version"):
            converted["req"] = spec["version"]

    if is_build:
        converted["kind"] = "build"

    if target:
        converted["target"] = target

    return converted

def cargo_toml_dep_to_dep_dict(dep, spec, package_name, workspace_cargo_toml_json = None, is_build = False, target = None):
    if type(spec) == "dict" and spec.get("workspace") == True:
        workspace = (workspace_cargo_toml_json or {}).get("workspace")
        if not workspace:
            fail("Package %s depends on %s with workspace inheritance, but no workspace section was found" % (package_name, dep))
        if dep not in workspace.get("dependencies", {}):
            fail("Package %s depends on %s with workspace inheritance, but it was not found in workspace.dependencies" % (package_name, dep))

        inherited = _cargo_toml_dep_to_dep_dict_inner(dep, workspace["dependencies"][dep], is_build = is_build, target = target)

        extra_features = spec.get("features")
        if extra_features:
            inherited["features"] = sorted(set(extra_features + inherited.get("features", [])))

        if spec.get("optional"):
            inherited["optional"] = True

        if spec.get("package"):
            inherited["package"] = spec["package"]

        return inherited

    return _cargo_toml_dep_to_dep_dict_inner(dep, spec, is_build = is_build, target = target)

def cargo_toml_dependencies(cargo_toml_json, workspace_cargo_toml_json = None):
    package_name = cargo_toml_json["package"]["name"]
    dependencies = [
        cargo_toml_dep_to_dep_dict(dep, spec, package_name, workspace_cargo_toml_json)
        for dep, spec in cargo_toml_json.get("dependencies", {}).items()
    ] + [
        cargo_toml_dep_to_dep_dict(dep, spec, package_name, workspace_cargo_toml_json, is_build = True)
        for dep, spec in cargo_toml_json.get("build-dependencies", {}).items()
    ]

    for target, value in cargo_toml_json.get("target", {}).items():
        for dep, spec in value.get("dependencies", {}).items():
            dependencies.append(cargo_toml_dep_to_dep_dict(
                dep,
                spec,
                package_name,
                workspace_cargo_toml_json,
                target = target,
            ))

        for dep, spec in value.get("build-dependencies", {}).items():
            dependencies.append(cargo_toml_dep_to_dep_dict(
                dep,
                spec,
                package_name,
                workspace_cargo_toml_json,
                is_build = True,
                target = target,
            ))

    return dependencies

def cargo_toml_fact(cargo_toml_json, workspace_cargo_toml_json = None, strip_prefix = ""):
    dependencies = cargo_toml_dependencies(cargo_toml_json, workspace_cargo_toml_json)
    features = dict(cargo_toml_json.get("features", {}))
    explicit = set([value for values in features.values() for value in values if value.startswith("dep:")])
    for dependency in dependencies:
        name = dependency["name"]
        if dependency.get("optional") and "dep:" + name not in explicit:
            features.setdefault(name, ["dep:" + name])
    return dict(
        features = features,
        dependencies = dependencies,
        strip_prefix = strip_prefix,
    )

def prepare_possible_deps(dependencies, converter = None, skip_internal_rustc_placeholder_crates = True, include_dev = False):
    possible_deps = []

    for dep in dependencies:
        dep = converter(dep) if converter else dict(dep)

        if dep.get("kind") == "dev" and not include_dev:
            continue

        if skip_internal_rustc_placeholder_crates and _dep_package_name(dep) in _INTERNAL_RUSTC_PLACEHOLDER_CRATES:
            continue

        if dep.get("default_features", True):
            dep["features"] = dep.get("features", []) + ["default"]

        possible_deps.append(dep)

    return possible_deps

def _dep_package_name(dep):
    return dep.get("package") or dep["name"]

def locked_dependency_versions(package, versions_by_name = {}):
    locked = {}
    for entry in package.get("dependencies", []):
        name, separator, version = entry.partition(" ")
        if not separator:
            versions = versions_by_name.get(name)
            if not versions:
                continue
            version = versions[0]
        locked.setdefault(name, []).append(version)
    return locked

def select_dependency_version(dep, versions_by_name):
    versions = dep["locked_versions"] if "locked_versions" in dep else versions_by_name.get(_dep_package_name(dep), [])
    if len(versions) == 1:
        return versions[0]
    req = dep.get("req")
    return select_matching_version(req, versions) if versions and req else None

def relative_to_workspace(path, workspace_root):
    """Return path relative to workspace_root, using "." for the root itself.

    For example, relative_to_workspace("/repo/docs/README.md", "/repo/crates/foo")
    returns "../../docs/README.md". A relative input is resolved from workspace_root.
    """
    normalized_root = normalize_path(workspace_root)
    normalized_path = normalize_path(path)

    if not paths.is_absolute(normalized_path):
        normalized_path = normalize_path(paths.normalize(paths.join(normalized_root, normalized_path)))

    root_parts = [p for p in normalized_root.split("/") if p]
    path_parts = [p for p in normalized_path.split("/") if p]

    common = 0
    max_common = min(len(root_parts), len(path_parts))
    for idx in range(max_common):
        if root_parts[idx] != path_parts[idx]:
            break
        common = idx + 1

    rel_parts = [".."] * (len(root_parts) - common) + path_parts[common:]
    return "/".join(rel_parts) if rel_parts else "."

def _cargo_metadata_dep_paths_by_name(packages, workspace_root):
    package_dirs = {}

    for package in packages:
        for dep in package.get("dependencies", []):
            dep_path = dep.get("path")
            if not dep_path:
                continue

            package_dirs[dep["name"]] = relative_to_workspace(dep_path, workspace_root)

    return package_dirs

def _cargo_toml_patch_paths_by_name(workspace_cargo_toml, workspace_root, workspace_package_dir = ""):
    workspace_root = normalize_path(workspace_root)
    workspace_root_prefix = workspace_root + "/"
    package_dirs = {}

    for patches in workspace_cargo_toml.get("patch", {}).values():
        for name, spec in patches.items():
            if type(spec) != "dict":
                continue

            patch_path = spec.get("path")
            if not patch_path:
                continue

            package = spec.get("package") or name
            if paths.is_absolute(patch_path):
                normalized = normalize_path(patch_path)
                if not normalized.startswith(workspace_root_prefix):
                    fail("Patch path for %s points outside the workspace: %s" % (name, patch_path))
                package_dirs[package] = normalized.removeprefix(workspace_root_prefix)
            else:
                package_dirs[package] = normalize_path(paths.normalize(paths.join(workspace_package_dir, patch_path)))

    return package_dirs

def _workspace_member_keys(cargo_metadata):
    return set([(package["name"], package["version"]) for package in cargo_metadata["packages"]])

def split_lockfile_packages(hub_name, cargo_metadata, workspace_cargo_toml, all_packages, repo_root = None, workspace_package_dir = ""):
    if repo_root == None:
        repo_root = cargo_metadata["workspace_root"]
    repo_root = normalize_path(repo_root)

    workspace_member_keys = _workspace_member_keys(cargo_metadata)
    dep_paths_by_name = _cargo_metadata_dep_paths_by_name(cargo_metadata["packages"], repo_root)
    patch_paths_by_name = _cargo_toml_patch_paths_by_name(workspace_cargo_toml, repo_root, workspace_package_dir)
    manifest_paths = [member["manifest_path"] for member in cargo_metadata["packages"]]
    workspace_members = []
    packages = []

    for package in all_packages:
        pkg = dict(package)

        if pkg.get("source"):
            packages.append(pkg)
            continue

        key = (pkg["name"], pkg["version"])
        if key in workspace_member_keys:
            workspace_members.append(pkg)
            continue

        rel_path = patch_paths_by_name.get(pkg["name"]) or dep_paths_by_name.get(pkg["name"])
        local_path = rel_path
        if rel_path and not rel_path.startswith("/"):
            local_path = paths.join(repo_root, rel_path)

        if not local_path:
            fail("Found a path dependency on %s %s but could not determine its path from Cargo.toml. Please declare it in [patch] or as a path dependency." % (pkg["name"], pkg["version"]))

        pkg["source"] = "path+" + hub_name + "/" + rel_path
        pkg["local_path"] = local_path
        pkg["manifest_path"] = paths.join(local_path, "Cargo.toml")
        manifest_paths.append(pkg["manifest_path"])
        packages.append(pkg)

    return struct(
        manifest_paths = manifest_paths,
        packages = packages,
        workspace_members = workspace_members,
    )

def resolve_package_facts(packages, facts_by_fq_crate, *, dep_converter = None, skip_internal_rustc_placeholder_crates = True):
    feature_resolutions_by_fq_crate = {}
    versions_by_name = {}

    for package_index, package in enumerate(packages):
        name = package["name"]
        version = package["version"]
        fq = fq_crate(name, version)

        versions_by_name.setdefault(name, []).append(version)

        package_info = facts_by_fq_crate[fq]
        possible_deps = prepare_possible_deps(
            package_info.get("dependencies", []),
            converter = dep_converter,
            skip_internal_rustc_placeholder_crates = skip_internal_rustc_placeholder_crates,
        )
        feature_resolutions = new_feature_resolutions(package_index, possible_deps, package_info.get("features", {}))
        package["feature_resolutions"] = feature_resolutions
        feature_resolutions_by_fq_crate[fq] = feature_resolutions

    return struct(
        feature_resolutions_by_fq_crate = feature_resolutions_by_fq_crate,
        versions_by_name = versions_by_name,
    )

def _resolve_possible_deps(
        packages,
        resolver_versions_by_name,
        feature_resolutions_by_fq_crate,
        platforms,
        dep_label_prefix):
    for package in packages:
        name = package["name"]
        locked = locked_dependency_versions(package)
        for dep in package["feature_resolutions"].possible_deps:
            dep_package = _dep_package_name(dep)
            if dep_package not in resolver_versions_by_name:
                continue
            versions = locked if dep_package in locked else resolver_versions_by_name
            resolved_version = select_dependency_version(dep, versions)
            if not resolved_version:
                if dep.get("req") and not dep.get("optional"):
                    print("WARNING: %s: could not resolve %s %s among %s" % (name, dep_package, dep["req"], versions[dep_package]))
                continue

            dep_fq = fq_crate(dep_package, resolved_version)
            resolution = feature_resolutions_by_fq_crate.get(dep_fq)
            if resolution == None:
                fail("Resolved %s dependency %s but no crate metadata was available" % (name, dep_fq))
            dep["bazel_target"] = "%s%s" % (dep_label_prefix, dep_fq)
            dep["package_index"] = resolution.package_index

            info = _match_target(dep.get("target"), platforms)

            # A feature predicate can become true after other features are enabled.
            dep["platforms"] = platforms.all_mask if info.feature_cfg else info.mask
            if info.feature_cfg:
                dep["feature_cfg"] = info.feature_cfg

def resolve_cargo_workspace_members(
        ctx,
        *,
        cargo_metadata,
        packages,
        workspace_members,
        package_resolution,
        annotations,
        platforms,
        materialize_workspace_members,
        validate_lockfile = True,
        debug = False,
        dep_label_prefix = "//",
        skip_internal_rustc_placeholder_crates = True,
        root_features = None,
        workspace_member_labels = {}):
    """Resolves the dependencies and features of a Cargo workspace in place.

    By default, every member is in the graph with its default features. Set
    root_features to start from some members with exactly the given features.

    Args:
      ctx: The module or repository context for progress reports, or None.
      cargo_metadata: The output of `cargo metadata` for the workspace.
      packages: The external packages in Cargo.lock.
      workspace_members: The workspace members in Cargo.lock.
      package_resolution: The result of resolve_package_facts().
      annotations: The crate annotations by crate name and version.
      platforms: The result of cargo_platforms().
      materialize_workspace_members: Whether the hub has targets for workspace members.
      validate_lockfile: Whether to fail if Cargo.lock does not satisfy Cargo.toml.
      debug: Whether to print details.
      dep_label_prefix: The prefix of the labels of crates.
      skip_internal_rustc_placeholder_crates: Whether to ignore rustc-std-workspace-* crates.
      root_features: The features to request, by workspace member, or None.
      workspace_member_labels: The labels of the targets for workspace members, with root_features.

    Returns:
      The names for which the hub can have an alias. There are none with root_features.
    """
    platform_triples = platforms.bits.keys()

    feature_resolutions_by_fq_crate = package_resolution.feature_resolutions_by_fq_crate
    resolver_versions_by_name = dict(package_resolution.versions_by_name)
    workspace_member_keys = _workspace_member_keys(cargo_metadata)
    workspace_members_by_key = {(package["name"], package["version"]): package for package in workspace_members}
    resolver_packages = packages[:]
    sources = {
        (package["name"], package["version"]): package["source"].partition("#")[0]
        for package in packages
        if not package.get("source", "path+").startswith("path+")
    }
    local_versions = {
        paths.normalize(paths.dirname(normalize_path(package["manifest_path"]))): package["version"]
        for package in packages + cargo_metadata["packages"]
        if package.get("manifest_path")
    }
    locked_by_name = {package["name"]: [package["version"]] for package in packages + workspace_members}
    roots = []
    for package in cargo_metadata["packages"]:
        name = package["name"]
        version = package["version"]

        versions = resolver_versions_by_name.get(name, [])
        if version not in versions:
            resolver_versions_by_name[name] = versions + [version]

        lockfile_pkg = workspace_members_by_key.get((name, version), {})
        locked = locked_dependency_versions(lockfile_pkg)
        dependencies = package.get("dependencies", [])
        for dep in dependencies:
            # The version requirement can also match a package that another dependency has from its own source.
            dep_name = dep["name"]
            other_sources = [d.get("source") for d in dependencies if d["name"] == dep_name and d.get("source") != dep.get("source")]
            versions = [v for v in locked.get(dep_name, []) if sources.get((dep_name, v)) not in other_sources]
            local_version = dep.get("path") and local_versions.get(normalize_path(dep["path"]))
            if local_version in versions:
                versions = [local_version]
            if versions:
                dep["locked_versions"] = versions
            if root_features != None and local_version:
                # A path names one package. Do not use another version if Cargo.lock is out of date.
                versions = locked_dependency_versions(lockfile_pkg, locked_by_name).get(dep_name, [])
                dep["locked_versions"] = [local_version] if local_version in versions else []

        is_root = root_features != None and name in root_features
        possible_features = package.get("features", {})
        possible_deps = prepare_possible_deps(
            dependencies,
            converter = cargo_metadata_dep_to_dep_dict,
            include_dev = is_root,
            skip_internal_rustc_placeholder_crates = skip_internal_rustc_placeholder_crates,
        )

        package_index = len(resolver_packages)
        resolver_package = {
            "name": name,
            "version": version,
            "dependencies": lockfile_pkg.get("dependencies", []),
        }

        feature_resolutions = new_feature_resolutions(package_index, possible_deps, possible_features)
        if is_root:
            for feature in root_features[name]:
                if feature not in possible_features:
                    fail("Cargo workspace member %r has no feature %r" % (name, feature))
            feature_resolutions.feature_seeds.append((root_features[name], platforms.all_mask))
            roots.append(package_index)

        resolver_package["feature_resolutions"] = feature_resolutions
        feature_resolutions_by_fq_crate[fq_crate(name, version)] = feature_resolutions

        resolver_packages.append(resolver_package)

    member_names = [package["name"] for package in cargo_metadata["packages"]]
    for name in list(root_features or {}) + list(workspace_member_labels):
        if name not in member_names:
            fail("%r is not a Cargo workspace member. The members are %s" % (name, sorted(member_names)))

    _resolve_possible_deps(
        resolver_packages,
        resolver_versions_by_name,
        feature_resolutions_by_fq_crate,
        platforms,
        dep_label_prefix,
    )

    workspace_versions = {p["name"]: locked_dependency_versions(p, resolver_versions_by_name) for p in workspace_members}
    default_workspace_dep_by_name = {}
    renamed_default_workspace_dep_by_name = {}
    workspace_dep_by_rename = {}
    workspace_dep_labels_by_triple = {triple: set() for triple in platform_triples}
    external_keys = set([(package["name"], package["version"]) for package in packages])
    member_dirs = {
        (package["name"], package["version"]): normalize_path(package["manifest_path"]).removesuffix("/Cargo.toml")
        for package in cargo_metadata["packages"]
    }

    for package in cargo_metadata["packages"]:
        package_feature_resolutions = feature_resolutions_by_fq_crate[fq_crate(package["name"], package["version"])]
        if root_features == None and "default" in package.get("features", {}):
            package_feature_resolutions.feature_seeds.append((["default"], platforms.all_mask))

        locked = workspace_versions.get(package["name"], {})

        for dep in package["dependencies"]:
            source = dep.get("source")
            dep_name = dep["name"]
            dep_package = _dep_package_name(dep)
            locked_version = select_dependency_version(dep, locked)
            if not locked_version:
                continue
            dep_fq = fq_crate(dep_package, locked_version)
            is_first_party_dep = not source and (dep_package, locked_version) in workspace_member_keys

            if validate_lockfile and source and source.startswith("registry+"):
                req = dep["req"]
                if req and not select_matching_version(req, [locked_version]):
                    fail(("ERROR: Cargo.lock out of sync: %s requires %s %s but Cargo.lock has %s.\n\n" +
                          "If this is incorrect, please set `validate_lockfile = False` in `crate.from_cargo`\n" +
                          "and file a bug at https://github.com/hermeticbuild/rules_rs/issues/new") % (
                        package["name"],
                        dep_package,
                        req,
                        locked_version,
                    ))

            if root_features != None:
                # The resolver requests the features, and only for members that the roots need.
                dep["bazel_target"] = dep_label_prefix + dep_fq
                if source and (dep_package, locked_version) in member_dirs and (dep_package, locked_version) not in external_keys:
                    # `[patch]` replaces the registry crate with this member.
                    dep["path"] = member_dirs[(dep_package, locked_version)]
                    is_first_party_dep = True
                if is_first_party_dep:
                    dep["bazel_target"] = workspace_member_labels.get(dep_package, dep["bazel_target"])
                continue

            features = dep.get("features", [])
            if dep.get("uses_default_features"):
                features = features + ["default"]

            resolution = feature_resolutions_by_fq_crate.get(dep_fq)
            if resolution == None:
                fail("Resolved %s dependency %s but no crate metadata was available" % (package["name"], dep_fq))

            match = _match_target(dep.get("target"), platforms)
            resolution.feature_seeds.append((features, match.mask))
            rename = dep.get("rename")
            if is_first_party_dep and not materialize_workspace_members:
                # This member binds the name to a target outside the hub.
                workspace_dep_by_rename[rename or dep_name] = None
                continue

            dep["bazel_target"] = dep_label_prefix + dep_fq
            for triple in match.matches:
                workspace_dep_labels_by_triple[triple].add(dep["bazel_target"])

            if rename and rename != dep_name:
                # Cargo names are local to a member. Publish a shortcut only if all uses agree.
                if workspace_dep_by_rename.setdefault(rename, dep_fq) != dep_fq:
                    workspace_dep_by_rename[rename] = None
                renamed_default_workspace_dep_by_name[dep_name] = max(renamed_default_workspace_dep_by_name.get(dep_name, ""), dep_fq)
            else:
                default_workspace_dep_by_name[dep_name] = max(default_workspace_dep_by_name.get(dep_name, ""), dep_fq)

    for dep_name, dep_fq in renamed_default_workspace_dep_by_name.items():
        default_workspace_dep_by_name.setdefault(dep_name, dep_fq)

    for crate, annotation_versions in annotations.items():
        for version_key, annotation in annotation_versions.items():
            target_versions = resolver_versions_by_name.get(crate, [])
            if version_key != "*":
                if version_key not in target_versions:
                    continue
                target_versions = [version_key]
            if not annotation.crate_features and not annotation.crate_features_select:
                continue
            for version in target_versions:
                seeds = feature_resolutions_by_fq_crate[fq_crate(crate, version)].feature_seeds
                if annotation.crate_features:
                    seeds.append((annotation.crate_features, platforms.all_mask))
                for triple, features in annotation.crate_features_select.items():
                    if triple in platforms.bits:
                        seeds.append((features, platforms.bits[triple]))

    resolve(ctx, resolver_packages, platforms, debug, roots = None if root_features == None else roots)

    for package in packages:
        feature_resolutions = package["feature_resolutions"]
        features_enabled = feature_resolutions.features_enabled

        for dep in feature_resolutions.possible_deps:
            if "bazel_target" in dep:
                continue

            prefixed_dep_alias = "dep:" + dep["name"]

            for triple in platform_triples:
                if prefixed_dep_alias in features_enabled[triple]:
                    fail("Crate %s has enabled %s but it was not in the lockfile..." % (package["name"], prefixed_dep_alias))

    return struct(
        workspace_dep_labels_by_triple = workspace_dep_labels_by_triple,
        default_workspace_dep_by_name = default_workspace_dep_by_name,
        workspace_dep_by_rename = workspace_dep_by_rename,
    )

_LIBRARY_KINDS = ["cdylib", "dylib", "lib", "proc-macro", "rlib", "staticlib"]

def _library_crate_name(package):
    """Returns the crate name of a package, which `[lib] name` in Cargo.toml can change."""
    for target in package.get("targets", []):
        name = target["name"].replace("-", "_")

        # rules_rust only accepts ASCII crate names.
        if all([c == "_" or c.isalnum() for c in name.elems()]):
            for kind in target.get("kind", []):
                if kind in _LIBRARY_KINDS:
                    return name
    return package["name"].replace("-", "_")

def workspace_dep_data(
        *,
        cargo_metadata,
        feature_resolutions_by_fq_crate,
        platforms,
        repo_root,
        workspace_package,
        use_legacy_rules_rust_platforms,
        lint_configs = {}):
    """Returns the data for data.bzl of each workspace member, by Bazel package.

    Args:
      cargo_metadata: The output of `cargo metadata` for the workspace.
      feature_resolutions_by_fq_crate: The resolved features and dependencies.
      platforms: The result of cargo_platforms().
      repo_root: The directory of the Cargo workspace.
      workspace_package: The Bazel package of the Cargo workspace.
      use_legacy_rules_rust_platforms: Whether to use the platforms of rules_rust.
      lint_configs: The labels of lint configurations by Bazel package.
    """
    platform_triples = platforms.bits.keys()
    crate_names = {
        normalize_path(package["manifest_path"]).removesuffix("/Cargo.toml"): _library_crate_name(package)
        for package in cargo_metadata["packages"]
    }
    dep_data = {}
    for package in cargo_metadata["packages"]:
        aliases = {}
        aliases_by_kind = {
            kind: {triple: {} for triple in platform_triples}
            for kind in ["deps", "build_deps", "dev_deps"]
        }
        enabled_names = {}
        crate_features = {triple: set() for triple in platform_triples}
        deps = {triple: set() for triple in platform_triples}
        build_deps = {triple: set() for triple in platform_triples}
        dev_deps = {triple: set() for triple in platform_triples}
        package_dir = manifest_package_dir(package["manifest_path"], repo_root)
        package_manifest_dir = normalize_path(package["manifest_path"]).removesuffix("/Cargo.toml")
        binaries = {}
        shared_libraries = {}
        feature_resolutions = feature_resolutions_by_fq_crate.get(fq_crate(package["name"], package["version"]))

        for target in package.get("targets", []):
            kinds = target.get("kind", [])
            if "cdylib" not in kinds and "bin" not in kinds:
                continue

            src_path = target.get("src_path")
            if not src_path:
                continue

            entrypoint = normalize_path(src_path).removeprefix(repo_root + "/")
            if package_dir and entrypoint.startswith(package_dir + "/"):
                entrypoint = entrypoint.removeprefix(package_dir + "/")

            if "cdylib" in kinds:
                shared_libraries[target["name"]] = entrypoint
            elif "bin" in kinds:
                binaries[target["name"]] = entrypoint

        for dep in package["dependencies"]:
            bazel_target = dep.get("bazel_target")
            dep_path = dep.get("path")
            if not bazel_target:
                if not dep_path:
                    continue
                bazel_target = "//" + paths.join(workspace_package, normalize_path(dep_path).removeprefix(repo_root + "/"))

            if dep_path and normalize_path(dep_path) == package_manifest_dir:
                continue
            rename = dep.get("rename")
            dep_name = rename or dep["name"]

            # The name of the member's Bazel target can differ from the name of its crate. The name is
            # None if the target already has it: the hub builds other crates with the right name.
            name = rename.replace("-", "_") if rename else dep_path and crate_names.get(normalize_path(dep_path))
            if rename or dep_path:
                aliases[bazel_target] = dep_name.replace("-", "_")

            match = _match_target(dep.get("target"), platforms).matches

            kind = dep["kind"]
            if kind == "dev":
                target_deps = dev_deps
                kind_aliases = aliases_by_kind["dev_deps"]
            elif kind == "build":
                target_deps = build_deps
                kind_aliases = aliases_by_kind["build_deps"]
            else:
                target_deps = deps
                kind_aliases = aliases_by_kind["deps"]

            optional = dep.get("optional")
            for triple in match:
                if optional and feature_resolutions:
                    triple_features = feature_resolutions.features_enabled[triple]
                    if dep_name not in triple_features and ("dep:" + dep_name) not in triple_features:
                        continue

                target_deps[triple].add(bazel_target)
                enabled_names.setdefault(bazel_target, set()).add(name)
                if name:
                    kind_aliases[triple][bazel_target] = name

        # aliases() without arguments has one name for all kinds and platforms. If the enabled
        # dependencies use different ones, keep the last declaration and its package name.
        for bazel_target, names in enabled_names.items():
            if len(names) == 1:
                name = list(names)[0]
                if name:
                    aliases[bazel_target] = name
                else:
                    aliases.pop(bazel_target, None)

        if feature_resolutions:
            for triple in platform_triples:
                crate_features[triple].update(exclude_deps_from_features(feature_resolutions.features_enabled[triple]))

        bazel_package = paths.join(workspace_package, package_dir) if package_dir else workspace_package

        crate_features, crate_features_by_platform = shared_and_per_platform(crate_features, use_legacy_rules_rust_platforms)
        deps, deps_by_platform = shared_and_per_platform(deps, use_legacy_rules_rust_platforms)
        build_deps, build_deps_by_platform = shared_and_per_platform(build_deps, use_legacy_rules_rust_platforms)
        dev_deps, dev_deps_by_platform = shared_and_per_platform(dev_deps, use_legacy_rules_rust_platforms)

        package_dep_data = {
            "aliases": aliases,
            "aliases_by_kind": {
                kind: shared_and_per_platform(
                    {triple: names.items() for triple, names in by_triple.items()},
                    use_legacy_rules_rust_platforms,
                )
                for kind, by_triple in aliases_by_kind.items()
            },
            "binaries": binaries,
            "build_deps": build_deps,
            "build_deps_by_platform": build_deps_by_platform,
            "crate_features": crate_features,
            "crate_features_by_platform": crate_features_by_platform,
            "crate_name": crate_names[package_manifest_dir],
            "deps": deps,
            "deps_by_platform": deps_by_platform,
            "dev_deps": dev_deps,
            "dev_deps_by_platform": dev_deps_by_platform,
            "edition": package.get("edition", "2015"),
            "package_name": package["name"],
            "shared_libraries": shared_libraries,
        }
        lint_config = lint_configs.get(bazel_package)
        if lint_config:
            package_dep_data["lint_config"] = lint_config
        dep_data[bazel_package] = package_dep_data

    return dep_data

def render_dep_data(dep_data):
    return "DEP_DATA = {\n%s\n}\n\n" % "\n".join([
        "    %s: %s," % (repr(package), repr(dep_data[package]))
        for package in sorted(dep_data.keys())
    ])

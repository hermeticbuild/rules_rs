load("@bazel_features//:features.bzl", "bazel_features")
load("@bazel_skylib//lib:paths.bzl", "paths")
load("@host_cargo//:defs.bzl", "RS_HOST_CARGO_LABEL")
load("@toml2json//toml:defs.bzl", "toml")
load("//rs/private:annotations.bzl", "annotation_for", "build_annotation_map", "well_known_annotation_snippet_paths")
load("//rs/private:cargo_credentials.bzl", "load_cargo_credentials")
load(
    "//rs/private:cargo_workspace_graph.bzl",
    "cargo_platforms",
    "cargo_toml_fact",
    "platform_label",
    "render_dep_data",
    "render_string_list",
    "resolve_cargo_workspace_members",
    "resolve_package_facts",
    "split_lockfile_packages",
    "workspace_dep_data",
    _fq_crate = "fq_crate",
    _manifest_package_dir = "manifest_package_dir",
    _normalize_path = "normalize_path",
)
load("//rs/private:crate_repository.bzl", "crate_repository", "local_crate_repository")
load("//rs/private:downloader.bzl", "download_metadata_for_git_crates", "git_fact_key", "new_downloader_state", "parse_git_url", "start_crate_downloads", "start_github_download", _read_member_manifest = "read_member_manifest")
load("//rs/private:git_cargo_workspace_repository.bzl", "git_cargo_workspace_repository")
load("//rs/private:git_crate_metadata_repository.bzl", "git_crate_metadata_repository")
load("//rs/private:lint_flags.bzl", "cargo_toml_lint_flags", "workspace_cargo_toml_lint_flags")
load("//rs/private:registry_config_repository.bzl", "registry_config_repository")
load("//rs/private:registry_utils.bzl", "CRATES_IO_REGISTRY", "registry_config_repo_name", "resolve_registry_source")
load("//rs/private:repository_utils.bzl", "render_select", "spoke_repo_name")
load("//rs/private:visibility.bzl", "visibility_with_internal_access")

# Each feature doubles the number of hubs, so this allows 64.
_MAX_POWERSET_FEATURES = 6

def _git_repo_remote_name(remote):
    scheme_separator = remote.find("://")
    if scheme_separator != -1:
        remote = remote[scheme_separator + len("://"):]

    return remote.replace("/", "_").replace(":", "_").replace("@", "_")

def _external_repo_for_git_source(hub_name, remote, commit):
    return hub_name + "__" + _git_repo_remote_name(remote) + "_" + commit[:8]

def _git_crate_purl(name, version, remote, commit):
    return "pkg:cargo/%s@%s?vcs_url=git+%s@%s" % (name, version, remote, commit)

def _render_ordered_string_list(items):
    """Renders lint flags in the order Cargo applies them."""
    return ",\n        ".join([repr(item) for item in items])

def _render_alias(name, actual, visibility):
    return """
alias(
    name = %r,
    actual = %r,
    visibility = %r,
)""" % (name, actual, visibility)

def _available_hub_renames(dep_by_rename, aliases, member_names, legacy_root_targets):
    """Returns unambiguous Cargo renames whose Bazel package and target names are free."""
    claimed_names = set(legacy_root_targets)
    directories = list(member_names)
    for name, _, _ in aliases:
        claimed_names.add(name)
        directory, separator, _ = name.partition("/")
        directories.append(directory)
        if separator and legacy_root_targets:
            # Creating package //x would invalidate an existing root label //:x/y.
            claimed_names.add(directory)

    # Each shortcut writes <rename>/BUILD.bazel, including on case-insensitive hosts.
    spelling_by_dir = {}
    for name in directories + dep_by_rename.keys():
        key = name.lower()
        if spelling_by_dir.setdefault(key, name) != name:
            spelling_by_dir[key] = None

    return [
        (name, fq)
        for name, fq in sorted(dep_by_rename.items())
        if fq != None and name not in claimed_names and spelling_by_dir[name.lower()] == name
    ]

def _render_cargo_lints_target(name, lint_flags):
    return """
cargo_lints(
    name = {name},
    rustc_lint_flags = [
        {rustc}
    ],
    clippy_lint_flags = [
        {clippy}
    ],
    rustdoc_lint_flags = [
        {rustdoc}
    ],
)""".format(
        name = repr(name),
        rustc = _render_ordered_string_list(lint_flags.rustc_lint_flags),
        clippy = _render_ordered_string_list(lint_flags.clippy_lint_flags),
        rustdoc = _render_ordered_string_list(lint_flags.rustdoc_lint_flags),
    )

def _label_directory(label):
    idx = label.name.rfind("/")
    if idx == -1:
        return label.package

    return paths.join(label.package, label.name[:idx])

def _git_crate_package_path(annotation, strip_prefix):
    workspace_dir = annotation.workspace_cargo_toml.removesuffix("Cargo.toml").removesuffix("/")
    crate_dir = (strip_prefix or "").removeprefix("./").removesuffix("/")

    if workspace_dir and crate_dir:
        return _normalize_path(paths.normalize(paths.join(workspace_dir, crate_dir)))
    return _normalize_path(workspace_dir or crate_dir)

def _target_label(repo_name, package_path, target):
    return "@%s//%s:%s" % (repo_name, package_path, target)

def _add_git_crate(git_repos, hub, hub_name, package, remote, commit):
    repo_name = package["target_repo_name"]
    annotation = package["annotation"]
    git_repo = git_repos.get(repo_name)
    if not git_repo:
        archive_url = ""
        if remote.startswith("https://github.com/"):
            repo_path = remote.removeprefix("https://github.com/").removesuffix(".git")
            archive_url = "https://codeload.github.com/%s/tar.gz/%s" % (repo_path, commit)

        git_repo = {
            "allow_git_cli": hub.allow_git_cli,
            "archive_url": archive_url,
            "build_annotations": {},
            "commit": commit,
            "hub_name": hub_name,
            "patch_args": [],
            "patch_tool": "",
            "patches": set(),
            "remote": remote,
            "use_git": False,
        }
        git_repos[repo_name] = git_repo
    elif git_repo["remote"] != remote or git_repo["commit"] != commit:
        fail("Git crates from %s at %s and %s at %s produce the same repository name %s" % (
            git_repo["remote"],
            git_repo["commit"],
            remote,
            commit,
            repo_name,
        ))

    # Git crates from the same commit share one checkout per hub.
    if annotation.use_git:
        git_repo["use_git"] = True

    build_file_path = paths.join(package["target_package_path"], "BUILD.bazel")
    git_repo["build_annotations"][build_file_path] = annotation
    if annotation.gen_binaries:
        git_repo.setdefault("gen_binaries", {})[build_file_path] = annotation.gen_binaries

    if annotation.patches:
        patch_args = annotation.patch_args
        patch_tool = annotation.patch_tool or ""
        if git_repo["patches"] and (git_repo["patch_args"] != patch_args or git_repo["patch_tool"] != patch_tool):
            fail("Git crates from %s use incompatible patch settings" % repo_name)

        git_repo["patch_args"] = patch_args
        git_repo["patch_tool"] = patch_tool
        git_repo["patches"].update(annotation.patches)

def _registry_crate_fact(mctx, package):
    name = package["name"]
    version = package["version"]
    package["download_token"].wait()

    for line in mctx.read(name + ".jsonl").strip().split("\n"):
        if version not in line:
            continue
        metadata = json.decode(line)
        if metadata["vers"] != version:
            continue

        features = metadata.get("features") or {}

        # Crates published with newer Cargo populate this field for `resolver = "2"`.
        # It can express more nuanced feature dependencies and overrides the keys from legacy features, if present.
        features.update(metadata.get("features2") or {})

        dependencies = metadata["deps"]

        for dep in dependencies:
            if dep["default_features"]:
                dep.pop("default_features")
            if not dep["features"]:
                dep.pop("features")
            if dep.get("target", "") == None:
                dep.pop("target")
            if dep["kind"] == "normal":
                dep.pop("kind")
            if not dep["optional"]:
                dep.pop("optional")

        return dict(features = features, dependencies = dependencies)
    fail("Sparse registry %s has no metadata for %s %s" % (package["source"], name, version))

def _git_crate_fact(mctx, package, debug):
    member = package.get("member_crate_cargo_toml_info")
    if member:
        cargo_toml = _read_member_manifest(mctx, member)
    else:
        cargo_toml = package["cargo_toml_json"]
    fact = cargo_toml_fact(cargo_toml, package.get("workspace_cargo_toml_json"), strip_prefix = package.get("strip_prefix", ""))
    if debug and not fact["dependencies"]:
        print(package["name"], package["version"], package["source"])
    return fact

def _watch_files(mctx, files):
    if bazel_features.external_deps.watch_supports_multiple_paths:
        mctx.watch(*files)
    else:
        for file in files:
            mctx.watch(file)

def _feature_variants(cfg):
    """Returns the hubs to generate for a from_cargo tag, each with its name and root features."""
    if cfg.use_legacy_rules_rust_platforms and (cfg.root_features or cfg.feature_powerset):
        # Each platform has its own features, but the legacy platforms have one label for GNU and musl, for example.
        fail("root_features and feature_powerset of the hub `%s` cannot be combined with use_legacy_rules_rust_platforms" % cfg.name)

    if not cfg.feature_powerset:
        if cfg.workspace_member_labels and not cfg.root_features:
            fail("workspace_member_labels of the hub `%s` needs root_features or feature_powerset" % cfg.name)
        return [struct(name = cfg.name, root_features = cfg.root_features or None)]

    if cfg.root_features or len(cfg.feature_powerset) != 1:
        fail("feature_powerset of the hub `%s` supports one workspace member and cannot be combined with root_features" % cfg.name)

    package, features = cfg.feature_powerset.items()[0]
    if len(set(features)) != len(features):
        fail("feature_powerset[%r] of the hub `%s` has duplicate features" % (package, cfg.name))
    if len(features) > _MAX_POWERSET_FEATURES:
        fail("feature_powerset[%r] of the hub `%s` has more than %d features" % (package, cfg.name, _MAX_POWERSET_FEATURES))

    combinations = [[]]
    for feature in sorted(features):
        combinations += [combination + [feature] for combination in combinations]
    return [
        struct(
            name = "%s__%d" % (cfg.name, index) if index else cfg.name,
            root_features = {package: combination},
        )
        for index, combination in enumerate(combinations)
    ]

def _workspace_member_labels(cfg, variant):
    labels = {}
    for member, template in cfg.workspace_member_labels.items():
        if not template.startswith("//"):
            fail("workspace_member_labels[%r] of the hub `%s` must start with //" % (member, cfg.name))
        labels[member] = "@@" + cfg.cargo_toml.repo_name + template.replace("{variant}", variant.name)
    return labels

def _read_workspace(mctx, hub, cargo_path):
    """Reads the inputs that all variants of a hub share."""

    # Keep metadata paths under external/<repo> so mctx.watch can track files
    # even when the repository is symlinked into the repository contents cache.
    manifest = mctx.path(hub.cfg.cargo_toml)
    result = mctx.execute(
        [cargo_path, "metadata", "--manifest-path", manifest, "--no-deps", "--locked", "--format-version=1", "--quiet"] +
        (["--config", str(mctx.path(hub.cargo_config))] if hub.cargo_config else []),
        working_directory = str(manifest.dirname),
    )
    if result.return_code != 0:
        fail(result.stdout + "\n" + result.stderr)
    return struct(
        # The resolver changes the metadata in place, so each variant decodes its own copy.
        cargo_metadata_json = result.stdout,
        cargo_toml_json = toml.decode_file(mctx, hub.cfg.cargo_toml),
        manifests = {},
    )

def _decode_manifest(mctx, workspace, path):
    if path not in workspace.manifests:
        workspace.manifests[path] = toml.decode_file(mctx, path)
    return workspace.manifests[path]

def _generate_hub_and_spokes(mctx, hub, variant, workspace, platforms, suggested_annotation_snippet_paths, git_repos, facts):
    cfg = hub.cfg
    hub_name = variant.name
    scoped = variant.root_features != None
    workspace_member_labels = _workspace_member_labels(cfg, variant)
    platform_triples = platforms.bits.keys()
    use_legacy_rules_rust_platforms = cfg.use_legacy_rules_rust_platforms
    mctx.report_progress("Reading workspace metadata")

    cargo_metadata = json.decode(workspace.cargo_metadata_json)

    existing_facts = getattr(mctx, "facts", {}) or {}

    workspace_cargo_toml_json = workspace.cargo_toml_json
    split_packages = split_lockfile_packages(
        hub_name,
        cargo_metadata,
        workspace_cargo_toml_json,
        hub.packages,
    )
    packages = split_packages.packages
    workspace_members = split_packages.workspace_members

    # Workspace members and path dependencies can change without a Cargo.lock edit.
    _watch_files(mctx, [cfg.cargo_toml, cfg.cargo_lock] + split_packages.manifest_paths)

    mctx.report_progress("Computing dependencies and features")

    # All spokes need visibility to the crates they depend on, including Git checkouts.
    internal_packages = set(["@%s//:__subpackages__" % hub_name])
    facts_by_fq_crate = {}
    package_by_fq = {}
    for package in packages:
        name = package["name"]
        version = package["version"]
        git_source = package.get("git_source")
        if package["source"].startswith("path+"):
            fact = cargo_toml_fact(_decode_manifest(mctx, workspace, package["manifest_path"]))
        else:
            key = package["fact_key"]
            encoded_fact = facts.get(key) or existing_facts.get(key)
            if encoded_fact != None:
                facts[key] = encoded_fact
                fact = json.decode(encoded_fact)
            else:
                fact = _git_crate_fact(mctx, package, cfg.debug) if git_source else _registry_crate_fact(mctx, package)

                # Encode the manifest because Bazel limits the depth of extension facts.
                facts[key] = json.encode(fact)

        if git_source:
            package["strip_prefix"] = fact["strip_prefix"]
            remote, commit = git_source
            repo_name = _external_repo_for_git_source(hub_name, remote, commit)
        else:
            repo_name = spoke_repo_name(hub_name, name, version)
        package["target_repo_name"] = repo_name
        internal_packages.add("@%s//:__subpackages__" % repo_name)
        fq = _fq_crate(name, version)
        facts_by_fq_crate[fq] = fact
        package_by_fq[fq] = package

    resolved_facts = resolve_package_facts(packages, facts_by_fq_crate)

    workspace_resolution = resolve_cargo_workspace_members(
        mctx,
        cargo_metadata = cargo_metadata,
        packages = packages,
        workspace_members = workspace_members,
        package_resolution = resolved_facts,
        annotations = hub.annotations,
        platforms = platforms,
        materialize_workspace_members = False,
        validate_lockfile = cfg.validate_lockfile,
        debug = cfg.debug,
        dep_label_prefix = "@%s//" % hub_name,
        root_features = variant.root_features,
        workspace_member_labels = workspace_member_labels,
    )

    mctx.report_progress("Initializing spokes")

    internal_packages = list(internal_packages)

    for package in packages:
        crate_name = package["name"]
        version = package["version"]
        source = package["source"]

        feature_resolutions = resolved_facts.feature_resolutions_by_fq_crate[_fq_crate(crate_name, version)]

        annotation = annotation_for(hub.annotations, crate_name, version, hub_name)
        package["annotation"] = annotation
        package["visibility"] = visibility_with_internal_access(annotation.visibility, internal_packages)
        suggested_annotation = None
        if annotation.gen_build_script == "auto" and hub_name == cfg.name:
            snippet_path = suggested_annotation_snippet_paths.get(crate_name)
            if snippet_path:
                suggested_annotation = mctx.read(snippet_path).strip()
        deps_select = dict(feature_resolutions.deps) if annotation.deps_select else feature_resolutions.deps
        for triple, deps in annotation.deps_select.items():
            deps_select[triple] = deps_select.get(triple, []) + deps

        if suggested_annotation:
            print("""
WARNING: A well-known crate annotation exists to make builds of {crate} in Cargo hub {hub_name} more hermetic! Apply the following to your MODULE.bazel:

```
{formatted_well_known_annotation}
```

If non-hermetic builds of {crate} are acceptable, then you can disable this warning by configuring your MODULE.bazel like so:

```
crate.annotation(
    crate = "{crate}",
    gen_build_script = "on",
)
```""".format(
                crate = crate_name,
                formatted_well_known_annotation = suggested_annotation,
                hub_name = hub_name,
            ))

        kwargs = dict(
            hub_name = hub_name,
            crate_visibility = package["visibility"],
            gen_build_script = annotation.gen_build_script,
            build_script_deps = [],
            build_script_deps_select = feature_resolutions.build_deps,
            build_script_compile_data = annotation.build_script_compile_data,
            build_script_data = annotation.build_script_data,
            build_script_data_select = annotation.build_script_data_select,
            build_script_env = annotation.build_script_env,
            build_script_env_files = annotation.build_script_env_files,
            allow_build_script_to_detect_nonhermetic_paths = annotation.allow_build_script_to_detect_nonhermetic_paths,
            build_script_toolchains = annotation.build_script_toolchains,
            build_script_tools = annotation.build_script_tools,
            build_script_tags = annotation.build_script_tags,
            build_script_tools_select = annotation.build_script_tools_select,
            build_script_env_select = annotation.build_script_env_select,
            rustc_env = annotation.rustc_env,
            rustc_flags = annotation.rustc_flags,
            rustc_flags_select = annotation.rustc_flags_select,
            data = annotation.data,
            compile_data = annotation.compile_data,
            disable_pipelining = annotation.disable_pipelining,
            deps = annotation.deps,
            crate_tags = annotation.tags,
            deps_select = deps_select,
            link_deps = annotation.link_deps,
            link_deps_select = annotation.link_deps_select,
            target_compatible_with = annotation.target_compatible_with,
            target_compatible_with_select = annotation.target_compatible_with_select,
            aliases = feature_resolutions.aliases,
            crate_features = annotation.crate_features,
            crate_features_select = feature_resolutions.features_enabled,
            use_legacy_rules_rust_platforms = use_legacy_rules_rust_platforms,
        )

        repo_name = package["target_repo_name"]
        package["target_package_path"] = ""

        if source.startswith("git+"):
            remote, commit = package["git_source"]

            package["target_package_path"] = _git_crate_package_path(annotation, package["strip_prefix"])
            _add_git_crate(git_repos, hub, hub_name, package, remote, commit)

            git_crate_metadata_repository(
                name = spoke_repo_name(hub_name, crate_name, version),
                package_name = crate_name,
                package_version = version,
                purl = _git_crate_purl(crate_name, version, remote, commit),
                **kwargs
            )
            continue

        kwargs.update(
            additive_build_file = annotation.additive_build_file,
            additive_build_file_content = annotation.additive_build_file_content,
            gen_binaries = annotation.gen_binaries,
            patch_args = annotation.patch_args,
            patch_tool = annotation.patch_tool,
            patches = annotation.patches,
        )
        if source.startswith("sparse+"):
            checksum = package["checksum"]

            qualifiers = {}
            if source != CRATES_IO_REGISTRY:
                qualifiers["repository_url"] = source.split("+", 1)[1]

            crate_repository(
                name = repo_name,
                crate_name = crate_name,
                version = version,
                registry_config = "@%s//:dl" % registry_config_repo_name(cfg.name, source),
                sbom_extra_qualifiers = qualifiers,
                checksum = checksum,
                # The repository will need to recompute these, but this lets us avoid serializing them.
                use_home_cargo_credentials = bool(hub.cargo_credentials),
                cargo_config = hub.cargo_config,
                source = source,
                **kwargs
            )
        else:
            local_crate_repository(
                name = repo_name,
                path = package["local_path"],
                **kwargs
            )

    mctx.report_progress("Initializing hub")

    repo_root = _normalize_path(cargo_metadata["workspace_root"])
    workspace_package = _label_directory(cfg.cargo_toml)

    workspace_lints_present = cfg.generate_lint_config and "lints" in workspace_cargo_toml_json.get("workspace", {})
    workspace_manifest_path = paths.join(repo_root, "Cargo.toml")
    lint_configs = {}
    lint_targets = [("cargo_lints", cargo_toml_lint_flags(workspace_cargo_toml_json))]
    if workspace_lints_present:
        lint_targets.append(("workspace_cargo_lints", workspace_cargo_toml_lint_flags(workspace_cargo_toml_json)))
    lint_packages = cargo_metadata["packages"] if cfg.generate_lint_config else []
    for index, package in enumerate(lint_packages):
        manifest_path = _normalize_path(package["manifest_path"])
        if manifest_path == workspace_manifest_path:
            cargo_toml_json = workspace_cargo_toml_json
        else:
            cargo_toml_json = _decode_manifest(mctx, workspace, package["manifest_path"])
        lints = cargo_toml_json.get("lints", {})
        package_dir = _manifest_package_dir(manifest_path, repo_root)
        bazel_package = paths.join(workspace_package, package_dir) if package_dir else workspace_package

        if lints.get("workspace") == True:
            if workspace_lints_present:
                lint_configs[bazel_package] = "@%s//:workspace_cargo_lints" % hub_name
        elif lints.get("rust") or lints.get("clippy") or lints.get("rustdoc"):
            if manifest_path == workspace_manifest_path:
                lint_configs[bazel_package] = "@%s//:cargo_lints" % hub_name
            else:
                target_name = "_cargo_lints_%d" % index
                lint_configs[bazel_package] = "@%s//:%s" % (hub_name, target_name)
                lint_targets.append((
                    target_name,
                    cargo_toml_lint_flags(cargo_toml_json),
                ))

    aliases = []
    for name, versions in resolved_facts.versions_by_name.items():
        default_fq = workspace_resolution.default_workspace_dep_by_name.get(name)
        for version in versions:
            fq = _fq_crate(name, version)
            package = package_by_fq[fq]
            annotation = package["annotation"]
            crate_visibility = package["visibility"]
            target_repo_name = package["target_repo_name"]
            target_package_path = package["target_package_path"]

            aliases.append((
                fq,
                _target_label(target_repo_name, target_package_path, name),
                crate_visibility,
            ))
            for binary in annotation.gen_binaries:
                aliases.append((
                    "%s__%s" % (fq, binary),
                    _target_label(target_repo_name, target_package_path, binary + "__bin"),
                    crate_visibility,
                ))

            for alias_name, target in sorted(annotation.extra_aliased_targets.items()):
                versioned_alias = "%s-%s" % (alias_name, version)
                aliases.append((
                    versioned_alias,
                    _target_label(target_repo_name, target_package_path, target),
                    crate_visibility,
                ))
                if len(versions) == 1:
                    aliases.append((alias_name, "//" + versioned_alias, crate_visibility))

            if fq == default_fq:
                aliases.append((name, "//" + fq, crate_visibility))
                for binary in annotation.gen_binaries:
                    aliases.append((
                        "%s__%s" % (name, binary),
                        "//%s__%s" % (fq, binary),
                        crate_visibility,
                    ))

    unlabeled_members = []
    for package in cargo_metadata["packages"]:
        if scoped:
            # A target outside the hub is only right if it uses the features of this hub.
            if package["name"] in workspace_member_labels:
                aliases.append((
                    _fq_crate(package["name"], package["version"]),
                    workspace_member_labels[package["name"]],
                    ["//visibility:public"],
                ))
            else:
                unlabeled_members.append(package)
            continue

        package_dir = _manifest_package_dir(package["manifest_path"], repo_root)
        bazel_package = paths.join(workspace_package, package_dir).removesuffix("/")
        if not bazel_package:
            # The alias relies on Bazel's `//foo/bar` -> `//foo/bar:bar`
            # shorthand to pick a target name. When the workspace member is
            # at the bazel workspace root, there's no path component to
            # derive a name from.
            continue
        aliases.append((
            _fq_crate(package["name"], package["version"]),
            "@@%s//%s" % (cfg.cargo_toml.repo_name, bazel_package),
            ["//visibility:public"],
        ))

    legacy_root_targets = []
    if not cfg.incompatible_no_root_alias_targets:
        legacy_root_targets = ["_workspace_deps"] + [name for name, _ in lint_targets]
    for rename, fq in _available_hub_renames(
        workspace_resolution.workspace_dep_by_rename,
        aliases,
        [package["name"] for package in cargo_metadata["packages"]],
        legacy_root_targets,
    ):
        # `[patch]` can replace a registry crate with a workspace member, which has no name-only alias.
        if fq in package_by_fq:
            aliases.append((rename, "//" + fq, package_by_fq[fq]["visibility"]))

    files = {
        _fq_crate(package["name"], package["version"]) + "/BUILD.bazel": """load("@rules_rs//rs/private:unlabeled_member.bzl", "unlabeled_member")

unlabeled_member(name = %r, member = %r)
""" % (_fq_crate(package["name"], package["version"]), package["name"])
        for package in unlabeled_members
    }
    hub_contents = []
    for name, actual, visibility in aliases:
        build_file = name + "/BUILD.bazel"
        if build_file in files:
            fail("Duplicate alias @%s//%s" % (hub_name, name))
        files[build_file] = _render_alias(paths.basename(name), actual, visibility)
        if not cfg.incompatible_no_root_alias_targets:
            hub_contents.append(_render_alias(name, actual, visibility))

    workspace_deps, conditional_workspace_deps = render_select(
        [],
        workspace_resolution.workspace_dep_labels_by_triple,
        use_legacy_rules_rust_platforms,
    )

    hub_contents.append(
        """
package(
    default_visibility = ["//visibility:public"],
)

filegroup(
    name = "_workspace_deps",
    srcs = [
        %s
    ]%s,
)""" % (
            ",\n        ".join(['"%s"' % dep for dep in sorted(workspace_deps)]),
            " + " + conditional_workspace_deps if conditional_workspace_deps else "",
        ),
    )

    hub_contents.append("""load("@rules_rs//rs/private:cargo_lints.bzl", "cargo_lints")""")

    for target_name, lint_flags in lint_targets:
        hub_contents.append(_render_cargo_lints_target(target_name, lint_flags))

    resolved_platforms = set([platform_label(triple, use_legacy_rules_rust_platforms) for triple in platform_triples])

    files["BUILD.bazel"] = "\n".join(hub_contents)
    files["platforms.bzl"] = "RESOLVED_PLATFORMS = select(%s)\n" % repr({
        platform: []
        for platform in resolved_platforms
    } | {"//conditions:default": ["@platforms//:incompatible"]})

    dep_data = workspace_dep_data(
        cargo_metadata = cargo_metadata,
        feature_resolutions_by_fq_crate = resolved_facts.feature_resolutions_by_fq_crate,
        platforms = platforms,
        repo_root = repo_root,
        workspace_package = workspace_package,
        use_legacy_rules_rust_platforms = use_legacy_rules_rust_platforms,
        lint_configs = lint_configs,
    )
    _write_package_data(files, dep_data, sorted(resolved_platforms), hub_name, scoped)
    if not cfg.incompatible_no_root_crate_data and not scoped:
        files["data.bzl"] = render_dep_data(dep_data)
        files["defs.bzl"] = _render_root_defs(resolved_platforms, hub_name)

    if cfg.feature_powerset and hub_name == cfg.name:
        files["variants.bzl"] = _render_feature_variants(
            _feature_variants(cfg),
            sorted([data["package_name"] for data in dep_data.values()]),
        )

    _hub_repo(name = hub_name, contents = files)

def _render_feature_variants(variants, members):
    loads = []
    entries = []
    for variant_index, variant in enumerate(variants):
        packages = []
        for member_index, member in enumerate(members):
            symbols = {
                symbol: "_%s_%d_%d" % (symbol, variant_index, member_index)
                for symbol in ["aliases", "all_crate_deps", "crate_data"]
            }
            loads.append("load(%r, %s)" % (
                "@%s//%s:data.bzl" % (variant.name, member),
                ", ".join(["%s = %r" % (local, symbol) for symbol, local in symbols.items()]),
            ))
            packages.append("%r: struct(%s)" % (member, ", ".join(["%s = %s" % item for item in symbols.items()])))
        entries.append("    %r: struct(name = %r, packages = {%s})," % (
            tuple(variant.root_features.values()[0]),
            variant.name,
            ", ".join(packages),
        ))
    return "\n".join(loads + ["", "FEATURE_VARIANTS = {"] + entries + ["}", ""])

def _render_root_defs(resolved_platforms, hub_name):
    return """load(":data.bzl", "DEP_DATA")
load("@rules_rs//rs/private:all_crate_deps.bzl", _all_crate_deps = "all_crate_deps", _crate_aliases = "crate_aliases")

_PLATFORMS = [
    {platforms}
]

def aliases(package_name = None, normal = False, normal_dev = False, build = False):
    dep_data = DEP_DATA.get(package_name or native.package_name())
    if not dep_data:
        return {{}}

    return _crate_aliases(dep_data, _PLATFORMS, normal = normal, normal_dev = normal_dev, build = build)

def crate_name(package_name = None):
    dep_data = DEP_DATA.get(package_name or native.package_name())
    if not dep_data:
        return None

    return dep_data["crate_name"]

def edition(package_name = None):
    dep_data = DEP_DATA.get(package_name or native.package_name())
    if not dep_data:
        return None

    return dep_data["edition"]

def lint_config(package_name = None):
    dep_data = DEP_DATA.get(package_name or native.package_name())
    if not dep_data:
        return None

    return dep_data.get("lint_config")

def all_crate_deps(
        normal = False,
        normal_dev = False,
        build = False,
        package_name = None,
        cargo_only = False):

    dep_data = DEP_DATA.get(package_name or native.package_name())
    if not dep_data:
        return []

    return _all_crate_deps(
        dep_data,
        platforms = _PLATFORMS,
        normal = normal,
        normal_dev = normal_dev,
        build = build,
        filter_prefix = {this_repo} if cargo_only else None,
    )
""".format(
        platforms = render_string_list(resolved_platforms),
        this_repo = repr("@" + hub_name + "//"),
    )

def _write_package_data(files, dep_data, platforms, hub_name, scoped):
    files["packages.bzl"] = "PACKAGES = %s\n" % repr({package: dep_data[package]["package_name"] for package in sorted(dep_data)})
    for data in dep_data.values():
        # Keep empty branches so platform-only deps stay conditional.
        data = data | {"platforms": platforms}
        name = data["package_name"]
        files.setdefault(name + "/BUILD.bazel", "")
        files[name + "/data.bzl"] = """load("@rules_rs//rs/private:all_crate_deps.bzl", _all_crate_deps = "all_crate_deps", _crate_aliases = "crate_aliases")

_THIS_REPO = {this_repo}

_CRATE_DATA = {crate_data}

def crate_data():
    return _CRATE_DATA

def aliases(normal = False, normal_dev = False, build = False):
    return _crate_aliases(_CRATE_DATA, _CRATE_DATA["platforms"], normal = normal, normal_dev = normal_dev, build = build)

def all_crate_deps(
        normal = False,
        normal_dev = False,
        build = False,
        cargo_only = False):
    return _all_crate_deps(
        _CRATE_DATA,
        platforms = _CRATE_DATA["platforms"],
        normal = normal,
        normal_dev = normal_dev,
        build = build,
        filter_prefix = _THIS_REPO if cargo_only else None,
    )
""".format(
            # The hubs of a powerset are not in use_repo, so only canonical labels work there.
            crate_data = repr(data).replace('"@%s//' % hub_name, '_THIS_REPO + "'),
            this_repo = '"@@" + Label("//:BUILD.bazel").repo_name + "//"' if scoped else repr("@" + hub_name + "//"),
        )

_ALLOW_GIT_ENV = "RULES_RS_ALLOW_GIT"

def _crate_impl(mctx):
    allow_git_override = mctx.getenv(_ALLOW_GIT_ENV)
    if allow_git_override != None and allow_git_override not in ("true", "false"):
        fail("%s must be \"true\" or \"false\", got \"%s\"" % (_ALLOW_GIT_ENV, allow_git_override))

    # TODO(zbarsky): Kick off `cargo` fetch early to mitigate https://github.com/bazelbuild/bazel/issues/26995
    cargo_path = mctx.path(RS_HOST_CARGO_LABEL)

    existing_facts = getattr(mctx, "facts", {}) or {}
    downloader_state = new_downloader_state()
    suggested_annotation_snippet_paths = well_known_annotation_snippet_paths(mctx)

    global_cargo_config = None
    global_use_home_cargo_credentials = False
    for mod in mctx.modules:
        # A dependency's standalone configuration must not override the root module's configuration.
        if not mod.is_root:
            continue

        if len(mod.tags.config) > 1:
            fail("Only one `crate.config` tag may be declared by the root module")

        if mod.tags.config:
            global_cargo_config = mod.tags.config[0].cargo_config_toml
            global_use_home_cargo_credentials = mod.tags.config[0].use_home_cargo_credentials

    hubs = []
    parsed_cargo_configs = {}
    direct_deps = []
    direct_dev_deps = []

    for mod in mctx.modules:
        if not mod.tags.from_cargo:
            if mod.tags.config:
                # The root module can configure dependency closures without declaring a closure.
                # Dependency modules that only declare crate.config remain valid when ignored.
                continue
            fail("`.from_cargo` is required. Please update %s" % mod.name)

        for cfg in mod.tags.from_cargo:
            annotations = build_annotation_map(mod, cfg.name, cfg.platform_triples)
            if mod.is_root:
                if mctx.is_dev_dependency(cfg):
                    direct_dev_deps.append(cfg.name)
                else:
                    direct_deps.append(cfg.name)

            effective_cargo_config = cfg.cargo_config or global_cargo_config

            cargo_config = {}
            if effective_cargo_config:
                cargo_config = parsed_cargo_configs.get(effective_cargo_config)
                if cargo_config == None:
                    mctx.watch(effective_cargo_config)
                    cargo_config = toml.decode_file(mctx, effective_cargo_config)
                    parsed_cargo_configs[effective_cargo_config] = cargo_config

            allow_git_cli = cfg.allow_git_cli if allow_git_override == None else allow_git_override == "true"
            registries = set()
            downloads = []
            packages = toml.decode_file(mctx, cfg.cargo_lock).get("package", [])
            for package in packages:
                package["annotation"] = annotation_for(annotations, package["name"], package["version"], cfg.name)
                source = resolve_registry_source(package.get("source"), cargo_config)
                if not source:
                    continue
                package["source"] = source
                if source.startswith("sparse+"):
                    registries.add(source)
                    key = package["name"] + "_" + package["version"]
                elif source.startswith("git+"):
                    # Enforce allow_git_cli even when a cached fact lets us skip the clone.
                    if not allow_git_cli and not source.startswith("git+https://github.com/"):
                        fail("The crate %s %s of the hub `%s` comes from %s, which needs git, and `allow_git_cli` is false." % (
                            package["name"],
                            package["version"],
                            cfg.name,
                            source,
                        ))
                    package["git_source"] = parse_git_url(source)
                    key = git_fact_key(source, package)
                elif source.startswith("path+"):
                    continue
                else:
                    fail("Unknown source " + source)

                package["fact_key"] = key
                if key in existing_facts:
                    continue

                # GitHub workspaces can require a second download for member manifests.
                if source.startswith("git+https://github.com/"):
                    start_github_download(mctx, downloader_state, package)
                else:
                    downloads.append(package)

            use_home_cargo_credentials = cfg.use_home_cargo_credentials or global_use_home_cargo_credentials
            if use_home_cargo_credentials and not effective_cargo_config:
                fail("Must provide cargo_config or crate.config(cargo_config_toml = ...) when using cargo credentials")
            hubs.append(struct(
                cfg = cfg,
                annotations = annotations,
                packages = packages,
                registries = registries,
                downloads = downloads,
                cargo_config = effective_cargo_config,
                cargo_credentials = load_cargo_credentials(mctx, cargo_config) if use_home_cargo_credentials else {},
                use_home_cargo_credentials = use_home_cargo_credentials,
                allow_git_cli = allow_git_cli,
            ))

    legacy_hubs = [hub.cfg.name for hub in hubs if not hub.cfg.incompatible_no_root_alias_targets]
    if legacy_hubs:
        print("WARNING: Root alias targets (@hub//:name) will be removed after March 1, 2027. " +
              "Use @hub//name and set incompatible_no_root_alias_targets = True in crate.from_cargo for " +
              ", ".join(sorted(legacy_hubs)) + ".\n" +
              "Each @hub//name alias has its own BUILD file, so Bazel can reuse analysis for targets that depend only on unchanged aliases.")

    root_data_hubs = [
        hub.cfg.name
        for hub in hubs
        if not (hub.cfg.incompatible_no_root_crate_data or hub.cfg.root_features or hub.cfg.feature_powerset)
    ]
    if root_data_hubs:
        print("WARNING: Hub-wide @hub//:data.bzl and @hub//:defs.bzl will be removed after March 1, 2027. " +
              "Load @hub//<cargo-package-name>:data.bzl and set incompatible_no_root_crate_data = True in crate.from_cargo for " +
              ", ".join(sorted(root_data_hubs)) + ".\n" +
              "When one member's metadata changes, Bazel can reuse analysis for targets that load only other members' data.bzl files.")

    for hub in hubs:
        start_crate_downloads(mctx, downloader_state, hub.downloads, hub.cargo_credentials)
        for source in sorted(hub.registries):
            registry_config_repository(
                name = registry_config_repo_name(hub.cfg.name, source),
                source = source,
                cargo_config = hub.cargo_config,
                use_home_cargo_credentials = hub.use_home_cargo_credentials,
            )

    download_metadata_for_git_crates(mctx, downloader_state)

    facts = {}
    git_repos = {}
    platforms_by_triples = {}
    for hub in hubs:
        triples = tuple(hub.cfg.platform_triples)
        if triples not in platforms_by_triples:
            platforms_by_triples[triples] = cargo_platforms(triples)
        workspace = _read_workspace(mctx, hub, cargo_path)
        for variant in _feature_variants(hub.cfg):
            _generate_hub_and_spokes(
                mctx,
                hub,
                variant,
                workspace,
                platforms_by_triples[triples],
                suggested_annotation_snippet_paths = suggested_annotation_snippet_paths,
                git_repos = git_repos,
                facts = facts,
            )

    archive_downloads = {}
    for git_repo in git_repos.values():
        url = git_repo["archive_url"]
        if not url:
            continue

        key = "git_archive_integrity:" + url
        if key in existing_facts:
            # Preserve the pin even when this checkout temporarily uses use_git.
            integrity = existing_facts[key]
            if not integrity:
                fail("MODULE.bazel.lock has an empty Git archive checksum for " + url)
            facts[key] = integrity
        elif not git_repo["use_git"] and key not in archive_downloads:
            archive_downloads[key] = mctx.download(
                url,
                "git_archives/%s.tar.gz" % len(archive_downloads),
                # Without a fallback to git, a failed download must fail, so that Bazel reports the cause.
                allow_fail = all([r["allow_git_cli"] for r in git_repos.values() if r["archive_url"] == url and not r["use_git"]]),
                block = False,
            )

    for key, token in archive_downloads.items():
        result = token.wait()
        if result.success:
            facts[key] = result.integrity

    for repo_name, attrs in git_repos.items():
        annotations = attrs.pop("build_annotations")
        attrs["patches"] = list(attrs["patches"])
        git_cargo_workspace_repository(
            name = repo_name,
            additive_build_files = {
                path: annotation.additive_build_file
                for path, annotation in annotations.items()
                if annotation.additive_build_file
            },
            archive_integrity = facts.get("git_archive_integrity:" + attrs["archive_url"], ""),
            build_files = {path: annotation.additive_build_file_content for path, annotation in annotations.items()},
            workspace_cargo_tomls = {path: annotation.workspace_cargo_toml for path, annotation in annotations.items()},
            **attrs
        )

    kwargs = dict(
        root_module_direct_deps = direct_deps,
        root_module_direct_dev_deps = direct_dev_deps,
        reproducible = True,
    )

    if hasattr(mctx, "facts"):
        kwargs["facts"] = facts

    return mctx.extension_metadata(**kwargs)

_config = tag_class(
    doc = "Global Cargo configuration for closures that do not provide their own cargo_config.",
    attrs = {
        "cargo_config_toml": attr.label(
            doc = "The Cargo configuration file applied to every closure without cargo_config.",
            mandatory = True,
        ),
        "use_home_cargo_credentials": attr.bool(
            doc = "Load ~/.cargo/credentials.toml for every Cargo closure.",
        ),
    },
)

_from_cargo = tag_class(
    doc = "Generates a repo @crates from a Cargo.toml / Cargo.lock pair.",
    # Ordering is controlled for readability in generated docs.
    attrs = {
        "name": attr.string(
            doc = "The name of the repo to generate",
            default = "crates",
        ),
    } | {
        "cargo_toml": attr.label(
            doc = "The workspace-level Cargo.toml. There can be multiple crates in the workspace.",
            mandatory = True,
        ),
        "cargo_lock": attr.label(mandatory = True),
        "cargo_config": attr.label(),
        "allow_git_cli": attr.bool(
            doc = "If false, fail when a Git crate requires the Git CLI (for example, non-GitHub remotes or submodules). " +
                  "`--repo_env=%s=true|false` overrides this setting when set." % _ALLOW_GIT_ENV,
            default = True,
        ),
        "generate_lint_config": attr.bool(
            doc = "If true, generate per-package Cargo lint configuration by reading workspace member manifests.",
            default = False,
        ),
        "incompatible_no_root_alias_targets": attr.bool(
            doc = "Omit root aliases such as @crates//:serde. The subpackage aliases such as @crates//serde are always generated.",
            default = False,
        ),
        "incompatible_no_root_crate_data": attr.bool(
            doc = "Omit the hub-wide data.bzl and defs.bzl. Each workspace member has its own @crates//<cargo-package-name>:data.bzl.",
            default = False,
        ),
        "use_home_cargo_credentials": attr.bool(
            doc = "If set, the ruleset will load `~/cargo/credentials.toml` and attach those credentials to registry requests.",
        ),
        "platform_triples": attr.string_list(
            mandatory = True,
            doc = "The set of triples to resolve for. They must correspond to the union of any exec/target platforms that will participate in your build.",
        ),
        "use_legacy_rules_rust_platforms": attr.bool(
            doc = "If true, use the legacy rules_rust platforms. If false, use rules_rs platforms.",
            default = False,
        ),
        "root_features": attr.string_list_dict(
            doc = "Resolve only what the given workspace members need with exactly the given features. List `default` to enable the default features. The `deps` of a crate.annotation are not followed, so use a separate hub without root_features if a patch needs them. Cannot be combined with use_legacy_rules_rust_platforms.",
        ),
        "feature_powerset": attr.string_list_dict(
            doc = "Generate one hub for each subset of up to %d features of one workspace member. `FEATURE_VARIANTS` in variants.bzl of this hub maps each sorted tuple of features to its hub. Cannot be combined with use_legacy_rules_rust_platforms." % _MAX_POWERSET_FEATURES,
        ),
        "workspace_member_labels": attr.string_dict(
            doc = "The targets to use for dependencies on workspace members, with root_features or feature_powerset. Labels start with // and refer to the repository of cargo_toml. `{variant}` expands to the name of the hub. A target that depends on a member without a label fails.",
        ),
        "validate_lockfile": attr.bool(
            doc = "If true, fail if Cargo.lock versions don't satisfy Cargo.toml requirements.",
            default = True,
        ),
        "debug": attr.bool(),
    },
)

_ANNOTATION_COMMON_ATTRS = {
    "crate": attr.string(
        doc = "The name of the crate the annotation is applied to",
        mandatory = True,
    ),
    "version": attr.string(
        doc = "The version of the crate the annotation is applied to. Defaults to all versions.",
        default = "*",
    ),
    "repositories": attr.string_list(
        doc = "Repository names specified by crate.from_cargo(name=...). Defaults to all repositories.",
    ),
}

_ANNOTATION_SELECTABLE_ATTRS = {
    "build_script_data": attr.label_list(
        doc = "Labels to add to a crate's `cargo_build_script::data` attribute.",
    ),
    "build_script_env": attr.string_dict(
        doc = "Environment variables to add to a crate's `cargo_build_script::env` attribute.",
    ),
    "build_script_tools": attr.label_list(
        doc = "Labels to add to a crate's `cargo_build_script::tools` attribute.",
    ),
    "crate_features": attr.string_list(
        doc = "Features to add to a crate's `rust_library::crate_features` attribute.",
    ),
    "deps": attr.label_list(
        doc = "Dependencies to add to a crate's `rust_library::deps` attribute.",
    ),
    "link_deps": attr.label_list(
        doc = "Native dependencies to add to a crate's `rust_library::link_deps` attribute.",
    ),
    "rustc_flags": attr.string_list(
        doc = "Flags to add to a crate's `rust_library::rustc_flags` attribute.",
    ),
    "target_compatible_with": attr.label_list(
        doc = "Constraints to add to a crate's `target_compatible_with` attribute.",
    ),
}

_annotation = tag_class(
    doc = "A collection of extra attributes and settings for a particular crate.",
    attrs = _ANNOTATION_COMMON_ATTRS | _ANNOTATION_SELECTABLE_ATTRS | {
        "additive_build_file": attr.label(
            doc = "A file containing extra contents to write to the bottom of generated BUILD files.",
        ),
        "additive_build_file_content": attr.string(
            doc = "Extra contents to write to the bottom of generated BUILD files.",
        ),
        # "alias_rule": attr.string(
        #     doc = "Alias rule to use instead of `native.alias()`.  Overrides [render_config](#render_config)'s 'default_alias_rule'.",
        # ),
        "build_script_compile_data": attr.label_list(
            doc = "Additional files used by rustc when compiling the crate's build script.",
        ),
        # "build_script_data_glob": attr.string_list(
        #     doc = "A list of glob patterns to add to a crate's `cargo_build_script::data` attribute",
        # ),
        # "build_script_deps": attr.label_list(
        #     doc = "A list of labels to add to a crate's `cargo_build_script::deps` attribute.",
        # ),
        "build_script_env_files": attr.label_list(
            doc = "Files containing additional environment variables for a crate's `cargo_build_script`.",
            allow_files = True,
        ),
        "allow_build_script_to_detect_nonhermetic_paths": attr.bool(
            default = False,
            doc = "Allow this crate's build script to emit absolute host-system paths in rustc-link-search, rustc-env, or metadata directives.",
        ),
        # "build_script_link_deps": attr.label_list(
        #     doc = "A list of labels to add to a crate's `cargo_build_script::link_deps` attribute.",
        # ),
        # "build_script_rundir": attr.string(
        #     doc = "An override for the build script's rundir attribute.",
        # ),
        # "build_script_rustc_env": attr.string_dict(
        #     doc = "Additional environment variables to set on a crate's `cargo_build_script::env` attribute.",
        # ),
        "build_script_toolchains": attr.label_list(
            doc = "A list of labels to set on a crate's `cargo_build_script::toolchains` attribute.",
        ),
        "build_script_tags": attr.string_list(
            doc = "A list of tags to add to a crate's `cargo_build_script` target.",
        ),
        "compile_data": attr.label_list(
            doc = "Additional files used when compiling the crate's library, proc macro, and binaries.",
        ),
        # "compile_data_glob": attr.string_list(
        # doc = "A list of glob patterns to add to a crate's `rust_library::compile_data` attribute.",
        # ),
        # "compile_data_glob_excludes": attr.string_list(
        # doc = "A list of glob patterns to be excllued from a crate's `rust_library::compile_data` attribute.",
        # ),
        "data": attr.label_list(
            doc = "A list of labels to add to a crate's `rust_library::data` attribute.",
        ),
        # "data_glob": attr.string_list(
        #     doc = "A list of glob patterns to add to a crate's `rust_library::data` attribute.",
        # ),
        "deps": attr.label_list(
            doc = "A list of labels to add to a crate's `rust_library::deps` attribute.",
        ),
        "tags": attr.string_list(
            doc = "A list of tags to add to a crate's generated targets.",
        ),
        "disable_pipelining": attr.bool(
            doc = "If True, disables pipelining for library targets for this crate.",
        ),
        "extra_aliased_targets": attr.string_dict(
            doc = "A dictionary mapping alias names in the hub repository to target names in the generated crate package.",
        ),
        # "gen_all_binaries": attr.bool(
        #     doc = "If true, generates `rust_binary` targets for all of the crates bins",
        # ),
        "gen_binaries": attr.string_list(
            doc = "As a list, the subset of the crate's bins that should get `rust_binary` targets produced.",
        ),
        "gen_build_script": attr.string(
            doc = "An authoritative flag to determine whether or not to produce `cargo_build_script` targets for the current crate. Supported values are 'on', 'off', and 'auto'.",
            values = ["auto", "on", "off"],
            default = "auto",
        ),
        # "override_target_bin": attr.label(
        #     doc = "An optional alternate target to use when something depends on this crate to allow the parent repo to provide its own version of this dependency.",
        # ),
        # "override_target_build_script": attr.label(
        #     doc = "An optional alternate target to use when something depends on this crate to allow the parent repo to provide its own version of this dependency.",
        # ),
        # "override_target_lib": attr.label(
        #     doc = "An optional alternate target to use when something depends on this crate to allow the parent repo to provide its own version of this dependency.",
        # ),
        # "override_target_proc_macro": attr.label(
        #     doc = "An optional alternate target to use when something depends on this crate to allow the parent repo to provide its own version of this dependency.",
        # ),
        "patch_args": attr.string_list(
            doc = "The `patch_args` attribute of a Bazel repository rule. See [http_archive.patch_args](https://docs.bazel.build/versions/main/repo/http.html#http_archive-patch_args)",
        ),
        "patch_tool": attr.string(
            doc = "The `patch_tool` attribute of a Bazel repository rule. See [http_archive.patch_tool](https://docs.bazel.build/versions/main/repo/http.html#http_archive-patch_tool)",
        ),
        "patches": attr.label_list(
            doc = "The `patches` attribute of a Bazel repository rule. See [http_archive.patches](https://docs.bazel.build/versions/main/repo/http.html#http_archive-patches)",
        ),
        "rustc_env": attr.string_dict(
            doc = "Additional variables to set on a crate's `rust_library::rustc_env` attribute.",
        ),
        # "rustc_env_files": attr.label_list(
        #     doc = "A list of labels to set on a crate's `rust_library::rustc_env_files` attribute.",
        # ),
        # "shallow_since": attr.string(
        #     doc = "An optional timestamp used for crates originating from a git repository instead of a crate registry. This flag optimizes fetching the source code.",
        # ),
        "strip_prefix": attr.string(),
        "use_git": attr.bool(
            doc = "For a Git crate, fetch the complete Git checkout instead of a GitHub source archive. " +
                  "Applies to all crates sharing this Git commit in the hub. Fails if allow_git_cli is false after any RULES_RS_ALLOW_GIT override.",
        ),
        "visibility": attr.label_list(
            default = ["//visibility:public"],
            doc = "Visibility of generated libraries, procedural macros, binaries, and hub aliases. Labels resolve in the declaring module. Generated dependencies within the Cargo closure retain access; package metadata remains public.",
        ),
        "workspace_cargo_toml": attr.string(
            doc = "For crates from git, the ruleset assumes the (workspace) Cargo.toml is in the repo root. This attribute overrides the assumption. Set it if downloading the Cargo.toml fails with a 404 error.",
            default = "Cargo.toml",
        ),
    },
)

_annotation_select = tag_class(
    doc = "A collection of build attributes applied to a crate for selected platform triples. Source attributes such as patches and workspace_cargo_toml belong on crate.annotation.",
    attrs = _ANNOTATION_COMMON_ATTRS | {
        "triples": attr.string_list(
            doc = "Platform triples to which the annotation applies.",
            mandatory = True,
        ),
    } | _ANNOTATION_SELECTABLE_ATTRS,
)

crate = module_extension(
    implementation = _crate_impl,
    tag_classes = {
        "annotation": _annotation,
        "annotation_select": _annotation_select,
        "config": _config,
        "from_cargo": _from_cargo,
    },
)

def _hub_repo_impl(rctx):
    for path, contents in rctx.attr.contents.items():
        rctx.file(path, contents)
    rctx.file("REPO.bazel", "")

_hub_repo = repository_rule(
    implementation = _hub_repo_impl,
    attrs = {
        "contents": attr.string_dict(
            doc = "A mapping of file names to text they should contain.",
            mandatory = True,
        ),
    },
)

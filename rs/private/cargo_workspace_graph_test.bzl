load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":all_crate_deps.bzl", "crate_aliases")
load(":cargo_workspace_graph.bzl", "cargo_platforms", "cargo_toml_dependencies", "cargo_toml_fact", "locked_dependency_versions", "new_feature_resolutions", "resolve_cargo_workspace_members", "resolve_package_facts", "select_dependency_version", "split_lockfile_packages", "workspace_dep_data")
load(":resolver.bzl", "resolve")

def _select_dependency_version_uses_package_name_impl(ctx):
    env = unittest.begin(ctx)

    got = select_dependency_version(
        {
            "name": "alloc",
            "package": "rustc-std-workspace-alloc",
            "req": "1.0.0",
        },
        {
            "rustc-std-workspace-alloc": ["1.99.0"],
        },
    )

    asserts.equals(env, "1.99.0", got)
    return unittest.end(env)

def _select_dependency_version_uses_req_for_duplicate_versions_impl(ctx):
    env = unittest.begin(ctx)

    versions_by_name = locked_dependency_versions(
        {
            "dependencies": [
                "wasi 0.11.1+wasi-snapshot-preview1",
                "wasi 0.14.4+wasi-0.2.4",
            ],
        },
        {},
    )

    got_wasi = select_dependency_version(
        {
            "name": "wasi",
            "req": "0.11.0",
        },
        versions_by_name,
    )
    got_wasip2 = select_dependency_version(
        {
            "name": "wasip2",
            "package": "wasi",
            "req": "0.14.4",
        },
        versions_by_name,
    )

    asserts.equals(env, "0.11.1+wasi-snapshot-preview1", got_wasi)
    asserts.equals(env, "0.14.4+wasi-0.2.4", got_wasip2)
    return unittest.end(env)

select_dependency_version_uses_package_name_test = unittest.make(_select_dependency_version_uses_package_name_impl)
select_dependency_version_uses_req_for_duplicate_versions_test = unittest.make(_select_dependency_version_uses_req_for_duplicate_versions_impl)

def _cargo_toml_dependencies_normalizes_dependency_specs_impl(ctx):
    env = unittest.begin(ctx)

    got = cargo_toml_dependencies(
        {
            "package": {
                "name": "test",
            },
            "dependencies": {
                "alloc": {
                    "features": ["serde"],
                    "package": "rustc-std-workspace-alloc",
                    "path": "../rustc-std-workspace-alloc",
                    "version": "1.0.0",
                },
                "serde": "1",
            },
            "target": {
                "cfg(windows)": {
                    "dependencies": {
                        "windows-sys": {
                            "version": "1",
                        },
                    },
                },
            },
        },
    )

    asserts.equals(env, [
        {
            "default_features": True,
            "features": ["serde"],
            "name": "alloc",
            "optional": False,
            "package": "rustc-std-workspace-alloc",
            "req": "1.0.0",
        },
        {
            "name": "serde",
            "req": "1",
        },
        {
            "default_features": True,
            "features": [],
            "name": "windows-sys",
            "optional": False,
            "req": "1",
            "target": "cfg(windows)",
        },
    ], got)
    return unittest.end(env)

cargo_toml_dependencies_normalizes_dependency_specs_test = unittest.make(_cargo_toml_dependencies_normalizes_dependency_specs_impl)

def _cargo_toml_dependencies_handles_workspace_inheritance_impl(ctx):
    env = unittest.begin(ctx)

    got = cargo_toml_dependencies(
        {
            "package": {
                "name": "test",
            },
            "dependencies": {
                "serde": {
                    "features": ["derive"],
                    "workspace": True,
                },
            },
        },
        {
            "workspace": {
                "dependencies": {
                    "serde": {
                        "default-features": False,
                        "features": ["alloc"],
                        "version": "1.0.0",
                    },
                },
            },
        },
    )

    asserts.equals(env, [
        {
            "default_features": False,
            "features": ["alloc", "derive"],
            "name": "serde",
            "optional": False,
            "req": "1.0.0",
        },
    ], got)
    return unittest.end(env)

cargo_toml_dependencies_handles_workspace_inheritance_test = unittest.make(_cargo_toml_dependencies_handles_workspace_inheritance_impl)

def _split_lockfile_packages_finds_local_package_paths_impl(ctx):
    env = unittest.begin(ctx)

    got = split_lockfile_packages(
        hub_name = "hub",
        cargo_metadata = {
            "packages": [
                {
                    "dependencies": [
                        {
                            "name": "path-dep",
                            "path": "/repo/crates/path-dep",
                        },
                    ],
                    "manifest_path": "/repo/root/Cargo.toml",
                    "name": "root",
                    "version": "0.1.0",
                },
            ],
        },
        all_packages = [
            {
                "name": "root",
                "version": "0.1.0",
            },
            {
                "name": "path-dep",
                "version": "1.0.0",
            },
            {
                "name": "patched-crate",
                "version": "1.0.0",
            },
            {
                "name": "serde",
                "source": "sparse+https://index.crates.io/",
                "version": "1.0.0",
            },
        ],
        workspace_cargo_toml = {
            "patch": {
                "crates-io": {
                    "patched": {
                        "package": "patched-crate",
                        "path": "vendor/patched",
                    },
                },
            },
        },
        repo_root = "/repo",
    )

    asserts.equals(env, [
        "/repo/root/Cargo.toml",
        "/repo/crates/path-dep/Cargo.toml",
        "/repo/vendor/patched/Cargo.toml",
    ], got.manifest_paths)
    asserts.equals(env, [
        {
            "name": "root",
            "version": "0.1.0",
        },
    ], got.workspace_members)
    asserts.equals(env, [
        {
            "local_path": "/repo/crates/path-dep",
            "manifest_path": "/repo/crates/path-dep/Cargo.toml",
            "name": "path-dep",
            "source": "path+hub/crates/path-dep",
            "version": "1.0.0",
        },
        {
            "local_path": "/repo/vendor/patched",
            "manifest_path": "/repo/vendor/patched/Cargo.toml",
            "name": "patched-crate",
            "source": "path+hub/vendor/patched",
            "version": "1.0.0",
        },
        {
            "name": "serde",
            "source": "sparse+https://index.crates.io/",
            "version": "1.0.0",
        },
    ], got.packages)
    return unittest.end(env)

split_lockfile_packages_finds_local_package_paths_test = unittest.make(_split_lockfile_packages_finds_local_package_paths_impl)

def _resolve_package_facts_attaches_feature_resolutions_impl(ctx):
    env = unittest.begin(ctx)

    packages = [
        {
            "name": "serde",
            "version": "1.0.0",
        },
    ]
    got = resolve_package_facts(
        packages,
        {
            "serde-1.0.0": {
                "dependencies": [
                    {
                        "name": "serde_derive",
                        "optional": True,
                    },
                ],
                "features": {
                    "derive": ["dep:serde_derive"],
                },
            },
        },
    )

    asserts.equals(env, {"serde": ["1.0.0"]}, got.versions_by_name)
    asserts.true(env, "feature_resolutions" in packages[0])
    asserts.equals(env, ["serde-1.0.0"], got.feature_resolutions_by_fq_crate.keys())
    return unittest.end(env)

resolve_package_facts_attaches_feature_resolutions_test = unittest.make(_resolve_package_facts_attaches_feature_resolutions_impl)

def _resolve_handles_deep_dependency_chains_impl(ctx):
    env = unittest.begin(ctx)

    triple = "x86_64-unknown-linux-gnu"
    triples = [triple]
    packages = []
    resolutions = []
    for index in range(300):
        name = "chain-%s" % index
        possible_deps = []
        if index:
            possible_deps.append({
                "bazel_target": "//chain-%s" % (index - 1),
                "package_index": index - 1,
                "name": "chain-%s" % (index - 1),
                "platforms": 1,
            })

        possible_features = {"forward": []}
        if index:
            possible_features["forward"] = ["chain-%s/forward" % (index - 1)]

        resolution = new_feature_resolutions(index, possible_deps, possible_features)
        resolutions.append(resolution)
        packages.append({
            "feature_resolutions": resolution,
            "name": name,
            "version": "1.0.0",
        })

    resolutions[-1].feature_seeds.append((["forward"], 1))
    resolve(None, packages, cargo_platforms(triples), False)

    asserts.true(env, "forward" in resolutions[0].features_enabled[triple])
    asserts.equals(env, ["//chain-0"], sorted(resolutions[1].deps[triple]))
    return unittest.end(env)

resolve_handles_deep_dependency_chains_test = unittest.make(_resolve_handles_deep_dependency_chains_impl)

def _platform_bits_impl(ctx):
    env = unittest.begin(ctx)
    triples = ["x86_64-vendor%s-linux-gnu" % i for i in range(513)]
    platforms = cargo_platforms(triples)
    last = platforms.bits[triples[-1]]
    asserts.equals(env, platforms.bits[triples[-2]] * 2, last)
    asserts.equals(env, last * 2 - 1, platforms.all_mask)
    return unittest.end(env)

platform_bits_test = unittest.make(_platform_bits_impl)

def _resolve_codec_dependency(triples, dependency, features, crate_features_select, crate_features = []):
    packages = [{"name": "codec", "version": "1"}, {"name": "consumer", "version": "1"}]
    resolved = resolve_package_facts(packages, {
        "codec-1": {},
        "consumer-1": {"dependencies": [dependency], "features": features},
    })
    resolve_cargo_workspace_members(
        None,
        cargo_metadata = {"packages": []},
        packages = packages,
        workspace_members = [],
        package_resolution = resolved,
        annotations = {"consumer": {"*": struct(crate_features = crate_features, crate_features_select = crate_features_select)}},
        platforms = cargo_platforms(triples),
        materialize_workspace_members = False,
    )
    return packages[0]["feature_resolutions"], packages[1]["feature_resolutions"]

def _late_optional_feature_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    macos = "aarch64-apple-darwin"
    windows = "x86_64-pc-windows-msvc"
    codec, consumer = _resolve_codec_dependency(
        [linux, macos, windows],
        dependency = {
            "name": "backend",
            "package": "codec",
            "optional": True,
            "default_features": False,
            "target": 'cfg(feature = "ready")',
        },
        features = {"forward": ["backend?/simd"], "later": ["next"], "next": ["ready"]},
        crate_features_select = {linux: ["ready"], macos: ["later"]},
        crate_features = ["forward", "dep:backend"],
    )
    for triple in [linux, macos]:
        asserts.equals(env, ["simd"], codec.features_enabled[triple])
        asserts.equals(env, ["//codec-1"], consumer.deps[triple])
    asserts.equals(env, [], codec.features_enabled[windows])
    asserts.equals(env, [], consumer.deps[windows])
    asserts.equals(env, {"//codec-1": "backend"}, consumer.aliases)
    return unittest.end(env)

late_optional_feature_test = unittest.make(_late_optional_feature_impl)

def _negated_feature_cfg_order_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    windows = "x86_64-pc-windows-msvc"
    codec, consumer = _resolve_codec_dependency(
        [linux, windows],
        dependency = {"name": "codec", "default_features": False, "target": 'cfg(not(feature = "off"))'},
        features = {"forward": ["codec/simd"], "disable": ["off"], "first": ["forward", "disable"], "last": ["disable", "forward"]},
        crate_features_select = {windows: ["last"], linux: ["first"]},
    )
    asserts.equals(env, [linux, windows], consumer.features_enabled.keys())
    asserts.equals(env, ["simd"], codec.features_enabled[linux])
    asserts.equals(env, [], codec.features_enabled[windows])
    return unittest.end(env)

negated_feature_cfg_order_test = unittest.make(_negated_feature_cfg_order_impl)

def _resolve_cargo_workspace_members_ignores_weak_features_for_unresolved_optional_deps_impl(ctx):
    env = unittest.begin(ctx)

    triple = "x86_64-unknown-linux-gnu"
    packages = [{
        "dependencies": [],
        "name": "flate2",
        "version": "1.0.0",
    }]
    package_resolution = resolve_package_facts(
        packages,
        {
            "flate2-1.0.0": {
                "dependencies": [{
                    "default_features": False,
                    "name": "zlib-rs",
                    "optional": True,
                    "req": "1",
                }],
                "features": {
                    "runtime_detection": ["zlib-rs?/std"],
                },
            },
        },
    )

    resolve_cargo_workspace_members(
        None,
        cargo_metadata = {
            "packages": [{
                "dependencies": [{
                    "features": ["runtime_detection"],
                    "name": "flate2",
                    "req": "1",
                    "source": "registry+https://github.com/rust-lang/crates.io-index",
                    "uses_default_features": False,
                }],
                "features": {},
                "manifest_path": "/workspace/Cargo.toml",
                "name": "consumer",
                "version": "0.1.0",
            }],
            "workspace_root": "/workspace",
        },
        packages = packages,
        workspace_members = [{
            "dependencies": ["flate2 1.0.0"],
            "name": "consumer",
            "version": "0.1.0",
        }],
        package_resolution = package_resolution,
        annotations = {},
        platforms = cargo_platforms([triple]),
        materialize_workspace_members = False,
    )

    flate2_resolution = package_resolution.feature_resolutions_by_fq_crate["flate2-1.0.0"]
    asserts.equals(env, ["runtime_detection"], sorted(flate2_resolution.features_enabled[triple]))
    asserts.equals(env, [], sorted(flate2_resolution.deps[triple]))
    return unittest.end(env)

resolve_cargo_workspace_members_ignores_weak_features_for_unresolved_optional_deps_test = unittest.make(_resolve_cargo_workspace_members_ignores_weak_features_for_unresolved_optional_deps_impl)

def _workspace_members_use_different_versions_for_same_name_impl(ctx):
    env = unittest.begin(ctx)
    triple = "aarch64-apple-darwin"
    packages = [{"name": "itoa", "version": version} for version in ["0.4.8", "1.0.19"]]
    members = []
    for member, plain, renamed in [("a", "0.4.8", "1.0.19"), ("b", "1.0.19", "0.4.8")]:
        members.append({
            "name": member,
            "version": "0.1.0",
            "manifest_path": "/ws/%s/Cargo.toml" % member,
            "dependencies": [
                {"name": "itoa", "req": plain},
                {"name": "itoa", "req": renamed, "rename": "shared"},
            ],
        })

    graph = resolve_cargo_workspace_members(
        None,
        cargo_metadata = {"packages": members},
        packages = packages,
        workspace_members = [
            {"name": member["name"], "version": member["version"], "dependencies": ["itoa 0.4.8", "itoa 1.0.19"]}
            for member in members
        ],
        package_resolution = resolve_package_facts(packages, {"itoa-0.4.8": {}, "itoa-1.0.19": {}}),
        annotations = {},
        platforms = cargo_platforms([triple]),
        materialize_workspace_members = False,
    )
    asserts.equals(env, None, graph.workspace_dep_by_rename.get("shared"))
    asserts.equals(env, ["//itoa-0.4.8", "//itoa-1.0.19"], sorted(graph.workspace_dep_labels_by_triple[triple]))
    return unittest.end(env)

workspace_members_use_different_versions_for_same_name_test = unittest.make(_workspace_members_use_different_versions_for_same_name_impl)

def _locked_versions_impl(ctx):
    env = unittest.begin(ctx)
    triple = "x86_64-unknown-linux-gnu"
    registry = {"source": "registry+https://github.com/rust-lang/crates.io-index"}
    git = {"source": "git+https://example.com/heck?branch=main"}
    broad = {"name": "heck", "req": ">=0.4, <0.6", "features": ["broad"]}

    # Listed are the versions of heck in Cargo.lock with their sources, and those that the member uses.
    for name, dependencies, versions, expected in [
        # Cargo takes the lowest version for the broad requirement, once Cargo.lock has both.
        ("disabled dependency", [
            broad | registry,
            {"name": "heck", "rename": "trial", "req": "^0.5", "optional": True} | registry,
            {"name": "heck", "req": "^0.4", "target": "cfg(windows)"} | registry,
        ], {"0.4.1": registry, "0.5.0": registry}, ["0.4.1"]),
        ("older path", [
            broad | registry,
            {"name": "heck", "rename": "local", "req": "*", "path": "/ws/heck", "optional": True},
        ], {"0.4.1": {}, "0.5.0": registry}, ["0.5.0"]),
        ("newer path", [
            broad | {"path": "/ws/heck"},
            {"name": "heck", "rename": "released", "req": "^0.4", "optional": True} | registry,
        ], {"0.4.1": registry, "0.5.0": {}}, ["0.5.0"]),
        ("git", [
            broad | git,
            {"name": "heck", "rename": "released", "req": "^0.4", "optional": True} | registry,
        ], {"0.4.1": registry, "0.5.0": {"source": git["source"] + "#0123456"}}, ["0.5.0"]),
        ("patch", [
            broad | registry,
            {"name": "heck", "rename": "trial", "req": "^0.5", "optional": True} | registry,
        ], {"0.4.1": {}, "0.5.0": registry}, ["0.4.1"]),
        # The path names one package, but no version requirement can tell these two apart.
        ("two paths", [
            broad | {"req": "*", "path": "/ws/v2"},
            {"name": "heck", "rename": "old", "req": "*", "path": "/ws/v1", "optional": True},
        ], {"0.5.0": {"manifest_path": "/ws/v1/Cargo.toml"}, "0.5.0+v2": {"manifest_path": "/ws/v2/Cargo.toml"}}, ["0.5.0+v2"]),
    ]:
        packages = [{"name": "heck", "version": version} | source for version, source in versions.items()]
        resolved = resolve_package_facts(packages, {"heck-" + version: {} for version in versions})
        graph = resolve_cargo_workspace_members(
            None,
            cargo_metadata = {"packages": [{"name": "app", "version": "0.1.0", "manifest_path": "/ws/app/Cargo.toml", "dependencies": dependencies}]},
            packages = packages,
            workspace_members = [{"name": "app", "version": "0.1.0", "dependencies": ["heck " + version for version in versions]}],
            package_resolution = resolved,
            annotations = {},
            platforms = cargo_platforms([triple]),
            materialize_workspace_members = False,
        )
        by_crate = resolved.feature_resolutions_by_fq_crate
        asserts.equals(env, ["//heck-" + version for version in expected], by_crate["app-0.1.0"].deps[triple], name)
        asserts.equals(env, expected, [version for version in versions if "broad" in by_crate["heck-" + version].features_enabled[triple]], name)
        asserts.true(env, "//heck-" + expected[0] in graph.workspace_dep_labels_by_triple[triple], name)
    return unittest.end(env)

locked_versions_test = unittest.make(_locked_versions_impl)

# Regression for https://github.com/hermeticbuild/rules_rs/issues/274.
def _target_build_dependencies_impl(ctx):
    env = unittest.begin(ctx)
    got = cargo_toml_dependencies(
        {"package": {"name": "consumer"}, "target": {"cfg(windows)": {
            "dependencies": {"runtime": "1"},
            "build-dependencies": {"generator": {"workspace": True, "optional": True, "features": ["extra"]}},
        }}},
        {"workspace": {"dependencies": {"generator": {"package": "actual-generator", "version": "2", "default-features": False, "features": ["base"]}}}},
    )
    asserts.equals(env, 2, len(got))
    asserts.equals(env, {"name": "runtime", "req": "1", "target": "cfg(windows)"}, got[0])
    asserts.equals(env, {
        "name": "generator",
        "package": "actual-generator",
        "req": "2",
        "target": "cfg(windows)",
        "kind": "build",
        "optional": True,
        "default_features": False,
        "features": ["base", "extra"],
    }, got[1])
    return unittest.end(env)

target_build_dependencies_test = unittest.make(_target_build_dependencies_impl)

# Regression for https://github.com/hermeticbuild/rules_rs/issues/275.
def _optional_dependency_features_impl(ctx):
    env = unittest.begin(ctx)
    manifest = {
        "package": {"name": "consumer"},
        "dependencies": {
            "plain": {"optional": True, "version": "1"},
            "renamed": {"optional": True, "package": "actual", "version": "1"},
            "hidden": {"optional": True, "version": "1"},
            "explicit": {"optional": True, "version": "1"},
            "required": "1",
        },
        "target": {"cfg(windows)": {"dependencies": {"conditional": {"optional": True, "version": "1"}}}},
        "features": {"activate": ["dep:hidden", "dep:explicit"], "explicit": ["plain"]},
    }
    features = cargo_toml_fact(manifest)["features"]
    asserts.equals(env, {
        "activate": ["dep:hidden", "dep:explicit"],
        "explicit": ["plain"],
        "plain": ["dep:plain"],
        "renamed": ["dep:renamed"],
        "conditional": ["dep:conditional"],
    }, features)
    asserts.equals(env, {"activate": ["dep:hidden", "dep:explicit"], "explicit": ["plain"]}, manifest["features"])
    return unittest.end(env)

optional_dependency_features_test = unittest.make(_optional_dependency_features_impl)

def _dependency_names_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    windows = "x86_64-pc-windows-msvc"
    build = {"kind": "build"}
    dev = {"kind": "dev"}
    unix = {"target": "cfg(unix)"}
    win = {"target": "cfg(windows)"}

    # The libraries of the members wire-codec, catalog and cafe-lib are called wire, __ and café.
    # xml-rs is outside the workspace, so its library's name is unknown.
    def dep(name, *args, rename = None, optional = False):
        result = {"name": name, "kind": None, "path": "/ws/" + name, "bazel_target": name, "optional": optional}
        if rename:
            result["rename"] = rename
        for arg in args:
            result = result | arg
        return result

    registry = {"path": None}

    # Where the enabled dependencies disagree, aliases() keeps the last declaration under its package name.
    fallback = "the last declaration"

    # Listed are the names for aliases(), and for its arguments normal, build and normal_dev. A pair
    # has the names on Linux and on Windows. None means that the crate keeps its own name.
    for name, dependencies, enabled, expected in [
        ("disabled build dependency", [
            dep("wire-codec", rename = "wire_codec", optional = True),
            dep("wire-codec", build, optional = True),
        ], ["dep:wire_codec"], ("wire_codec", "wire_codec", None, None)),
        ("disabled normal dependency", [
            dep("wire-codec", build, optional = True),
            dep("wire-codec", rename = "wire_codec", optional = True),
        ], ["dep:wire-codec"], ("wire", None, "wire", None)),
        ("disabled dependency", [
            dep("wire-codec", optional = True),
        ], [], (fallback, None, None, None)),
        ("library name for tests", [
            dep("wire-codec", rename = "wire_codec", optional = True),
            dep("wire-codec", dev),
        ], ["dep:wire_codec"], (fallback, "wire_codec", None, "wire")),
        ("known and unknown names", [
            dep("xml-rs", rename = "xml"),
            dep("xml-rs", build),
        ], [], (fallback, "xml", None, None)),
        ("unknown and known names", [
            dep("xml-rs", build),
            dep("xml-rs", rename = "xml"),
        ], [], (fallback, "xml", None, None)),
        ("known and unknown names on different platforms", [
            dep("xml-rs", unix, rename = "xml"),
            dep("xml-rs", win),
        ], [], (fallback, ("xml", None), None, None)),
        ("different names on different platforms", [
            dep("xml-rs", registry, rename = "layout", optional = True),
            dep("xml-rs", registry, rename = "terminal", optional = True),
            dep("xml-rs", registry, dev, rename = "layout"),
        ], {linux: ["dep:layout"], windows: ["dep:terminal"]}, (fallback, ("layout", "terminal"), None, "layout")),
        ("rename for tests", [
            dep("xml-rs", dev, rename = "reference"),
            dep("xml-rs", unix, optional = True),
        ], ["dep:xml-rs"], (fallback, None, None, "reference")),
        ("rename for tests of a disabled dependency", [
            dep("xml-rs", dev, rename = "reference"),
            dep("xml-rs", unix, optional = True),
        ], [], ("reference", None, None, "reference")),
        ("rename of a registry crate for tests", [
            dep("xml-rs", registry, dev, rename = "reference"),
            dep("xml-rs", registry, unix),
        ], [], (fallback, None, None, "reference")),
        ("disabled dependency after a disagreement", [
            dep("wire-codec", rename = "codec"),
            dep("wire-codec", dev, rename = "reference"),
            dep("wire-codec", win, rename = "codec", optional = True),
        ], [], (fallback, "codec", None, "reference")),
        ("library name of underscores", [dep("catalog")], [], ("__", "__", None, None)),
        # Neither rules_rust nor rustc accepts the name café for a dependency.
        ("library name that is not ASCII", [dep("cafe-lib")], [], ("cafe_lib", "cafe_lib", None, None)),
    ]:
        dep_data = workspace_dep_data(
            cargo_metadata = {"packages": [
                {
                    "name": package,
                    "version": "1.0.0",
                    "manifest_path": "/ws/%s/Cargo.toml" % package,
                    "dependencies": package_dependencies,
                    "targets": [{"kind": ["lib"], "name": library}],
                }
                for package, library, package_dependencies in [
                    ("app", "app", dependencies),
                    ("cafe-lib", "café", []),
                    ("catalog", "__", []),
                    ("wire-codec", "wire", []),
                ]
            ]},
            feature_resolutions_by_fq_crate = {
                "app-1.0.0": struct(features_enabled = enabled if type(enabled) == "dict" else {linux: enabled, windows: enabled}),
            },
            platforms = cargo_platforms([linux, windows]),
            repo_root = "/ws",
            workspace_package = "",
            use_legacy_rules_rust_platforms = False,
        )
        asserts.equals(env, "cafe_lib", dep_data["cafe-lib"]["crate_name"])

        label = dependencies[0]["bazel_target"]
        expected = list(expected)
        if expected[0] == fallback:
            expected[0] = [
                (dependency.get("rename") or dependency["name"]).replace("-", "_")
                for dependency in dependencies
                if dependency.get("rename") or dependency["path"]
            ][-1]
        got = [crate_aliases(dep_data["app"], []).get(label)]
        for kind in ["deps", "build_deps", "dev_deps"]:
            shared, by_platform = dep_data["app"]["aliases_by_kind"][kind]
            on_linux, on_windows = [
                dict(shared + by_platform.get("@rules_rs//rs/platforms/config:" + triple, [])).get(label)
                for triple in [linux, windows]
            ]
            got.append(on_linux if on_linux == on_windows else (on_linux, on_windows))
        asserts.equals(env, expected, got, name)
    return unittest.end(env)

dependency_names_test = unittest.make(_dependency_names_impl)

def _member(name, dependencies, features = {}, version = "1.0.0", kind = "lib"):
    return {
        "name": name,
        "version": version,
        "targets": [{"kind": [kind], "name": name}],
        "manifest_path": "/ws/%s/Cargo.toml" % name,
        "dependencies": [
            {"kind": None, "source": None if "path" in dep else "registry+https://github.com/rust-lang/crates.io-index"} | dep
            for dep in dependencies
        ],
        "features": features,
    }

def _root_features_dep_data(members, locked, packages, facts, triples, root_features, workspace_member_labels = {}):
    resolved = resolve_package_facts(packages, facts)
    cargo_metadata = {"packages": members}
    platforms = cargo_platforms(triples)
    resolve_cargo_workspace_members(
        None,
        cargo_metadata = cargo_metadata,
        packages = packages,
        workspace_members = [
            {"name": member["name"], "version": member["version"], "dependencies": locked.get(member["name"], [])}
            for member in members
        ],
        package_resolution = resolved,
        annotations = {},
        platforms = platforms,
        materialize_workspace_members = False,
        dep_label_prefix = "@hub//",
        root_features = root_features,
        workspace_member_labels = workspace_member_labels,
    )
    return resolved.feature_resolutions_by_fq_crate, workspace_dep_data(
        cargo_metadata = cargo_metadata,
        feature_resolutions_by_fq_crate = resolved.feature_resolutions_by_fq_crate,
        platforms = platforms,
        repo_root = "/ws",
        workspace_package = "",
        use_legacy_rules_rust_platforms = False,
    )

def _root_features_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    windows = "x86_64-pc-windows-msvc"

    # codec 1 is a workspace member, and codec 2 is a registry crate with the same name.
    by_crate, dep_data = _root_features_dep_data(
        members = [
            _member(
                "app",
                [
                    {"name": "codec", "req": "^1", "path": "/ws/codec", "features": ["used"], "uses_default_features": False},
                    {"name": "codec", "rename": "codec2", "req": "^2", "optional": True, "uses_default_features": False},
                    {"name": "backend", "req": "1", "kind": "dev"},
                    {"name": "windows-only", "req": "1", "target": "cfg(windows)"},
                    {"name": "app", "req": "*", "path": "/ws/app", "kind": "dev", "features": ["testing"], "uses_default_features": False},
                ],
                features = {"default": ["extra"], "extra": [], "codec2": ["dep:codec2"], "fast": ["codec2/fast"], "testing": []},
            ),
            _member(
                "codec",
                [{"name": "unused", "req": "1", "kind": "dev", "features": ["leaked"]}],
                features = {"used": [], "other": []},
            ),
            _member(
                "other",
                [
                    {"name": "codec", "req": "^1", "path": "/ws/codec", "features": ["other"]},
                    {"name": "unused", "req": "1", "features": ["leaked"]},
                ],
                features = {"default": []},
            ),
        ],
        locked = {
            "app": ["app", "backend", "codec 1.0.0", "codec 2.0.0", "windows-only"],
            "codec": ["unused"],
            "other": ["codec 1.0.0", "unused"],
        },
        packages = [
            {"name": "codec", "version": "2.0.0"},
            {"name": "backend", "version": "1.0.0"},
            {"name": "windows-only", "version": "1.0.0", "dependencies": ["build-helper"]},
            {"name": "build-helper", "version": "1.0.0"},
            {"name": "unused", "version": "1.0.0"},
        ],
        facts = {
            "codec-2.0.0": {"features": {"fast": []}},
            "backend-1.0.0": {},
            "windows-only-1.0.0": {"dependencies": [{"name": "build-helper", "kind": "build", "req": "1"}]},
            "build-helper-1.0.0": {},
            "unused-1.0.0": {"features": {"leaked": []}},
        },
        triples = [linux, windows],
        root_features = {"app": ["fast"]},
        workspace_member_labels = {"codec": "@@//codec:codec_variant"},
    )

    app = dep_data["app"]
    asserts.equals(env, ["codec2", "fast", "testing"], app["crate_features"])
    asserts.equals(env, ["@@//codec:codec_variant", "@hub//codec-2.0.0"], app["deps"])
    asserts.equals(env, ["@hub//windows-only-1.0.0"], [dep for deps in app["deps_by_platform"].values() for dep in deps])
    asserts.equals(env, ["@hub//backend-1.0.0"], app["dev_deps"])
    asserts.equals(env, {"@@//codec:codec_variant": "codec", "@hub//codec-2.0.0": "codec2"}, app["aliases"])
    asserts.equals(env, ["fast"], by_crate["codec-2.0.0"].features_enabled[linux])

    # Neither the other member nor the dev dependencies of a dependency request features.
    asserts.equals(env, ["used"], dep_data["codec"]["crate_features"])
    asserts.equals(env, [], by_crate["unused-1.0.0"].features_enabled[linux])

    # The build script of a crate for Windows can run on Linux.
    asserts.equals(env, ["@hub//build-helper-1.0.0"], by_crate["windows-only-1.0.0"].build_deps[linux])
    return unittest.end(env)

root_features_test = unittest.make(_root_features_impl)

def _root_features_use_locked_versions_impl(ctx):
    env = unittest.begin(ctx)

    # Cargo.lock has schema only for the other member, and in a version that app cannot use.
    _, dep_data = _root_features_dep_data(
        members = [
            _member("app", [{"name": "schema", "req": "^2"}]),
            _member("other", [{"name": "schema", "req": "^1"}]),
        ],
        locked = {"app": [], "other": ["schema"]},
        packages = [{"name": "schema", "version": "1.0.0"}],
        facts = {"schema-1.0.0": {}},
        triples = ["x86_64-unknown-linux-gnu"],
        root_features = {"app": []},
    )
    asserts.equals(env, [], dep_data["app"]["deps"])
    asserts.equals(env, ["@hub//schema-1.0.0"], dep_data["other"]["deps"])
    return unittest.end(env)

root_features_use_locked_versions_test = unittest.make(_root_features_use_locked_versions_impl)

def _root_features_path_dependency_impl(ctx):
    env = unittest.begin(ctx)

    # The path names one package. Its requirement is `*`, which does not match a prerelease, and no
    # requirement can tell versions apart that differ only in their build metadata.
    label = "@@//codec:codec_variant"
    for name, member_version, packages, locked, expected in [
        ("prerelease", "2.0.0-beta.1", [("2.0.0-beta.2", {})], ["2.0.0-beta.1", "2.0.0-beta.2"], label),
        ("build metadata", "2.0.0-beta.2+local", [("2.0.0-beta.2", {})], ["2.0.0-beta.2", "2.0.0-beta.2+local"], label),
        ("not a member, older", None, [("1.8.0", {"manifest_path": "/ws/codec/Cargo.toml"}), ("2.3.0", {})], ["1.8.0", "2.3.0"], "@hub//codec-1.8.0"),
        ("not a member, newer", None, [("1.8.0", {}), ("2.3.0", {"manifest_path": "/ws/codec/Cargo.toml"})], ["1.8.0", "2.3.0"], "@hub//codec-2.3.0"),
        # Cargo.lock does not have this dependency. The label is that of the package itself, not of another version.
        ("outdated Cargo.lock", "3.0.0", [("1.0.0", {}), ("2.0.0", {})], ["1.0.0", "2.0.0"], "//codec"),
        ("outdated Cargo.lock, one version", "3.0.0", [("1.0.0", {})], ["1.0.0"], "//codec"),
    ]:
        _, dep_data = _root_features_dep_data(
            members = [
                _member("app", [
                    {"name": "codec", "req": "*", "path": "/ws/codec"},
                    {"name": "codec", "rename": "codec2", "req": ">=1.0.0-0", "optional": True},
                ]),
            ] + ([_member("codec", [], version = member_version)] if member_version else []),
            locked = {"app": ["codec " + version for version in locked]},
            packages = [{"name": "codec", "version": version} | package for version, package in packages],
            facts = {"codec-" + version: {} for version, _ in packages},
            triples = ["x86_64-unknown-linux-gnu"],
            root_features = {"app": []},
            workspace_member_labels = {"codec": label} if member_version else {},
        )
        asserts.equals(env, [expected], dep_data["app"]["deps"], name)
    return unittest.end(env)

root_features_path_dependency_test = unittest.make(_root_features_path_dependency_impl)

def _root_features_platforms_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    windows = "x86_64-pc-windows-msvc"
    build = {"kind": "build"}
    unix = {"target": "cfg(unix)"}
    win = {"target": "cfg(windows)"}

    def dep(name, *args, features = [], default = False):
        result = {"name": name, "req": "*", "path": "/ws/" + name, "features": features, "uses_default_features": default}
        for arg in args:
            result = result | arg
        return result

    layout = {"wide": ["layout-codegen/wide"]}
    bindings = _member("bindings", [dep("linkage", build)], {"runtime": ["linkage/runtime"], "static": ["linkage/static"]})
    linkage = _member("linkage", [], {"runtime": [], "static": []})
    helper = _member("helper", [], {"default": []}, kind = "proc-macro")
    num = _member("num", [], {"std": []})

    # Listed are the features of a crate on Linux and on Windows.
    for name, members, roots, crate, expected in [
        # A Linux build uses none of these build tools, but a build for Windows uses them on Linux.
        ("proc macro", [_member("app", [dep("helper", win, default = True)]), helper], {"app": []}, "helper", (["default"], ["default"])),
        ("proc macro for tests", [
            _member("derive", [dep("helper", win, {"kind": "dev"})], {"verify": ["helper/default"]}, kind = "proc-macro"),
            helper,
        ], {"derive": ["verify"]}, "helper", (["default"], ["default"])),
        ("proc macro of a binary", [
            _member("derive", [dep("helper", win, default = True)], kind = "proc-macro"),
            helper,
        ], {"derive": []}, "helper", (["default"], ["default"])),
        ("build tool of a crate for Windows", [
            _member("app", [dep("engine", win, features = ["emit"])]),
            _member("engine", [dep("helper", build)], {"emit": ["helper/default"]}),
            helper,
        ], {"app": []}, "helper", (["default"], ["default"])),
        # Linux builds use these crates, so requests on Windows must not change them there.
        ("default features", [
            _member("app", [dep("firmware", win, features = ["hosted"])]),
            _member("firmware", [dep("helper")], {"hosted": ["helper/default"]}),
            helper,
        ], {"app": [], "firmware": []}, "helper", ([], ["default"])),
        ("build tool that only runs on Linux", [
            _member("app", [dep("num"), dep("codegen", build, unix)]),
            _member("codegen", [dep("preview", win)]),
            _member("preview", [dep("num", features = ["std"])]),
            num,
        ], {"app": []}, "num", ([], [])),
        ("build dependencies", [
            _member("app", [dep("bindings", build, unix, features = ["runtime"]), dep("bindings", build, win, features = ["static"])]),
            bindings,
            linkage,
        ], {"app": []}, "linkage", (["runtime"], ["static"])),
        ("dependencies", [
            _member("app", [dep("bindings", unix, features = ["runtime"]), dep("bindings", win, features = ["static"])]),
            bindings,
            linkage,
        ], {"app": []}, "linkage", (["runtime"], ["static"])),
        ("build dependency of another root", [
            _member("reader", [dep("layout", unix)]),
            _member("icons", [dep("layout", build, win, features = ["wide"])]),
            _member("layout", [dep("layout-codegen", build)], layout),
            _member("layout-codegen", [], {"wide": []}),
        ], {"reader": [], "icons": []}, "layout-codegen", ([], ["wide"])),
        ("dependency of an unused crate", [
            _member("app", [dep("layout"), dep("panel", unix)]),
            _member("panel", [dep("layout", win, features = ["wide"])]),
            _member("layout", [dep("layout-codegen")], layout),
            _member("layout-codegen", [], {"wide": []}, kind = "proc-macro"),
        ], {"app": []}, "layout-codegen", ([], [])),
        # The macro has the renamed dependency only on Windows, where only the build for Linux uses it.
        ("renamed dependency of a proc macro", [
            _member("app", [dep("derive", unix, features = ["dialogs"])]),
            _member("derive", [dep("num", win, {"rename": "dialogs", "optional": True}, features = ["std"])], {"dialogs": ["dep:dialogs"]}, kind = "proc-macro"),
            num,
        ], {"app": []}, "num", (["std"], ["std"])),
    ]:
        both, linux_only, windows_only = [
            _root_features_dep_data(
                members = json.decode(json.encode(members)),
                locked = {member["name"]: [dep["name"] for dep in member["dependencies"]] for member in members},
                packages = [],
                facts = {},
                triples = triples,
                root_features = roots,
                workspace_member_labels = {member["name"]: "@@//" + member["name"] for member in members},
            )[0]
            for triples in [[linux, windows], [linux], [windows]]
        ]
        features = both[crate + "-1.0.0"].features_enabled
        asserts.equals(env, expected, (features[linux], features[windows]), name)

        # Another platform does not change what a native build uses.
        for triple, alone in [(linux, linux_only), (windows, windows_only)]:
            for fq, resolution in alone.items():
                fields = ["features_enabled", "deps", "build_deps"]
                if any([getattr(resolution, field)[triple] for field in fields]):
                    for field in fields:
                        asserts.equals(env, getattr(resolution, field)[triple], getattr(both[fq], field)[triple], name)
                    labels = resolution.deps[triple] + resolution.build_deps[triple]
                    names, alone_names = [{label: aliases.get(label) for label in labels} for aliases in [both[fq].aliases, resolution.aliases]]
                    asserts.equals(env, alone_names, names, name)
    return unittest.end(env)

root_features_platforms_test = unittest.make(_root_features_platforms_impl)

def _unlabeled_member_impl(ctx):
    env = unittest.begin(ctx)
    windows = "x86_64-pc-windows-msvc"

    # codegen only runs on Linux, so nothing may depend on sdk there, not even through an alias.
    for sdk, labels in [("@hub//sdk-1.0.0", {}), ("@@//sdk", {"sdk": "@@//sdk"})]:
        _, dep_data = _root_features_dep_data(
            members = [
                _member("app", [{"name": "codegen", "req": "*", "path": "/ws/codegen", "kind": "build", "target": "cfg(unix)"}]),
                _member("codegen", [{"name": "sdk", "req": "*", "path": "/ws/sdk", "target": "cfg(windows)"}]),
                _member("sdk", []),
            ],
            locked = {"app": ["codegen"], "codegen": ["sdk"]},
            packages = [],
            facts = {},
            triples = ["x86_64-unknown-linux-gnu", windows],
            root_features = {"app": []},
            workspace_member_labels = {"codegen": "@@//codegen"} | labels,
        )
        asserts.equals(env, [], dep_data["codegen"]["deps"])
        asserts.equals(env, {"@rules_rs//rs/platforms/config:" + windows: [sdk]}, dep_data["codegen"]["deps_by_platform"])
        asserts.equals(env, ([], {"@rules_rs//rs/platforms/config:" + windows: [(sdk, "sdk")]}), dep_data["codegen"]["aliases_by_kind"]["deps"])
    return unittest.end(env)

unlabeled_member_test = unittest.make(_unlabeled_member_impl)

def _patched_member_impl(ctx):
    env = unittest.begin(ctx)

    # `[patch.crates-io]` replaces the registry versions of codec with the member.
    by_crate, dep_data = _root_features_dep_data(
        members = [
            _member("codec", [
                {"name": "codec", "req": "^1", "kind": "dev", "features": ["test-support"], "uses_default_features": False},
                {"name": "helper", "req": "^1", "kind": "dev"},
            ], features = {"test-support": []}),
            _member("helper", []),
        ],
        locked = {"codec": ["codec", "helper"]},
        packages = [],
        facts = {},
        triples = ["x86_64-unknown-linux-gnu"],
        root_features = {"codec": []},
        workspace_member_labels = {"helper": "@@//helper"},
    )
    asserts.equals(env, ["test-support"], by_crate["codec-1.0.0"].features_enabled["x86_64-unknown-linux-gnu"])
    asserts.equals(env, ["@@//helper"], dep_data["codec"]["dev_deps"])
    asserts.equals(env, {"@@//helper": "helper"}, dep_data["codec"]["aliases"])
    return unittest.end(env)

patched_member_test = unittest.make(_patched_member_impl)

def _undeclared_default_feature_impl(ctx):
    env = unittest.begin(ctx)
    triple = "x86_64-unknown-linux-gnu"
    log = {"name": "default", "package": "log", "default_features": False}

    # The metadata of a crate can lack a `default` feature that Cargo enables, so the crate still gets it.
    for name, codec, requested, expected, deps, log_features in [
        # The index can be that of another registry, where the same version has no `default`.
        ("other registry", {"features": {"spi": []}}, ["spi"], ["default", "spi"], [], []),
        # cargo_toml_fact() ignores this spelling of `build-dependencies`, which Cargo accepts in edition 2018.
        ("build_dependencies", cargo_toml_fact({
            "package": {"name": "codec"},
            "target": {"cfg(windows)": {"build_dependencies": {"default": {"package": "log", "version": "1", "optional": True}}}},
        }), [], ["default"], [], []),
        ("placeholder crate", {"dependencies": [
            {"name": "default", "package": "rustc-std-workspace-core", "optional": True},
        ]}, [], ["default"], [], []),
        ("repeated dependency", {
            "dependencies": [log | {"optional": True}, log | {"target": "cfg(unix)"}],
            "features": {"backend": ["dep:default"], "structured": ["default?/kv"]},
        }, ["structured"], ["default", "structured"], ["//log-1"], ["kv"]),
        # Cargo.lock omits an optional dependency that nothing enables, even if a feature has its name.
        ("not in Cargo.lock", {"dependencies": [{"name": "tokio", "optional": True}]}, ["tokio"], ["default", "tokio"], [], []),
    ]:
        packages = [{"name": "codec", "version": "1"}, {"name": "consumer", "version": "1"}, {"name": "log", "version": "1"}]
        resolved = resolve_package_facts(packages, {
            "codec-1": codec,
            "consumer-1": {"dependencies": [{"name": "codec", "features": requested}]},
            "log-1": {},
        })
        resolve_cargo_workspace_members(
            None,
            cargo_metadata = {"packages": []},
            packages = packages,
            workspace_members = [],
            package_resolution = resolved,
            annotations = {},
            platforms = cargo_platforms([triple]),
            materialize_workspace_members = False,
        )
        codec, _, log_resolution = [package["feature_resolutions"] for package in packages]
        asserts.equals(env, expected, codec.features_enabled[triple], name)
        asserts.equals(env, deps, codec.deps[triple], name)
        asserts.equals(env, log_features, log_resolution.features_enabled[triple], name)
    return unittest.end(env)

undeclared_default_feature_test = unittest.make(_undeclared_default_feature_impl)

def _repeated_dependency_features_impl(ctx):
    env = unittest.begin(ctx)
    linux = "x86_64-unknown-linux-gnu"
    windows = "x86_64-pc-windows-msvc"
    codec = {"name": "codec", "default_features": False}
    other = codec | {"package": "other"}
    build = {"kind": "build"}
    optional = {"optional": True}
    unix = {"target": "cfg(unix)"}

    # Each crate declares dependencies called `codec`, and `default` is enabled. Listed are the features
    # of `codec`, `other` and the crate itself on Linux, and whether it uses `codec` and `other`.
    for name, dependencies, features, expected in [
        # Only the first one that matches the platform gets the feature, and the others are not enabled.
        ("build dependency for one platform", [codec, codec | build | optional | unix], {"default": ["codec/std"]}, (["std"], [], ["default"], ["codec"])),
        ("no_std library", [codec, codec | build | optional | {"features": ["std"]}], {"default": ["codec/alloc"]}, (["alloc"], [], ["default"], ["codec"])),
        ("unused library", [other, codec | unix], {"default": ["codec/trace"]}, ([], ["trace"], ["default"], ["codec", "other"])),
        ("host library", [other, codec | build], {"default": ["codec/trace"]}, ([], ["trace"], ["default"], ["codec", "other"])),
        ("unused optional library", [other, codec | optional | unix | {"features": ["trace"]}], {"default": ["codec/std"]}, ([], ["std"], ["default"], ["other"])),
        ("optional host library", [other, codec | build | optional | {"features": ["trace"]}], {"default": ["codec/std"]}, ([], ["std"], ["default"], ["other"])),
        # `codec/std` in a feature called `codec` also enables the optional dependency.
        ("optional second", [codec, codec | optional | unix | {"features": ["kv"]}], {"default": ["codec"], "codec": ["codec/std"], "hide": ["dep:codec"]}, (["kv", "std"], [], ["codec", "default"], ["codec"])),
        ("optional first", [codec | optional | unix | {"features": ["kv"]}, codec], {"default": ["codec"], "codec": ["codec/std"], "hide": ["dep:codec"]}, (["kv", "std"], [], ["codec", "default"], ["codec"])),
        ("weak, optional second", [codec, codec | optional | unix], {"default": ["codec"], "codec": ["codec?/std"], "hide": ["dep:codec"]}, (["std"], [], ["codec", "default"], ["codec"])),
        ("weak, optional first", [codec | optional | unix, codec], {"default": ["codec"], "codec": ["codec?/std"], "hide": ["dep:codec"]}, (["std"], [], ["codec", "default"], ["codec"])),
        # The order within a feature does not matter.
        ("weak before dep:", [other | optional, codec | build], {"default": ["codec?/trace", "dep:codec"]}, ([], ["trace"], ["default"], ["codec", "other"])),
        ("weak after dep:", [other | optional, codec | build], {"default": ["dep:codec", "codec?/trace"]}, ([], ["trace"], ["default"], ["codec", "other"])),
        # The resolver does not see the dev dependency that needs these features. They are only there
        # because it takes the feature `codec` for the optional dependency, which Cargo does not enable.
        ("required for tests", [codec | optional | {"default_features": True}, codec | {"kind": "dev"}], {"default": ["codec"], "codec": ["codec?/kv"], "hide": ["dep:codec"]}, (["default", "kv"], [], ["codec", "default"], ["codec"])),
    ]:
        packages = [{"name": "codec", "version": "1"}, {"name": "other", "version": "1"}, {"name": "consumer", "version": "1"}]
        resolved = resolve_package_facts(packages, {
            "codec-1": {"features": {"default": []}},
            "other-1": {},
            "consumer-1": {"dependencies": dependencies, "features": features},
        })
        resolve_cargo_workspace_members(
            None,
            cargo_metadata = {"packages": []},
            packages = packages,
            workspace_members = [],
            package_resolution = resolved,
            annotations = {"consumer": {"*": struct(crate_features = ["default"], crate_features_select = {})}},
            platforms = cargo_platforms([linux, windows]),
            materialize_workspace_members = False,
        )
        resolutions = [package["feature_resolutions"] for package in packages]
        consumer = resolutions[2]
        asserts.equals(env, expected, tuple([
            [feature for feature in resolution.features_enabled[linux] if not feature.startswith("dep:")]
            for resolution in resolutions
        ] + [sorted([dep.removeprefix("//").removesuffix("-1") for dep in depset(consumer.deps[linux] + consumer.build_deps[linux]).to_list()])]), name)
    return unittest.end(env)

repeated_dependency_features_test = unittest.make(_repeated_dependency_features_impl)

def cargo_workspace_graph_tests():
    return unittest.suite(
        "cargo_workspace_graph_tests",
        target_build_dependencies_test,
        platform_bits_test,
        late_optional_feature_test,
        negated_feature_cfg_order_test,
        cargo_toml_dependencies_handles_workspace_inheritance_test,
        cargo_toml_dependencies_normalizes_dependency_specs_test,
        resolve_handles_deep_dependency_chains_test,
        resolve_cargo_workspace_members_ignores_weak_features_for_unresolved_optional_deps_test,
        workspace_members_use_different_versions_for_same_name_test,
        locked_versions_test,
        resolve_package_facts_attaches_feature_resolutions_test,
        select_dependency_version_uses_package_name_test,
        select_dependency_version_uses_req_for_duplicate_versions_test,
        split_lockfile_packages_finds_local_package_paths_test,
        optional_dependency_features_test,
        dependency_names_test,
        undeclared_default_feature_test,
        repeated_dependency_features_test,
        root_features_test,
        root_features_use_locked_versions_test,
        root_features_path_dependency_test,
        root_features_platforms_test,
        unlabeled_member_test,
        patched_member_test,
    )

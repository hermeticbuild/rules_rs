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
    )

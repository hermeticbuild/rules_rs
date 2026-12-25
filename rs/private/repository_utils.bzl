load("@bazel_skylib//lib:paths.bzl", "paths")
load(":cargo_toml_utils.bzl", "cargo_toml_is_proc_macro")
load(":cargo_workspace_graph.bzl", "relative_to_workspace")
load(":select_utils.bzl", "compute_select", "platform_label")
load(":semver.bzl", "parse_full_version")

# Bazel 8 does not define attr.label_list_dict.
_label_list_dict = getattr(attr, "label_list_dict", attr.string_list_dict)

def spoke_repo_name(hub_name, name, version):
    return ("%s__%s-%s" % (hub_name, name, version)).replace("+", "-")

def _format_branches(branches):
    return """select({
        %s
    })""" % (
        ",\n        ".join(['"%s": %s' % branch for branch in branches])
    )

def render_select(non_platform_items, platform_items, use_legacy_rules_rust_platforms):
    non_platform_items = [str(item) for item in non_platform_items]
    platform_items = {
        platform: [str(item) for item in items]
        for platform, items in platform_items.items()
    }
    common_items, branches = compute_select(non_platform_items, platform_items)
    common_items = list(common_items)

    if not branches:
        return common_items, ""

    branches = [(platform_label(k, use_legacy_rules_rust_platforms), repr(v)) for k, v in branches.items()]
    branches.append(("//conditions:default", "[],"))

    return common_items, _format_branches(branches)

def render_rustc_flags(flags, flags_select, triples, use_legacy_rules_rust_platforms):
    if use_legacy_rules_rust_platforms:
        # Triples can share a label or its constraints there, so keep what has always been generated.
        return render_select(flags, flags_select, use_legacy_rules_rust_platforms)

    if not flags_select:
        return flags, ""

    # Their order matters, and a flag such as `-C` can occur several times, so a branch has the full
    # list of its platform. As in render_select(), platforms without a branch get the common flags.
    common, _ = compute_select([], flags_select)
    common = list(common)
    _, own_flags = compute_select(flags, flags_select)
    lists = [flags_select.get(triple, []) for triple in triples]
    if not own_flags and all([items == lists[0] for items in lists]):
        return flags + (lists[0] if lists else common), ""

    selected = {triple: flags_select[triple] for triple in own_flags}
    for triple in triples:
        # Mac Catalyst also matches the branch of macOS. It keeps using that one if it has no flags of its own.
        macos = triple.replace("-ios-macabi", "-darwin")
        if triple in own_flags or macos in own_flags:
            continue
        if any([flags_select.get(platform, []) != common for platform in [triple, macos]]):
            selected[triple] = flags_select.get(triple, [])

    branches = [(platform_label(triple, False), repr(items)) for triple, items in selected.items()]
    branches.append(("//conditions:default", repr(common) + ","))
    return flags, _format_branches(branches)

def render_select_build_script_env(platform_items, use_legacy_rules_rust_platforms):
    branches = [
        (platform_label(triple, use_legacy_rules_rust_platforms), items)
        for triple, items in platform_items.items()
    ]

    if not branches:
        return ""

    branches.append(("//conditions:default", "{},"))

    return _format_branches(branches)

def _exclude_deps_from_features(features):
    return [f for f in features if not f.startswith("dep:")]

_INHERITABLE_PACKAGE_FIELDS = [
    "version",
    "edition",
    "authors",
    "description",
    "homepage",
    "repository",
    "license",
    "license-file",
    "rust-version",
    "readme",
]

_INHERITED_DIR = "_rules_rs_inherited"

def _inside_source(source, root):
    return paths.starts_with(str(source), str(root)) and (
        not source.exists or paths.starts_with(str(source.realpath), str(root.realpath))
    )

def inherit_workspace_package_fields(rctx, cargo_toml, workspace_cargo_toml, workspace_dir, package_dir, source_root = "."):
    """Resolve inherited metadata and copy workspace files into the member's Bazel package."""
    workspace_package = workspace_cargo_toml.get("workspace", {}).get("package", {})
    crate_package = dict(cargo_toml["package"])
    copies = {}
    for field in _INHERITABLE_PACKAGE_FIELDS:
        value = crate_package.get(field)
        if type(value) != "dict" or value.get("workspace") != True:
            continue

        if field == "readme":
            inherited = _package_readme(workspace_package, workspace_dir)
            if not inherited:
                fail("Missing workspace.package.readme")
        elif field in workspace_package:
            inherited = workspace_package[field]
        else:
            fail("Missing workspace.package." + field)

        if field not in ["license-file", "readme"]:
            crate_package[field] = inherited
            continue

        source = workspace_dir.get_child(inherited)
        root = rctx.path(source_root)
        if not _inside_source(source, root):
            fail("workspace.package.%s resolves outside the source checkout: %s" % (field, inherited))
        if field == "readme" and not source.exists:
            # Cargo exposes an explicitly named README even if it is missing.
            crate_package[field] = relative_to_workspace(source, package_dir)
            continue
        if not source.exists or source.is_dir:
            fail("workspace.package.%s must name a file: %s" % (field, inherited))

        dest = paths.join(_INHERITED_DIR, field)
        copies[dest] = source
        crate_package[field] = dest

    if copies:
        # readdir also detects dangling symlinks. Check before writing either file.
        if _INHERITED_DIR in [entry.basename.lower() for entry in package_dir.readdir()]:
            fail("%s already contains %s, which rules_rs reserves for inherited Cargo files" % (package_dir, _INHERITED_DIR))
        for dest, source in copies.items():
            rctx.template(package_dir.get_child(dest), source, executable = False)
    return dict(cargo_toml, package = crate_package)

def package_version(package):
    """Returns the `[package]` version of a decoded Cargo.toml, or Cargo's default `0.0.0`."""

    # https://doc.rust-lang.org/cargo/reference/manifest.html#the-version-field
    return package.get("version", "0.0.0")

def _package_readme(package, package_dir):
    readme = package.get("readme")
    if readme == True:
        readme = "README.md"
    elif readme == False:
        readme = ""
    elif readme == None:
        readme = ""
        for candidate in ["README.md", "README.txt", "README"]:
            path = package_dir.get_child(candidate)
            if path.exists and not path.is_dir:
                readme = candidate
                break
    return readme

def _metadata_license_file(rctx, package_dir, path):
    if path == None or (type(path) == "dict" and path.get("workspace") == True):
        return None
    if type(path) != "string" or not path or paths.is_absolute(path):
        fail("package.license-file must be a nonempty relative path")
    source = package_dir.get_child(path)
    local_root = getattr(rctx.attr, "path", "")
    if local_root:
        # Refetch when a previously missing license is created.
        local_source = rctx.path(local_root).get_child(path)
        rctx.watch(local_source)

        # A local repository symlinks the crate's children, but not its parent.
        if not paths.starts_with(str(source), str(package_dir)):
            source = local_source
    elif not _inside_source(source, rctx.path(".")):
        fail("package.license-file resolves outside the source checkout: " + path)
    if source.exists and source.is_dir:
        fail("package.license-file names a directory: " + path)

    # Inheritance already made this file addressable in the member's Bazel package.
    if path == _INHERITED_DIR + "/license-file" and not any([source.dirname.get_child(name).exists for name in ["BUILD", "BUILD.bazel"]]):
        return path

    # An explicit path can cross a Bazel package boundary.
    dest = "__rules_rs_cargo_license.txt"
    if dest != path:
        if dest in [entry.basename.lower() for entry in package_dir.readdir()]:
            fail("%s already contains %s, which rules_rs uses for license metadata" % (package_dir, dest))

        # If the file is missing, collecting its text reports the missing input.
        if source.exists:
            rctx.template(package_dir.get_child(dest), source, executable = False)
    return dest

def cargo_build_file_values(rctx, cargo_toml, gen_binaries, package_path = "", gen_build_script = None):
    package_dir = rctx.path(package_path or ".")
    package = cargo_toml["package"]
    if gen_build_script == None:
        gen_build_script = rctx.attr.gen_build_script

    name = package["name"]
    version = package_version(package)
    parsed_version = parse_full_version(version)
    license_expression = package.get("license", "")
    license_file = package.get("license-file")

    cargo_toml_env_vars = {
        "CARGO_PKG_VERSION": version,
        "CARGO_PKG_VERSION_MAJOR": str(parsed_version[0]),
        "CARGO_PKG_VERSION_MINOR": str(parsed_version[1]),
        "CARGO_PKG_VERSION_PATCH": str(parsed_version[2]),
        "CARGO_PKG_VERSION_PRE": parsed_version[3],
        "CARGO_PKG_NAME": name,
        "CARGO_PKG_AUTHORS": ":".join(package.get("authors", [])),
        "CARGO_PKG_DESCRIPTION": package.get("description", "").replace("\n", "\\"),
        "CARGO_PKG_HOMEPAGE": package.get("homepage", ""),
        "CARGO_PKG_REPOSITORY": package.get("repository", ""),
        "CARGO_PKG_LICENSE": license_expression,
        # Keep the table from `license-file.workspace = true` out of the environment.
        # Once callers resolve inherited paths, `package.get("license-file", "")` suffices.
        "CARGO_PKG_LICENSE_FILE": license_file if type(license_file) == "string" else "",
        "CARGO_PKG_RUST_VERSION": package.get("rust-version", ""),
        "CARGO_PKG_README": _package_readme(package, package_dir),
    }

    rctx.file(
        package_dir.get_child("cargo_toml_env_vars.env"),
        "\n".join(["%s=%s" % kv for kv in cargo_toml_env_vars.items()]),
    )

    bazel_metadata = package.get("metadata", {}).get("bazel", {})

    if gen_build_script == "off" or bazel_metadata.get("gen_build_script") == False:
        build_script = None
    else:
        # What does `gen_build_script="on"` do? Fail the build if we don't detect one?
        build_script = package.get("build")
        if build_script == True:
            build_script = "build.rs"
        elif build_script == False:
            build_script = None
        elif build_script:
            build_script = build_script.removeprefix("./")
        elif package_dir.get_child("build.rs").exists:
            build_script = "build.rs"

    lib = cargo_toml.get("lib", {})
    is_proc_macro = cargo_toml_is_proc_macro(cargo_toml)
    crate_root = (lib.get("path") or "src/lib.rs").removeprefix("./")
    has_lib = "lib" in cargo_toml or package_dir.get_child(crate_root).exists

    edition = package.get("edition", "2015")
    crate_name = lib.get("name")
    links = package.get("links")

    toml_bins = cargo_toml.get("bin", []) + [{"name": package["name"]}]

    binaries = {}
    for bin in toml_bins:
        bin_name = bin["name"]
        if bin_name not in gen_binaries or bin_name in binaries:
            continue

        bin_path = bin.get("path")
        if bin_path:
            binaries[bin_name] = bin_path.removeprefix("./")
            continue

        for candidate in ["src/bin/%s.rs" % bin_name, "src/bin/%s/main.rs" % bin_name, "src/main.rs"]:
            if package_dir.get_child(candidate).exists:
                binaries[bin_name] = candidate
                break

    return struct(
        bazel_metadata = bazel_metadata,
        values = {
            "binaries": repr(binaries),
            "build_script": repr(build_script),
            "crate_name": repr(crate_name),
            "crate_root": repr(crate_root),
            "edition": repr(edition),
            "has_lib": repr(has_lib),
            "is_proc_macro": repr(is_proc_macro),
            "links": repr(links),
            "license_expression": repr(license_expression if type(license_expression) == "string" else ""),
            "license_file": repr(_metadata_license_file(rctx, package_dir, package.get("license-file", package.get("license_file")))),
        },
    )

_RUST_CRATE_MACRO_CALL = """{indent}rust_crate(
{indent}    name = {name},
{indent}    crate_name = {crate_name},
{indent}    purl = {purl},
{indent}    license_expression = {license_expression},
{indent}    license_file = {license_file},
{indent}    version = {version},
{indent}    crate_visibility = {crate_visibility},
{indent}    aliases = {{
{indent}        {aliases}
{indent}    }},
{indent}    deps = [
{indent}        {deps}
{indent}    ]{extra_deps}{conditional_deps},
{indent}    link_deps = [
{indent}        {link_deps}
{indent}    ]{conditional_link_deps},
{indent}    data = [
{indent}        {data}
{indent}    ],
{extra_compile_data_attr}{compile_data_attr}{indent}    crate_features = {crate_features},
{indent}    triples = {triples},
{indent}    conditional_crate_features = {conditional_crate_features},
{indent}    crate_root = {crate_root},
{indent}    edition = {edition},
{rustc_env_attr}{indent}    rustc_flags = {rustc_flags}{conditional_rustc_flags},
{indent}    tags = {tags},
{disable_pipelining_attr}{indent}    target_compatible_with = RESOLVED_PLATFORMS + {target_compatible_with}{conditional_target_compatible_with},
{indent}    links = {links},
{indent}    build_script = {build_script},
{build_script_compile_data_attr}{indent}    build_script_data = {build_script_data}{conditional_build_script_data},
{indent}    build_deps = [
{indent}        {build_deps}
{indent}    ]{conditional_build_deps},
{indent}    build_script_env = {build_script_env}{conditional_build_script_env},
{indent}    build_script_env_files = {build_script_env_files},
{indent}    allow_build_script_to_detect_nonhermetic_paths = {allow_build_script_to_detect_nonhermetic_paths},
{indent}    build_script_toolchains = {build_script_toolchains},
{indent}    build_script_tools = {build_script_tools}{conditional_build_script_tools},
{indent}    build_script_tags = {build_script_tags},
{indent}    is_proc_macro = {is_proc_macro},
{indent}    has_lib = {has_lib},
{indent}    binaries = {binaries},
{indent}    use_legacy_rules_rust_platforms = {use_legacy_rules_rust_platforms},
{skip_deps_verification_attr}{indent})
"""

def render_rust_crate_call(attr, values, bazel_metadata = {}, extra_deps = "", indent = "", skip_deps_verification = False):
    # We keep conditional_crate_features unrendered here because it must be treated specially for build scripts.
    # See `rs/private/rust_crate.bzl` for details.
    crate_features, conditional_crate_features = compute_select(
        _exclude_deps_from_features(attr.crate_features),
        {platform: _exclude_deps_from_features(features) for platform, features in attr.crate_features_select.items()},
    )
    use_legacy_rules_rust_platforms = attr.use_legacy_rules_rust_platforms
    build_deps, conditional_build_deps = render_select(attr.build_script_deps, attr.build_script_deps_select, use_legacy_rules_rust_platforms)
    build_script_compile_data = [str(label) for label in getattr(attr, "build_script_compile_data", [])]
    build_script_data, conditional_build_script_data = render_select(attr.build_script_data, attr.build_script_data_select, use_legacy_rules_rust_platforms)
    build_script_tools, conditional_build_script_tools = render_select(attr.build_script_tools, attr.build_script_tools_select, use_legacy_rules_rust_platforms)
    rustc_flags, conditional_rustc_flags = render_rustc_flags(attr.rustc_flags, attr.rustc_flags_select, attr.crate_features_select, use_legacy_rules_rust_platforms)
    deps, conditional_deps = render_select(attr.deps + bazel_metadata.get("deps", []), attr.deps_select, use_legacy_rules_rust_platforms)
    link_deps, conditional_link_deps = render_select(getattr(attr, "link_deps", []), getattr(attr, "link_deps_select", {}), use_legacy_rules_rust_platforms)
    target_compatible_with, conditional_target_compatible_with = render_select(getattr(attr, "target_compatible_with", []), getattr(attr, "target_compatible_with_select", {}), use_legacy_rules_rust_platforms)
    build_script_env_files = getattr(attr, "build_script_env_files", []) + ["cargo_toml_env_vars.env"]

    conditional_build_script_env = render_select_build_script_env(attr.build_script_env_select, use_legacy_rules_rust_platforms)

    list_indent = ",\n%s        " % indent
    extra_deps = " + " + extra_deps if extra_deps else ""
    compile_data = [str(label) for label in getattr(attr, "compile_data", [])]
    extra_compile_data = getattr(attr, "extra_compile_data", [])
    extra_compile_data_attr = ""
    if extra_compile_data:
        extra_compile_data_attr = """{indent}    extra_compile_data = [
{indent}        {extra_compile_data}
{indent}    ],
""".format(
            indent = indent,
            extra_compile_data = list_indent.join(['"%s"' % d for d in extra_compile_data]),
        )
    cargo_manifest_env = {"CARGO_MANIFEST_PATH": "$(execpath :Cargo.toml)"}
    rustc_env = cargo_manifest_env | getattr(attr, "rustc_env", {})
    rustc_env_attr = "%s    rustc_env = %s,\n" % (indent, repr(rustc_env)) if rustc_env else ""
    skip_deps_verification_attr = "%s    skip_deps_verification = True,\n" % indent if skip_deps_verification else ""
    disable_pipelining_attr = "%s    disable_pipelining = True,\n" % indent if getattr(attr, "disable_pipelining", False) else ""

    return _RUST_CRATE_MACRO_CALL.format(
        crate_visibility = repr([str(label) for label in attr.crate_visibility]),
        indent = indent,
        name = values["name"],
        crate_name = values["crate_name"],
        purl = values["purl"],
        license_expression = values["license_expression"],
        license_file = values["license_file"],
        version = values["version"],
        aliases = list_indent.join(['"%s": "%s"' % kv for kv in attr.aliases.items()]),
        deps = list_indent.join(['"%s"' % d for d in sorted(deps)]),
        extra_deps = extra_deps,
        conditional_deps = " + " + conditional_deps if conditional_deps else "",
        link_deps = list_indent.join(['"%s"' % d for d in sorted(link_deps)]),
        conditional_link_deps = " + " + conditional_link_deps if conditional_link_deps else "",
        data = list_indent.join(['"%s"' % str(d) for d in attr.data]),
        compile_data_attr = "%s    crate_compile_data = %s,\n" % (indent, repr(compile_data)) if compile_data else "",
        extra_compile_data_attr = extra_compile_data_attr,
        crate_features = repr(sorted(crate_features)),
        triples = repr(attr.crate_features_select.keys()),
        conditional_crate_features = repr(conditional_crate_features),
        crate_root = values["crate_root"],
        edition = values["edition"],
        rustc_env_attr = rustc_env_attr,
        rustc_flags = repr(rustc_flags),
        conditional_rustc_flags = " + " + conditional_rustc_flags if conditional_rustc_flags else "",
        tags = repr(attr.crate_tags),
        disable_pipelining_attr = disable_pipelining_attr,
        target_compatible_with = repr(sorted(target_compatible_with)),
        conditional_target_compatible_with = " + " + conditional_target_compatible_with if conditional_target_compatible_with else "",
        links = values["links"],
        build_script = values["build_script"],
        build_script_compile_data_attr = "%s    build_script_compile_data = %s,\n" % (indent, repr(build_script_compile_data)) if build_script_compile_data else "",
        build_script_data = repr(build_script_data),
        conditional_build_script_data = " + " + conditional_build_script_data if conditional_build_script_data else "",
        build_deps = list_indent.join(['"%s"' % d for d in sorted(build_deps)]),
        conditional_build_deps = " + " + conditional_build_deps if conditional_build_deps else "",
        build_script_env = repr(cargo_manifest_env | attr.build_script_env),
        conditional_build_script_env = " | " + conditional_build_script_env if conditional_build_script_env else "",
        build_script_env_files = repr([str(f) for f in build_script_env_files]),
        allow_build_script_to_detect_nonhermetic_paths = repr(attr.allow_build_script_to_detect_nonhermetic_paths),
        build_script_toolchains = repr([str(t) for t in attr.build_script_toolchains]),
        build_script_tools = repr(build_script_tools),
        conditional_build_script_tools = " + " + conditional_build_script_tools if conditional_build_script_tools else "",
        build_script_tags = repr(attr.build_script_tags),
        is_proc_macro = values["is_proc_macro"],
        has_lib = values["has_lib"],
        binaries = values["binaries"],
        use_legacy_rules_rust_platforms = use_legacy_rules_rust_platforms,
        skip_deps_verification_attr = skip_deps_verification_attr,
    )

def render_build_file_content(rctx, attr, values, bazel_metadata = {}):
    additive_build_file_content = ""
    if attr.additive_build_file:
        additive_build_file_content += rctx.read(attr.additive_build_file)
    additive_build_file_content += attr.additive_build_file_content
    additive_build_file_content += bazel_metadata.get("additive_build_file_content", "")

    return """\
load("@rules_rs//rs/private:rust_crate.bzl", "rust_crate")
load("@rules_rs//rs:rust_binary.bzl", "rust_binary")
load("@{hub_name}//:platforms.bzl", "RESOLVED_PLATFORMS")

{rust_crate_call}""".format(
        hub_name = attr.hub_name,
        rust_crate_call = render_rust_crate_call(attr, values, bazel_metadata = bazel_metadata),
    ) + additive_build_file_content

rust_crate_attrs = {
    "crate_visibility": attr.label_list(default = ["//visibility:public"]),
    "hub_name": attr.string(),
    "gen_build_script": attr.string(),
    "build_script_deps": attr.label_list(),
    "build_script_deps_select": _label_list_dict(),
    "build_script_compile_data": attr.label_list(),
    "build_script_data": attr.label_list(),
    "build_script_data_select": _label_list_dict(),
    "build_script_env": attr.string_dict(),
    "build_script_env_select": attr.string_dict(),
    "build_script_env_files": attr.label_list(
        allow_files = True,
    ),
    "allow_build_script_to_detect_nonhermetic_paths": attr.bool(default = False),
    "build_script_toolchains": attr.label_list(),
    "build_script_tools": attr.label_list(),
    "build_script_tools_select": _label_list_dict(),
    "build_script_tags": attr.string_list(),
    "rustc_env": attr.string_dict(),
    "rustc_flags": attr.string_list(),
    "rustc_flags_select": attr.string_list_dict(),
    "crate_tags": attr.string_list(),
    "data": attr.label_list(),
    "disable_pipelining": attr.bool(),
    "compile_data": attr.label_list(),
    "deps": attr.label_list(),
    "deps_select": _label_list_dict(),
    "link_deps": attr.label_list(),
    "link_deps_select": _label_list_dict(),
    "target_compatible_with": attr.label_list(),
    "target_compatible_with_select": _label_list_dict(),
    "aliases": attr.string_dict(),
    "crate_features": attr.string_list(),
    "crate_features_select": attr.string_list_dict(),
    "use_legacy_rules_rust_platforms": attr.bool(),
}

common_attrs = rust_crate_attrs | {
    "additive_build_file": attr.label(),
    "additive_build_file_content": attr.string(),
    "gen_binaries": attr.string_list(),
} | {
    "strip_prefix": attr.string(
        default = "",
        doc = "A directory prefix to strip from the extracted files.",
    ),
    "patches": attr.label_list(
        default = [],
        doc =
            "A list of files that are to be applied as patches after " +
            "extracting the archive. By default, it uses the Bazel-native patch implementation " +
            "which doesn't support fuzz match and binary patch, but Bazel will fall back to use " +
            "patch command line tool if `patch_tool` attribute is specified or there are " +
            "arguments other than `-p` in `patch_args` attribute.",
    ),
    "patch_tool": attr.string(
        default = "",
        doc = "The patch(1) utility to use. If this is specified, Bazel will use the specified " +
              "patch tool instead of the Bazel-native patch implementation.",
    ),
    "patch_args": attr.string_list(
        default = [],
        doc =
            "The arguments given to the patch tool. Defaults to -p0 (see the `patch_strip` " +
            "attribute), however -p1 will usually be needed for patches generated by " +
            "git. If multiple -p arguments are specified, the last one will take effect." +
            "If arguments other than -p are specified, Bazel will fall back to use patch " +
            "command line tool instead of the Bazel-native patch implementation. When falling " +
            "back to patch command line tool and patch_tool attribute is not specified, " +
            "`patch` will be used.",
    ),
    "patch_strip": attr.int(
        default = 0,
        doc = "When set to `N`, this is equivalent to inserting `-pN` to the beginning of `patch_args`.",
    ),
    "patch_cmds": attr.string_list(
        default = [],
        doc = "Sequence of Bash commands to be applied on Linux/Macos after patches are applied.",
    ),
    "patch_cmds_win": attr.string_list(
        default = [],
        doc = "Sequence of Powershell commands to be applied on Windows after patches are " +
              "applied. If this attribute is not set, patch_cmds will be executed on Windows, " +
              "which requires Bash binary to exist.",
    ),
}

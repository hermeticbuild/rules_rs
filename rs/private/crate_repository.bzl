load("@bazel_tools//tools/build_defs/repo:cache.bzl", "get_default_canonical_id")
load("@bazel_tools//tools/build_defs/repo:utils.bzl", "get_auth", "patch")
load("@toml2json//toml:defs.bzl", "toml")
load(":cargo_credentials.bzl", "repository_registry_auth_headers")
load(":cargo_toml_utils.bzl", "is_removed_dependency", "removed_dependencies")
load(":registry_utils.bzl", "registry_download_url_from_template")
load(":repository_utils.bzl", "cargo_build_file_values", "common_attrs", "package_version", "render_build_file_content")

def _cargo_purl(package_name, version, qualifiers = {}):
    purl = "pkg:cargo/{}@{}".format(package_name, version)
    if qualifiers:
        purl += "?" + "&".join([
            "{}={}".format(key, qualifiers[key])
            for key in sorted(qualifiers)
        ])
    return purl

def _patched_cargo_toml(rctx):
    """Applies the patches and returns the manifest and the attributes without the dependencies the patches remove."""
    unpatched = toml.decode_file(rctx, "Cargo.toml") if rctx.attr.patches else None
    patch(rctx)
    cargo_toml = toml.decode_file(rctx, "Cargo.toml")
    removed = removed_dependencies(unpatched, cargo_toml) if unpatched else set()
    if not removed:
        return cargo_toml, rctx.attr

    values = {name: getattr(rctx.attr, name) for name in common_attrs}
    for name in ["deps_select", "build_script_deps_select"]:
        values[name] = {
            triple: [label for label in labels if not is_removed_dependency(label, removed)]
            for triple, labels in values[name].items()
        }
    values["aliases"] = {
        label: alias
        for label, alias in values["aliases"].items()
        if not is_removed_dependency(label, removed)
    }
    return cargo_toml, struct(**values)

def _generate_build_file(rctx, attrs, cargo_toml, purl_qualifiers = {}, package_path = ""):
    cargo = cargo_build_file_values(rctx, cargo_toml, rctx.attr.gen_binaries, package_path = package_path)
    package = cargo_toml["package"]
    version = package_version(package)
    values = dict(cargo.values)
    values.update({
        "name": repr(package["name"]),
        "purl": repr(_cargo_purl(package["name"], version, purl_qualifiers)),
        "version": repr(version),
    })
    return render_build_file_content(rctx, attrs, values, bazel_metadata = cargo.bazel_metadata)

def _crate_repository_impl(rctx):
    headers = repository_registry_auth_headers(rctx)
    crate_name = rctx.attr.crate_name
    version = rctx.attr.version
    sha256 = rctx.attr.checksum

    dl = rctx.read(rctx.attr.registry_config)

    url = registry_download_url_from_template(dl, crate_name, version, sha256)

    auth = {}
    if not headers:
        auth = get_auth(rctx, [url])

    rctx.download_and_extract(
        url,
        type = "tar.gz",
        canonical_id = get_default_canonical_id(rctx, urls = [url]),
        headers = headers,
        strip_prefix = "%s-%s" % (crate_name, version),
        sha256 = sha256,
        auth = auth,
    )

    cargo_toml, attrs = _patched_cargo_toml(rctx)

    rctx.file("BUILD.bazel", _generate_build_file(rctx, attrs, cargo_toml, purl_qualifiers = rctx.attr.sbom_extra_qualifiers))

    return rctx.repo_metadata(reproducible = True)

crate_repository = repository_rule(
    implementation = _crate_repository_impl,
    attrs = {
        "crate_name": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
        "cargo_config": attr.label(),
        "source": attr.string(),
        "use_home_cargo_credentials": attr.bool(),
        "checksum": attr.string(),
        "registry_config": attr.label(allow_single_file = True, mandatory = True),
        "sbom_extra_qualifiers": attr.string_dict(),
    } | common_attrs,
)

def _local_crate_repository_impl(rctx):
    if rctx.attr.strip_prefix:
        fail("strip_prefix not implemented")

    root = rctx.path(rctx.attr.path)
    if not root.exists:
        fail("crate path %s does not exist" % rctx.attr.path)

    for entry in root.readdir():
        rctx.symlink(entry, entry.basename)

    cargo_toml, attrs = _patched_cargo_toml(rctx)

    rctx.file("BUILD.bazel", _generate_build_file(rctx, attrs, cargo_toml))

    # Symlinks into the main workspace get replanted by Bazel >= 9.0.1 as
    # relative `..\_main\...` paths before reproducible repos enter the
    # contents cache. On Windows those paths dangle from the action
    # execroot (no `execroot/_main/external/_main`), so actions fail to
    # read the crate sources. Marking non-reproducible skips replanting
    # and keeps the original absolute symlinks, which resolve from both
    # views. See https://github.com/bazelbuild/bazel/issues/29515.
    return rctx.repo_metadata(reproducible = False)

local_crate_repository = repository_rule(
    implementation = _local_crate_repository_impl,
    attrs = {
        "path": attr.string(mandatory = True),
    } | common_attrs,
)

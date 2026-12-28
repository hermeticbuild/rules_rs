load("@bazel_tools//tools/build_defs/repo:git_worker.bzl", "git_repo")
load("@bazel_tools//tools/build_defs/repo:utils.bzl", "patch")
load("@toml2json//toml:defs.bzl", "toml")
load(":git_workspace_resources.bzl", "declare_workspace_resources", "workspace_resource_build_files")
load(":repository_utils.bzl", "cargo_build_file_values", "inherit_workspace_package_fields", "package_version", "spoke_repo_name")

def _render_label_list(labels):
    return ",\n        ".join(['"%s"' % label for label in sorted(labels)])

def render_crate_build_file(rctx, dest, additive_build_file_content, gen_binaries, workspace_cargo_toml, workspace_dir):
    package_path = rctx.path(dest).dirname
    cargo_toml_path = package_path.get_child("Cargo.toml")
    cargo_toml = toml.decode_file(rctx, cargo_toml_path)
    cargo_toml = inherit_workspace_package_fields(rctx, cargo_toml, workspace_cargo_toml, workspace_dir, package_path)
    package = cargo_toml["package"]

    cargo = cargo_build_file_values(
        rctx,
        cargo_toml,
        gen_binaries,
        gen_build_script = "on",
        package_path = package_path,
    )

    authored_build = package_path.get_child("BUILD.bazel")
    if not authored_build.exists:
        authored_build = package_path.get_child("BUILD")
    authored_content = rctx.read(authored_build) if authored_build.exists else ""

    rctx.file(dest, authored_content + "\n" + """\
load("@rules_rs//rs/private:rust_crate.bzl", "rust_crate")
load("@rules_rs//rs:rust_binary.bzl", "rust_binary")
load("{crate_bzl}", "crate")

crate(
    crate_name = {crate_name},
    crate_root = {crate_root},
    edition = {edition},
    links = {links},
    license_expression = {license_expression},
    license_file = {license_file},
    build_script = {build_script},
    is_proc_macro = {is_proc_macro},
    has_lib = {has_lib},
    binaries = {binaries},
    package_metadata_bazel_deps = [
        {package_metadata_bazel_deps}
    ],
)
{additive_build_file_content}{package_metadata_bazel_additive_build_file_content}""".format(
        crate_bzl = "@%s//:crate.bzl" % spoke_repo_name(rctx.attr.hub_name, package["name"], package_version(package)),
        crate_name = cargo.values["crate_name"],
        crate_root = cargo.values["crate_root"],
        edition = cargo.values["edition"],
        links = cargo.values["links"],
        license_expression = cargo.values["license_expression"],
        license_file = cargo.values["license_file"],
        build_script = cargo.values["build_script"],
        is_proc_macro = cargo.values["is_proc_macro"],
        has_lib = cargo.values["has_lib"],
        binaries = cargo.values["binaries"],
        package_metadata_bazel_deps = _render_label_list(cargo.bazel_metadata.get("deps", [])),
        additive_build_file_content = additive_build_file_content,
        package_metadata_bazel_additive_build_file_content = cargo.bazel_metadata.get("additive_build_file_content", ""),
    ))

def _git_cargo_workspace_repository_impl(rctx):
    # Resolve label inputs before cloning so a repository restart does not repeat Git work.
    additive_build_file_contents = {dest: rctx.read(source) for dest, source in rctx.attr.additive_build_files.items()}
    reason = None
    if rctx.attr.use_git:
        reason = "crate.annotation(use_git = True) requires a full Git checkout"
    elif not rctx.attr.archive_url:
        reason = "the remote is not on github.com"
    elif not rctx.attr.archive_integrity:
        reason = "GitHub archive download failed: " + rctx.attr.archive_url
    else:
        rctx.download_and_extract(
            url = rctx.attr.archive_url,
            integrity = rctx.attr.archive_integrity,
            type = "tar.gz",
            strip_components = 1,
        )
        if rctx.path(".gitmodules").exists:
            reason = "the GitHub archive does not contain submodule contents"

    if reason:
        if not rctx.attr.allow_git_cli:
            fail("%s at %s needs git: %s. `allow_git_cli` is false for the hub `%s`." % (
                rctx.attr.remote,
                rctx.attr.commit,
                reason,
                rctx.attr.hub_name,
            ))

        # git_repo deletes the directory, including any extracted archive, before checkout.
        git_repo(rctx, rctx.path("."))

    patch(rctx)
    rctx.delete(rctx.path(".git"))

    resource_build_files = workspace_resource_build_files(rctx.path("."), rctx.attr.build_files.keys())
    workspace_manifests = {}
    for dest, inline_content in rctx.attr.build_files.items():
        workspace_path = rctx.attr.workspace_cargo_tomls.get(dest, rctx.attr.workspace_cargo_toml)
        if workspace_path not in workspace_manifests:
            workspace_manifests[workspace_path] = toml.decode_file(rctx, workspace_path)
        content = additive_build_file_contents.get(dest, "") + inline_content
        render_crate_build_file(rctx, dest, content, rctx.attr.gen_binaries.get(dest, []), workspace_manifests[workspace_path], rctx.path(workspace_path).dirname)

    declare_workspace_resources(rctx, resource_build_files)

    return rctx.repo_metadata(reproducible = True)

git_cargo_workspace_repository = repository_rule(
    implementation = _git_cargo_workspace_repository_impl,
    attrs = {
        "allow_git_cli": attr.bool(default = True),
        "archive_integrity": attr.string(),
        "archive_url": attr.string(),
        "use_git": attr.bool(),
        "remote": attr.string(mandatory = True),
        "commit": attr.string(mandatory = True),
        "hub_name": attr.string(mandatory = True),
        "shallow_since": attr.string(),
        "init_submodules": attr.bool(default = True),
        "additive_build_files": attr.string_keyed_label_dict(
            doc = "Files to append to each generated BUILD file, keyed by its repository-relative path.",
        ),
        "build_files": attr.string_dict(mandatory = True),
        "gen_binaries": attr.string_list_dict(default = {}),
        "workspace_cargo_toml": attr.string(default = "Cargo.toml"),
        "workspace_cargo_tomls": attr.string_dict(
            doc = "Owning workspace manifests, keyed by destination BUILD file.",
        ),
        "patch_args": attr.string_list(default = []),
        "patches": attr.label_list(default = []),
        "patch_strip": attr.int(default = 0),
        "patch_tool": attr.string(default = ""),
        "recursive_init_submodules": attr.bool(default = True),
        "verbose": attr.bool(default = False),
    },
)

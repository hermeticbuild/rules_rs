"""Real Git workspace fixtures for package inheritance (issue #273)."""

load("//rs/private:git_cargo_workspace_repository.bzl", "git_cargo_workspace_repository")
load("//rs/private:git_crate_metadata_repository.bzl", "git_crate_metadata_repository")

# name, workspace directory, member directory, README declaration, README file.
_DEEP = "probe/crates/transports/transport_adapter/codegen/backends/windows/metadata/native_helpers"
_CASES = [
    ("implicit", "a", "a/crates/member", "", "README.txt"),
    ("boolean", "b", "b/member", "readme = true\n", "README.md"),
    ("named", "c", "c/member", 'readme = "docs/README.md"\n', "docs/README.md"),
    ("sibling", "workspace", "sibling", "", "README"),
    ("same", "same", "same", "", "README.md"),
    ("disabled", "disabled", "disabled/member", "readme = true\n", "README.md"),
    ("missing", "missing", "missing/member", 'readme = "docs/missing.md"\n', None),
    ("autoprobe", _DEEP, _DEEP + "/native_backend", "", "README.md"),
]

def _source_impl(rctx):
    # Assertions compare fixture bytes. Git for Windows may checkout text as CRLF.
    rctx.file(".gitattributes", "* text eol=lf\n")
    rctx.file("shared/layout-stamp.txt", "upstream-stamp\n")
    rctx.file("shared/BUILD.bazel", 'exports_files(["layout-stamp.txt"])\n')
    for name, workspace, member, readme, readme_file in _CASES:
        member_path = member.removeprefix(workspace + "/") if member.startswith(workspace + "/") else "." if member == workspace else "../" + member
        workspace_manifest = """[workspace]
members = [%r]
resolver = "2"
[workspace.package]
version = "1.2.3"
edition = "2021"
authors = [%r]
rust-version = "1.85"
license-file = "LICENSE"
%s""" % (member_path, name, readme)
        package_manifest = """[package]
name = "%s"
version.workspace = true
edition.workspace = true
authors.workspace = true
rust-version.workspace = true
license-file.workspace = true
%s
""" % (name, "readme = false" if name == "disabled" else "readme.workspace = true")
        if name == "disabled":
            # Missing unused fields must not cause fetch failures.
            package_manifest += """
categories.workspace = true
documentation.workspace = true
exclude.workspace = true
include.workspace = true
keywords.workspace = true
publish.workspace = true
"""
        if name == "sibling":
            package_manifest += 'workspace = "../workspace"\n'
        if member == workspace:
            rctx.file(workspace + "/Cargo.toml", workspace_manifest + package_manifest)
        else:
            rctx.file(workspace + "/Cargo.toml", workspace_manifest)
            rctx.file(member + "/Cargo.toml", package_manifest)
        if readme_file:
            rctx.file(workspace + "/" + readme_file, name + " readme\n")
        rctx.file(workspace + "/LICENSE", name + " license\n")
        rctx.file(member + "/_rules_rs_inherited_readme", "crate-owned input\n")
        if name == "autoprobe":
            rctx.template(member + "/build.rs", Label("//probe:git_build.rs"), executable = False)
            rctx.file(member + "/probe.c", "int probe(void) { return 37; }\n")
        else:
            rctx.template(member + "/build.rs", Label("//rs/private/package_inheritance_fixture:build.rs"), executable = False)
        rctx.template(member + "/src/lib.rs", Label("//rs/private/package_inheritance_fixture:lib.rs"), substitutions = {
            "README_CONTENT": 'include_str!(concat!("../", env!("CARGO_PKG_README")))' if readme_file and name != "disabled" else '""',
        }, executable = False)

    # rules_rs generates same/BUILD.bazel, but c/docs belongs to upstream.
    for build in ["same/BUILD.bazel", "c/docs/BUILD.bazel"]:
        rctx.file(build, 'load("@upstream_build_only//:defs.bzl", "upstream_targets")\nupstream_targets()\n')

    git = rctx.which("git")
    if not git:
        fail("The Git workspace inheritance fixture requires git")
    for arguments in [
        ["-c", "init.templateDir=", "init", "-q"],
        ["-c", "core.autocrlf=false", "add", "."],
        ["-c", "user.name=rules_rs fixture", "-c", "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false", "commit", "-qm", "fixture"],
    ]:
        result = rctx.execute([git] + arguments, environment = {
            "GIT_AUTHOR_DATE": "2000-01-01T00:00:00Z",
            "GIT_COMMITTER_DATE": "2000-01-01T00:00:00Z",
        })
        if result.return_code:
            fail(result.stderr)
    result = rctx.execute([git, "rev-parse", "HEAD"])
    if result.return_code:
        fail(result.stderr)
    rctx.file("commit", result.stdout)
    rctx.file("BUILD.bazel", 'exports_files(["commit"])\n')

inheritance_source = repository_rule(implementation = _source_impl)

def _hub_impl(rctx):
    rctx.file("platforms.bzl", "RESOLVED_PLATFORMS = []\n")
    rctx.file("BUILD.bazel", 'exports_files(["platforms.bzl"])\n')

_hub = repository_rule(implementation = _hub_impl)

def _fixtures_impl(mctx):
    commit_file = mctx.path(Label("@inheritance_source//:commit"))
    commit = mctx.read(commit_file).strip()
    _hub(name = "inheritance_hub")
    members = {}
    for name, workspace, member, _readme, _readme_file in _CASES:
        members[member + "/BUILD.bazel"] = workspace + "/Cargo.toml"
        git_crate_metadata_repository(
            name = "inheritance_hub__%s-1.2.3" % name,
            hub_name = "inheritance_hub",
            package_name = name,
            package_version = "1.2.3",
            build_script_data = [Label("//:selected_stamp")] if name == "autoprobe" else [],
            build_script_env = {"PROBE_STAMP": "$(execpath @//:selected_stamp)"} if name == "autoprobe" else {},
            purl = "pkg:cargo/%s@1.2.3" % name,
        )
    git_cargo_workspace_repository(
        name = "inheritance_checkout",
        remote = str(commit_file.dirname),
        commit = commit,
        hub_name = "inheritance_hub",
        build_files = {member: "" for member in members},
        workspace_cargo_tomls = members,
    )

fixtures = module_extension(implementation = _fixtures_impl)

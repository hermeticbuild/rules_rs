load("@bazel_tools//tools/build_defs/repo:utils.bzl", "get_auth")
load("@rules_rust//rust/platform:triple.bzl", _parse_triple = "triple")
load("@rules_rust//rust/platform:triple_mappings.bzl", "system_to_binary_ext", "system_to_dylib_ext")

DEFAULT_STATIC_RUST_URL_TEMPLATES = ["https://static.rust-lang.org/dist/{}.tar.xz"]
RUST_REDIST_RELEASE_URL_TEMPLATE = "https://github.com/hermeticbuild/rust-redist/releases/download/{}/"
_RUST_ARCHIVE_EXTENSIONS = (".tar.gz", ".tar.xz", ".tar.zst")

_rustc_lib_build_file_tmpl = """\
filegroup(
    name = "rustc_driver_lib",
    srcs = glob(
        [
            "bin/*{dylib_ext}",
            "lib/*{dylib_ext}*",
        ],
        allow_empty = True,
    ),
    visibility = ["//visibility:public"],
)

filegroup(
    name = "rustc_lib",
    srcs = [":rustc_driver_lib"] + glob(
        [
            "lib/rustlib/{target_triple}/codegen-backends/*{dylib_ext}",
            "lib/rustlib/{target_triple}/lib/*{dylib_ext}*",
            "lib/rustlib/{target_triple}/lib/*.rmeta",
        ],
        allow_empty = True,
    ),
    visibility = ["//visibility:public"],
)
"""

_rustc_lib_alias_tmpl = """\
alias(
    name = "rustc_lib",
    actual = "@@{repo_name}//:rustc_driver_lib",
    visibility = ["//visibility:public"],
)
"""

def check_version_valid(version, iso_date, param_prefix = ""):
    if not version and iso_date:
        fail("{param_prefix}iso_date must be paired with a {param_prefix}version".format(param_prefix = param_prefix))

    if version in ("beta", "nightly") and not iso_date:
        fail("{param_prefix}iso_date must be specified if version is 'beta' or 'nightly'".format(param_prefix = param_prefix))

def produce_tool_path(tool_name, version, target_triple = None):
    if not tool_name:
        fail("No tool name was provided")
    if not version:
        fail("No tool version was provided")

    platform_triple = target_triple.str if target_triple else None
    return "-".join([part for part in [tool_name, version, platform_triple] if part])

def produce_tool_suburl(tool_name, target_triple, version, iso_date = None):
    tool_path = produce_tool_path(tool_name, version, target_triple)
    if iso_date and version in ("beta", "nightly"):
        return iso_date + "/" + tool_path
    return tool_path

def rust_src_archive(version, iso_date):
    """Return the rust-src component used by rust-analyzer on every Rust version."""
    return struct(
        suburl = produce_tool_suburl("rust-src", None, version, iso_date),
        strip_prefix = "rust-src-{}/rust-src/lib/rustlib/src/rust".format(version),
    )

def rustc_src_archive(version, iso_date):
    """Return the archive and strip prefix for building Rust's standard library."""

    # rust-lang/rust#156196 added vendored dependencies to the rust-src component.
    if version == "nightly":
        vendored = iso_date >= "2026-05-19"
    elif version == "beta":
        vendored = iso_date >= "2026-05-26"
    else:
        core = version.partition("+")[0].partition("-")[0]
        vendored = tuple([int(part) for part in core.split(".")]) >= (1, 97, 0)

    if vendored:
        return rust_src_archive(version, iso_date)

    path = "rustc-{}-src".format(version)
    return struct(
        suburl = iso_date + "/" + path if version in ("beta", "nightly") else path,
        strip_prefix = path,
    )

def download_rust_src(rctx, archive, output):
    urls = [url.format(archive.suburl) for url in rctx.attr.urls]
    rctx.download_and_extract(
        urls,
        output = output,
        sha256 = rctx.attr.sha256,
        auth = get_auth(rctx, urls),
        strip_prefix = archive.strip_prefix,
    )

def includes_rust_analyzer_proc_macro_srv(version, iso_date):
    if version == "nightly":
        if iso_date == None:
            fail("iso_date must be specified if version is 'nightly'")
        return iso_date >= "2022-09-21"
    if version == "beta":
        return False

    version_core = version.partition("+")[0].partition("-")[0]
    version_parts = version_core.split(".")
    if len(version_parts) != 3:
        fail("Unexpected number of parts for semver value: {}".format(version))

    major, minor, _patch = [int(part) for part in version_parts]
    return major >= 1 and minor >= 64

def rustc_lib_build_file(target_triple):
    return _rustc_lib_build_file_tmpl.format(
        dylib_ext = system_to_dylib_ext(target_triple.system),
        target_triple = target_triple.str,
    )

def rust_redist_manifest_url(version):
    return RUST_REDIST_RELEASE_URL_TEMPLATE.format(version) + "manifest.json"

def rust_redist_url_templates(version):
    return [RUST_REDIST_RELEASE_URL_TEMPLATE.format(version) + "{}.tar.zst"]

def rust_archive_extension(urls):
    url = urls[0] if urls else ""
    if not url.endswith(_RUST_ARCHIVE_EXTENSIONS):
        return ""
    return url[url.rfind(".tar."):]

def rust_tool_archive(rctx, tool, dir, triple):
    tool_suburl = produce_tool_suburl(tool, triple, rctx.attr.version, rctx.attr.iso_date)
    urls = [url.format(tool_suburl) for url in rctx.attr.urls]
    tool_path = produce_tool_path(tool, rctx.attr.version, triple)
    return struct(
        auth = get_auth(rctx, urls),
        output = tool_suburl.replace("/", "_").replace(":", "_") + rust_archive_extension(urls),
        sha256 = rctx.attr.sha256,
        strip_prefix = "{}/{}".format(tool_path, dir),
        urls = urls,
    )

def download_and_extract(rctx, tool, dir, triple):
    archive = rust_tool_archive(rctx, tool, dir, triple)
    rctx.download_and_extract(
        archive.urls,
        sha256 = archive.sha256,
        auth = archive.auth,
        strip_prefix = archive.strip_prefix,
    )

def install_rust_preview(rctx, tool, build_file_template):
    """Install a preview tool and the rustc libraries it links against.

    Args:
      rctx: Repository context.
      tool: Rust distribution component name without the -preview suffix.
      build_file_template: BUILD file with binary_ext and rustc_lib placeholders.

    Returns:
      Repository metadata for the installed tool.
    """
    exec_triple = _parse_triple(rctx.attr.triple)
    rustc_root = rctx.path(rctx.attr.rustc_anchor).dirname
    download_and_extract(rctx, tool, tool + "-preview", exec_triple)
    link_rustc_libraries(rctx, rustc_root, exec_triple)
    rctx.file(
        "BUILD.bazel",
        build_file_template.format(
            binary_ext = system_to_binary_ext(exec_triple.system),
            rustc_lib = rustc_lib_alias(rctx.attr.rustc_anchor),
        ),
    )
    return rctx.repo_metadata(reproducible = True)

def rustc_lib_alias(rustc_anchor):
    """Returns a rustc_lib alias to the rustc repository that rustc_anchor belongs to."""
    return _rustc_lib_alias_tmpl.format(repo_name = rustc_anchor.repo_name)

def link_rustc_libraries(rctx, rustc_root, triple):
    """Links the rustc repository's libraries beside this repository's binaries."""
    lib = rctx.path("lib")
    if lib.exists:
        for entry in rustc_root.get_child("lib").readdir():
            if not lib.get_child(entry.basename).exists:
                rctx.symlink(entry, "lib/" + entry.basename)
    else:
        rctx.symlink(rustc_root.get_child("lib"), "lib")

    if triple.system == "windows":
        for entry in rustc_root.get_child("bin").readdir():
            if entry.basename.endswith(".dll") and not rctx.path("bin/" + entry.basename).exists:
                rctx.symlink(entry, "bin/" + entry.basename)

RUST_SRC_REPOSITORY_ATTR = {
    "version": attr.string(mandatory = True),
    "iso_date": attr.string(),
    "sha256": attr.string(mandatory = True),
    "urls": attr.string_list(default = DEFAULT_STATIC_RUST_URL_TEMPLATES),
}

RUST_REPOSITORY_COMMON_ATTR = RUST_SRC_REPOSITORY_ATTR | {
    "triple": attr.string(mandatory = True),
}

RUST_PREVIEW_REPOSITORY_ATTR = RUST_REPOSITORY_COMMON_ATTR | {
    "rustc_anchor": attr.label(
        doc = "A file in the root of the rustc repository whose libraries the tool loads.",
        mandatory = True,
    ),
}

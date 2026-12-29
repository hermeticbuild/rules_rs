"""Tests for Rust tool archive names, generated rustc_lib targets and preview tool repositories."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("@rules_rust//rust/platform:triple.bzl", "triple")
load(
    ":rust_repository_utils.bzl",
    "DEFAULT_STATIC_RUST_URL_TEMPLATES",
    "includes_rust_analyzer_proc_macro_srv",
    "install_rust_preview",
    "linked_rustc_lib_build_file",
    "produce_tool_path",
    "produce_tool_suburl",
    "rust_archive_extension",
    "rust_redist_manifest_url",
    "rust_redist_url_templates",
    "rust_src_archive",
    "rustc_lib_build_file",
    "rustc_src_archive",
)

def _rust_tool_archive_names_test_impl(ctx):
    env = unittest.begin(ctx)
    linux_triple = triple("x86_64-unknown-linux-gnu")

    asserts.equals(env, ["https://static.rust-lang.org/dist/{}.tar.xz"], DEFAULT_STATIC_RUST_URL_TEMPLATES)
    asserts.equals(env, "rustc-1.92.0-x86_64-unknown-linux-gnu", produce_tool_path("rustc", "1.92.0", linux_triple))
    asserts.equals(env, "rust-src-1.92.0", produce_tool_path("rust-src", "1.92.0"))
    asserts.equals(env, "rustc-1.92.0-x86_64-unknown-linux-gnu", produce_tool_suburl("rustc", linux_triple, "1.92.0", "2026-04-20"))
    asserts.equals(env, "2026-04-20/rustc-nightly-x86_64-unknown-linux-gnu", produce_tool_suburl("rustc", linux_triple, "nightly", "2026-04-20"))
    asserts.equals(env, "2026-04-20/rust-src-beta", produce_tool_suburl("rust-src", None, "beta", "2026-04-20"))

    # rust-analyzer uses rust-src even before the component included vendored crates.
    analyzer_src = rust_src_archive("nightly", "2026-05-18")
    asserts.equals(env, "2026-05-18/rust-src-nightly", analyzer_src.suburl)
    asserts.equals(env, "rust-src-nightly/rust-src/lib/rustlib/src/rust", analyzer_src.strip_prefix)

    for version, date, basename, component in [
        ("1.96.1", None, "rustc-1.96.1-src", False),
        ("1.97.0", None, "rust-src-1.97.0", True),
        ("nightly", "2026-05-18", "rustc-nightly-src", False),
        ("nightly", "2026-05-19", "rust-src-nightly", True),
        ("beta", "2026-05-22", "rustc-beta-src", False),
        ("beta", "2026-05-26", "rust-src-beta", True),
    ]:
        archive = rustc_src_archive(version, date)
        asserts.equals(env, date + "/" + basename if date else basename, archive.suburl)
        prefix = basename + "/rust-src/lib/rustlib/src/rust" if component else basename
        asserts.equals(env, prefix, archive.strip_prefix)

    return unittest.end(env)

def _rust_archive_urls_test_impl(ctx):
    env = unittest.begin(ctx)

    asserts.equals(
        env,
        "https://github.com/hermeticbuild/rust-redist/releases/download/1.97.1/manifest.json",
        rust_redist_manifest_url("1.97.1"),
    )
    asserts.equals(
        env,
        ["https://github.com/hermeticbuild/rust-redist/releases/download/1.97.1/{}.tar.zst"],
        rust_redist_url_templates("1.97.1"),
    )
    asserts.equals(env, ".tar.zst", rust_archive_extension(rust_redist_url_templates("1.97.1")))
    asserts.equals(env, ".tar.xz", rust_archive_extension(DEFAULT_STATIC_RUST_URL_TEMPLATES))
    asserts.equals(env, ".tar.gz", rust_archive_extension(["https://static.rust-lang.org/dist/{}.tar.gz"]))
    asserts.equals(env, ".tar.xz", rust_archive_extension(["https://example.com/old.tar.gz/{}.tar.xz"]))
    asserts.equals(env, "", rust_archive_extension(["https://example.com/{}.tar.bz2"]))
    asserts.equals(env, "", rust_archive_extension([]))

    return unittest.end(env)

def _rust_analyzer_proc_macro_srv_versions_test_impl(ctx):
    env = unittest.begin(ctx)

    asserts.false(env, includes_rust_analyzer_proc_macro_srv("1.63.0", None))
    asserts.true(env, includes_rust_analyzer_proc_macro_srv("1.64.0", None))
    asserts.true(env, includes_rust_analyzer_proc_macro_srv("1.92.0-alpha+build", None))
    asserts.false(env, includes_rust_analyzer_proc_macro_srv("beta", None))
    asserts.false(env, includes_rust_analyzer_proc_macro_srv("beta", "2026-04-20"))
    asserts.false(env, includes_rust_analyzer_proc_macro_srv("nightly", ""))
    asserts.false(env, includes_rust_analyzer_proc_macro_srv("nightly", "2022-09-20"))
    asserts.true(env, includes_rust_analyzer_proc_macro_srv("nightly", "2022-09-21"))
    asserts.true(env, includes_rust_analyzer_proc_macro_srv("nightly", "2022-09-22"))

    return unittest.end(env)

def _rustc_lib_build_file_test_impl(ctx):
    env = unittest.begin(ctx)
    linux_content = rustc_lib_build_file(triple("x86_64-unknown-linux-gnu"))
    windows_content = rustc_lib_build_file(triple("aarch64-pc-windows-msvc"))

    asserts.true(env, 'name = "rustc_lib"' in linux_content)
    asserts.true(env, '"lib/*.so*"' in linux_content)
    asserts.true(env, "lib/rustlib/x86_64-unknown-linux-gnu/codegen-backends/*.so" in linux_content)
    asserts.true(env, "lib/rustlib/aarch64-pc-windows-msvc/codegen-backends/*.dll" in windows_content)

    return unittest.end(env)

def _linked_rustc_lib_build_file_test_impl(ctx):
    env = unittest.begin(ctx)
    linux_content = linked_rustc_lib_build_file(triple("x86_64-unknown-linux-gnu"))
    windows_content = linked_rustc_lib_build_file(triple("aarch64-pc-windows-msvc"))

    asserts.true(env, 'name = "rustc_lib"' in linux_content)
    asserts.true(env, '"lib/*.so*"' in linux_content)
    asserts.true(env, '"bin/*.dll"' in windows_content)
    asserts.false(env, "lib/rustlib/" in linux_content)
    asserts.false(env, "@@" in linux_content)

    return unittest.end(env)

def _install_rust_preview_test_impl(ctx):
    env = unittest.begin(ctx)
    links = {}

    # Only what install_rust_preview calls when no lib/ or .netrc exists.
    rctx = struct(
        attr = struct(
            iso_date = "",
            rustc_anchor = "rustc/BUILD.bazel",
            sha256 = "",
            triple = "x86_64-unknown-linux-gnu",
            urls = DEFAULT_STATIC_RUST_URL_TEMPLATES,
            version = "1.92.0",
        ),
        download_and_extract = lambda *_args, **_kwargs: None,
        file = lambda *_args, **_kwargs: None,
        os = struct(environ = {}, name = "linux"),
        path = lambda path: struct(
            dirname = struct(get_child = lambda name: path.rpartition("/")[0] + "/" + name),
            exists = False,
        ),
        repo_metadata = lambda **kwargs: struct(**kwargs),
        symlink = lambda target, link: links.update([(link, target)]),
    )
    metadata = install_rust_preview(rctx, "rustfmt", "{binary_ext}{rustc_lib}")

    # The links point into one output base, so the repository contents cache
    # must not hand the repository to another one.
    asserts.equals(env, {"lib": "rustc/lib"}, links)
    asserts.false(env, metadata.reproducible)

    return unittest.end(env)

_rust_tool_archive_names_test = unittest.make(_rust_tool_archive_names_test_impl)
_rust_archive_urls_test = unittest.make(_rust_archive_urls_test_impl)
_rust_analyzer_proc_macro_srv_versions_test = unittest.make(_rust_analyzer_proc_macro_srv_versions_test_impl)
_rustc_lib_build_file_test = unittest.make(_rustc_lib_build_file_test_impl)
_linked_rustc_lib_build_file_test = unittest.make(_linked_rustc_lib_build_file_test_impl)
_install_rust_preview_test = unittest.make(_install_rust_preview_test_impl)

def rust_repository_utils_tests():
    return unittest.suite(
        "rust_repository_utils_tests",
        _rust_tool_archive_names_test,
        _rust_archive_urls_test,
        _rust_analyzer_proc_macro_srv_versions_test,
        _rustc_lib_build_file_test,
        _linked_rustc_lib_build_file_test,
        _install_rust_preview_test,
    )

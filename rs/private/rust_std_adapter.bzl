"""Adapts standard libraries to the compilers that rules_rs declares."""

load("@rules_cc//cc/common:cc_shared_library_hint_info.bzl", "CcSharedLibraryHintInfo")
load("@rules_rust//rust:rust_common.bzl", "rust_common")

_FIELDS = [
    "alloc_files",
    "between_alloc_and_core_files",
    "between_core_and_std_files",
    "core_files",
    "dot_a_files",
    "has_profiler_builtins",
    "memchr_files",
    "panic_files",
    "self_contained_files",
    "srcs",
    "std_dylib",
    "std_files",
    "std_rlibs",
    "sysroot_anchor",
    "test_files",
]

def rust_std_adapter(stdlib_info):
    """Creates a rule that converts a standard library from another copy of rules_rust.

    An extension re-exported from another module sees that module's rules_rust,
    and its standard library repositories use it. The compilers that rules_rs
    declares expect the provider of the rules_rust that rules_rs uses.

    Args:
      stdlib_info: The `StdLibInfo` provider of the other rules_rust.

    Returns:
      The rule, or None if both are the same copy.
    """
    if stdlib_info == rust_common.stdlib_info:
        return None

    def _impl(ctx):
        rust_std = ctx.attr.rust_std
        if rust_common.stdlib_info in rust_std:
            info = rust_std[rust_common.stdlib_info]
        else:
            other = rust_std[stdlib_info]
            info = rust_common.stdlib_info(**{field: getattr(other, field, None) for field in _FIELDS})
        return [
            # The toolchain creates native linker inputs owned by this target.
            CcSharedLibraryHintInfo(attributes = []),
            DefaultInfo(
                files = rust_std[DefaultInfo].files,
                runfiles = rust_std[DefaultInfo].default_runfiles,
            ),
            info,
        ]

    return rule(
        implementation = _impl,
        attrs = {
            "rust_std": attr.label(
                mandatory = True,
                providers = [[rust_common.stdlib_info], [stdlib_info]],
            ),
        },
        provides = [CcSharedLibraryHintInfo, rust_common.stdlib_info],
    )

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts", "unittest")
load(":all_crate_deps.bzl", "all_crate_deps", "crate_aliases", "merge_structured_dep_specs")

def _merge_structured_dep_specs_dedupes_and_promotes_impl(ctx):
    env = unittest.begin(ctx)

    specs = [
        (
            ["@repo//:shared", "@repo//:dup"],
            {
                "//cfg:unix": ["@repo//:linux_only", "@repo//:dup"],
                "//cfg:darwin": ["@repo//:darwin_only"],
            },
        ),
        (
            [],
            {
                "//cfg:unix": ["@repo//:everywhere"],
                "//cfg:darwin": ["@repo//:everywhere", "@repo//:darwin_only"],
                "//cfg:win": ["@repo//:everywhere"],
            },
        ),
    ]

    shared, per_platform = merge_structured_dep_specs(
        specs,
        ["//cfg:darwin", "//cfg:unix", "//cfg:win"],
        None,
    )

    asserts.equals(env, ["@repo//:dup", "@repo//:everywhere", "@repo//:shared"], shared)
    asserts.equals(env, {
        "//cfg:darwin": ["@repo//:darwin_only"],
        "//cfg:unix": ["@repo//:linux_only"],
    }, per_platform)

    return unittest.end(env)

def _merge_structured_dep_specs_applies_filter_prefix_impl(ctx):
    env = unittest.begin(ctx)

    shared, per_platform = merge_structured_dep_specs(
        [
            (
                ["@repo//:shared", "@other//:drop"],
                {
                    "//cfg:linux": ["@repo//:linux_only", "@other//:drop"],
                },
            ),
        ],
        ["//cfg:darwin", "//cfg:linux"],
        "@repo//:",
    )

    asserts.equals(env, ["@repo//:shared"], shared)
    asserts.equals(env, {"//cfg:linux": ["@repo//:linux_only"]}, per_platform)

    return unittest.end(env)

def _all_crate_deps_defaults_to_normal_impl(ctx):
    env = unittest.begin(ctx)

    got = all_crate_deps(
        {
            "deps": ["//:normal"],
            "deps_by_platform": {},
            "build_deps": ["//:build"],
            "build_deps_by_platform": {},
            "dev_deps": ["//:dev"],
            "dev_deps_by_platform": {},
        },
        platforms = ["//cfg:darwin", "//cfg:linux"],
    )

    asserts.equals(env, ["//:normal"], got)

    return unittest.end(env)

def _all_crate_deps_dedupes_across_selected_kinds_impl(ctx):
    env = unittest.begin(ctx)

    got = all_crate_deps(
        {
            "deps": [],
            "deps_by_platform": {
                "//cfg:linux": ["//:dep_a", "//:dep_b"],
            },
            "build_deps": [],
            "build_deps_by_platform": {},
            "dev_deps": ["//:dep_b"],
            "dev_deps_by_platform": {
                "//cfg:linux": ["//:dep_a", "//:dep_c"],
            },
        },
        platforms = ["//cfg:linux"],
        normal = True,
        normal_dev = True,
    )

    asserts.equals(env, ["//:dep_a", "//:dep_b", "//:dep_c"], got)

    return unittest.end(env)

def _crate_aliases_selects_kinds_impl(ctx):
    env = unittest.begin(ctx)
    linux = "//cfg:linux"
    dep_data = {
        "aliases": {"//:shared": "s"},
        "aliases_by_kind": {
            "build_deps": ([("//:build", "b"), ("//:shared", "s")], {}),
            "deps": ([("//:normal", "n")], {linux: [("//:shared", "s")]}),
            "dev_deps": ([("//:dev", "d")], {}),
        },
    }
    asserts.equals(env, dep_data["aliases"], crate_aliases(dep_data, [linux]))
    asserts.equals(env, {"//:normal": "n", "//:shared": "s"}, crate_aliases(dep_data, [linux], normal = True))
    asserts.equals(env, {"//:build": "b", "//:dev": "d", "//:shared": "s"}, crate_aliases(dep_data, [linux], normal_dev = True, build = True))

    # The shared alias must not be in the select() too.
    asserts.equals(
        env,
        {"//:build": "b", "//:normal": "n", "//:shared": "s"},
        crate_aliases(dep_data, [linux, "//cfg:windows"], normal = True, build = True),
    )
    asserts.equals(env, "select", type(crate_aliases(dep_data, [linux, "//cfg:windows"], normal = True)))
    return unittest.end(env)

crate_aliases_selects_kinds_test = unittest.make(_crate_aliases_selects_kinds_impl)
_HECK_DATA = {
    "aliases_by_kind": {
        "build_deps": ([], {}),
        "deps": ([], {"//cfg:linux": [("@hub//heck-0.4.1", "old")]}),
        "dev_deps": ([], {}),
    },
    "build_deps": ["@hub//heck-0.4.1"],
    "deps": ["@hub//heck-0.4.1", "@hub//heck-0.5.0-rc.1"],
}

def _repeated_name_impl(ctx):
    crate_aliases(_HECK_DATA, ctx.attr.platforms, normal = True)
    return []

_repeated_name = rule(
    implementation = _repeated_name_impl,
    attrs = {"platforms": attr.string_list()},
)

def _repeated_name_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "the dependencies heck-0.4.1 and heck-0.5.0-rc.1 would both be named heck")
    return analysistest.end(env)

_repeated_name_test = analysistest.make(_repeated_name_test_impl, expect_failure = True)

def _different_names_impl(ctx):
    env = unittest.begin(ctx)
    asserts.equals(env, {"@hub//heck-0.4.1": "old"}, crate_aliases(_HECK_DATA, ["//cfg:linux"], normal = True))
    asserts.equals(env, {}, crate_aliases(_HECK_DATA, ["//cfg:linux", "//cfg:windows"], build = True))
    return unittest.end(env)

different_names_test = unittest.make(_different_names_impl)
merge_structured_dep_specs_dedupes_and_promotes_test = unittest.make(_merge_structured_dep_specs_dedupes_and_promotes_impl)
merge_structured_dep_specs_applies_filter_prefix_test = unittest.make(_merge_structured_dep_specs_applies_filter_prefix_impl)
all_crate_deps_defaults_to_normal_test = unittest.make(_all_crate_deps_defaults_to_normal_impl)
all_crate_deps_dedupes_across_selected_kinds_test = unittest.make(_all_crate_deps_dedupes_across_selected_kinds_impl)

def all_crate_deps_tests():
    _repeated_name(
        name = "repeated_name",
        # Linux has different names.
        platforms = [
            "//cfg:linux",
            "//cfg:windows",
        ],
        tags = ["manual"],
    )
    _repeated_name_test(
        name = "repeated_name_test",
        target_under_test = ":repeated_name",
    )
    return unittest.suite(
        "all_crate_deps_tests",
        merge_structured_dep_specs_dedupes_and_promotes_test,
        merge_structured_dep_specs_applies_filter_prefix_test,
        all_crate_deps_defaults_to_normal_test,
        all_crate_deps_dedupes_across_selected_kinds_test,
        crate_aliases_selects_kinds_test,
        different_names_test,
    )

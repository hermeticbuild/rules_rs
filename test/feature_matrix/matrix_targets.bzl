"""Builds the workspace members with the features of one hub."""

load("@feature_matrix_roots//matrix-app:data.bzl", app_aliases = "aliases", app_all_crate_deps = "all_crate_deps", app_crate_data = "crate_data")
load("@feature_matrix_roots//matrix-helper:data.bzl", helper_crate_data = "crate_data")
load("@feature_matrix_roots//matrix-unused:data.bzl", unused_crate_data = "crate_data")
load("@rules_rs//rs:rust_library.bzl", "rust_library")
load("@rules_rs//rs:rust_test.bzl", "rust_test")

# FEATURE_VARIANTS has the same structure for each hub of a powerset.
ROOTS_PACKAGES = {
    "matrix-app": struct(
        aliases = app_aliases,
        all_crate_deps = app_all_crate_deps,
        crate_data = app_crate_data,
    ),
    "matrix-helper": struct(crate_data = helper_crate_data),
    "matrix-unused": struct(crate_data = unused_crate_data),
}

def _expect(what, actual, expected):
    if actual != expected:
        fail("Expected %s to be %r, got %r" % (what, expected, actual))

def _crate_features(crate_data):
    return crate_data["crate_features"] + select(
        crate_data["crate_features_by_platform"] | {"//conditions:default": []},
    )

def matrix_targets(name, packages, app_features):
    """Declares app_<name>, app_<name>_test and helper_<name>.

    Args:
      name: The name of the hub.
      packages: The functions of the data.bzl of each workspace member.
      app_features: The features that matrix-app must have.
    """
    app = packages["matrix-app"]
    helper = packages["matrix-helper"].crate_data()
    unused = packages["matrix-unused"].crate_data()

    _expect("features of matrix-app", app.crate_data()["crate_features"], app_features)
    _expect("features of matrix-helper", helper["crate_features"], ["forwarded"] if app_features else [])
    _expect("features of matrix-unused", unused["crate_features"], [])

    rust_library(
        name = "helper_" + name,
        srcs = ["helper/src/lib.rs"],
        crate_features = _crate_features(helper),
        crate_name = helper["crate_name"],
        edition = helper["edition"],
        tags = ["manual"],
    )
    rust_library(
        name = "app_" + name,
        srcs = ["app/src/lib.rs"],
        aliases = app.aliases(normal = True),
        crate_features = _crate_features(app.crate_data()),
        crate_name = app.crate_data()["crate_name"],
        edition = app.crate_data()["edition"],
        lint_config = app.crate_data()["lint_config"],
        deps = app.all_crate_deps(normal = True),
    )
    rust_test(
        name = "app_%s_test" % name,
        size = "small",
        aliases = app.aliases(normal_dev = True),
        crate = ":app_" + name,
        deps = app.all_crate_deps(normal_dev = True),
    )

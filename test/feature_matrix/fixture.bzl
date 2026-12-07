def matrix_targets(variants, rust_library, rust_clippy_test):
    targets = []
    for features, variant in variants.items():
        helper = variant.packages["matrix-helper"]()
        app = variant.packages["matrix-app"]()
        expected = ["forwarded"] if features else []
        if helper["crate_features"] != expected:
            fail("Expected helper features %r for variant %r, got %r" % (expected, features, helper["crate_features"]))
        if bool(app["deps"]) != bool(features):
            fail("Unexpected optional dependencies for %r: %r" % (features, app["deps"]))
        rust_library(
            name = "helper_" + variant.name,
            srcs = ["helper/src/lib.rs"],
            crate_features = helper["crate_features"],
            crate_name = helper["crate_name"],
            edition = helper["edition"],
        )
        if len(app["dev_deps"]) != 1 or helper["dev_deps"]:
            fail("Only the selected root should receive dev dependencies")
        name = "app_" + variant.name
        rust_library(
            name = name,
            srcs = ["app/src/lib.rs"],
            aliases = app["aliases"],
            crate_features = app["crate_features"],
            crate_name = app["crate_name"],
            deps = app["deps"] + app["dev_deps"],
            edition = app["edition"],
        )
        targets.append(":" + name)

    rust_clippy_test(name = "matrix_clippy_test", targets = targets)

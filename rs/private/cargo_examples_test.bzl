"""Tests for finding the Cargo examples of a package."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":cargo_examples.bzl", "example_patterns", "resolve_cargo_examples")

def _declared(src = None):
    return {"crate_types": ["rlib"], "edition": "2018", "required_features": ["extra"], "src": src}

def _discovered(src):
    return {"crate_types": ["bin"], "edition": "2024", "required_features": [], "src": src}

def _resolve_cargo_examples_impl(ctx):
    env = unittest.begin(ctx)
    for srcs, declared, autodiscover, expected in [
        ([], {}, True, {}),
        (
            ["examples/.hidden.rs", "examples/main.rs", "examples/nested/main.rs", "examples/one.rs"],
            {},
            True,
            {
                "main": _discovered("examples/main.rs"),
                "nested": _discovered("examples/nested/main.rs"),
                "one": _discovered("examples/one.rs"),
            },
        ),
        # A declared example without a path uses the file with its name.
        (
            ["examples/nested/main.rs", "examples/other.rs"],
            {"nested": _declared()},
            False,
            {"nested": _declared("examples/nested/main.rs")},
        ),
        # A file that a declared example uses under another name is not a second example.
        (
            ["examples/other.rs", "examples/util.rs"],
            {"other": _declared("elsewhere/demo.rs"), "support": _declared("examples/util.rs")},
            True,
            {"other": _declared("elsewhere/demo.rs"), "support": _declared("examples/util.rs")},
        ),
    ]:
        asserts.equals(env, expected, resolve_cargo_examples(
            srcs,
            autodiscover = autodiscover,
            declared = declared,
            edition = "2024",
        ))
    return unittest.end(env)

resolve_cargo_examples_test = unittest.make(_resolve_cargo_examples_impl)

def _example_patterns_impl(ctx):
    env = unittest.begin(ctx)
    declared = {"explicit": _declared("demos/run.rs"), "inferred": _declared()}
    asserts.equals(env, ["examples/*.rs", "examples/*/main.rs"], example_patterns(autodiscover = True, declared = declared))
    asserts.equals(env, ["examples/inferred.rs", "examples/inferred/main.rs"], example_patterns(autodiscover = False, declared = declared))
    return unittest.end(env)

example_patterns_test = unittest.make(_example_patterns_impl)

def cargo_examples_tests():
    return unittest.suite(
        "cargo_examples_tests",
        example_patterns_test,
        resolve_cargo_examples_test,
    )

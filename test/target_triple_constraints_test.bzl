"""Analyzes a Rust library for every supported target triple."""

load("@bazel_skylib//rules:build_test.bzl", "build_test")
load("@rules_rs//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES")
load("@rules_rust//rust:defs.bzl", "rust_library")

_DEFAULT_ALLOCATOR_LIBRARY = "@rules_rust//rust/settings:default_allocator_library"
_SOURCE_STDLIB_BUILDING = "@rules_rs//rs/private:source_stdlib_building"

def _target_triples_transition_impl(_settings, _attr):
    # Analyze every ALL_TARGET_TRIPLES entry to ensure all target triples are properly disambiguated.
    return {
        target_triple: {
            _DEFAULT_ALLOCATOR_LIBRARY: "@rules_rust//rust/private/cc:empty",
            _SOURCE_STDLIB_BUILDING: True,
            "//command_line_option:platforms": [str(Label("@rules_rs//rs/platforms:" + target_triple))],
        }
        for target_triple in ALL_TARGET_TRIPLES
    }

_target_triples_transition = transition(
    implementation = _target_triples_transition_impl,
    inputs = [],
    outputs = [
        _DEFAULT_ALLOCATOR_LIBRARY,
        _SOURCE_STDLIB_BUILDING,
        "//command_line_option:platforms",
    ],
)

_MatchingTriplesInfo = provider("The target triples whose config_setting matches.", fields = ["triples"])

_matching_triples = rule(
    implementation = lambda ctx: _MatchingTriplesInfo(triples = ctx.attr.triples),
    attrs = {"triples": attr.string_list()},
)

def _analyze_target_triples_impl(ctx):
    for target_triple, target in ctx.split_attr.matching_triples.items():
        triples = target[_MatchingTriplesInfo].triples
        if triples != [target_triple]:
            fail("The platform %s matches the config_settings of %s" % (target_triple, triples))

    marker = ctx.actions.declare_file(ctx.label.name + ".marker")
    ctx.actions.write(marker, "\n".join(sorted(ctx.split_attr.target.keys())))
    return [DefaultInfo(files = depset([marker]))]

_analyze_target_triples = rule(
    implementation = _analyze_target_triples_impl,
    attrs = {
        "matching_triples": attr.label(
            cfg = _target_triples_transition,
            mandatory = True,
            providers = [_MatchingTriplesInfo],
        ),
        "target": attr.label(
            cfg = _target_triples_transition,
            mandatory = True,
        ),
    },
)

def target_triple_constraints_test(name = "target_triple_constraints_test"):
    rust_library(
        name = "target_triple_constraints_rust_library",
        srcs = ["target_triple_constraints_test.rs"],
        # Analyze target-triple selection without compiling allocator libraries.
        allocator_libraries = "@rules_rust//ffi/rs:empty_allocator_libraries",
        crate_name = "target_triple_constraints_test",
        tags = ["manual"],
    )

    # A select() without a branch for the most specific triple would use that of any other match.
    triples = []
    for target_triple in ALL_TARGET_TRIPLES:
        triples = triples + select({
            "@rules_rs//rs/platforms/config:" + target_triple: [target_triple],
            "//conditions:default": [],
        })
    _matching_triples(
        name = "matching_target_triples",
        tags = ["manual"],
        triples = triples,
    )

    _analyze_target_triples(
        name = "analyze_target_triples_with_additional_constraints",
        matching_triples = ":matching_target_triples",
        target = ":target_triple_constraints_rust_library",
        tags = ["manual"],
    )

    build_test(
        name = name,
        targets = [":analyze_target_triples_with_additional_constraints"],
    )

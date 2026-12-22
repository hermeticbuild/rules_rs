"""Re-exports rules_rs's extensions, as another module might."""

load("@rules_rs//rs:rules_rust.bzl", _rules_rust = "rules_rust")
load("@rules_rs//rs/toolchains:module_extension.bzl", _toolchains = "toolchains")

rules_rust = _rules_rust
toolchains = _toolchains

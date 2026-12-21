"""Re-exports rules_rs's extensions, as another module might."""

load("@rules_rs_by_another_name//rs:extensions.bzl", _crate = "crate")
load("@rules_rs_by_another_name//rs:rules_rust.bzl", _rules_rust = "rules_rust")
load("@rules_rs_by_another_name//rs/toolchains:module_extension.bzl", _toolchains = "toolchains")

crate = _crate
rules_rust = _rules_rust
toolchains = _toolchains

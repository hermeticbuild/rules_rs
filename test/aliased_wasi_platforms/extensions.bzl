"""Re-exports rules_rs's rules_rust extension, as another module might."""

load("@rules_rs//rs:rules_rust.bzl", _rules_rust = "rules_rust")

rules_rust = _rules_rust

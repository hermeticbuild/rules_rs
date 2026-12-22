"""Rules, providers, toolchain types and the standard library of this module's own copy of rules_rust."""

load("@rules_rust//rust:defs.bzl", "rust_common", _rust_binary = "rust_binary", _rust_library = "rust_library")

rust_binary = _rust_binary
rust_library = _rust_library

StdLibInfo = rust_common.stdlib_info
RUST_STDLIB = Label("@rust_stdlib//:rust_std-x86_64-unknown-linux-gnu")

RUST_TOOLCHAIN_TYPE = Label("@rules_rust//rust:toolchain_type")
RUSTFMT_TOOLCHAIN_TYPE = Label("@rules_rust//rust/rustfmt:toolchain_type")

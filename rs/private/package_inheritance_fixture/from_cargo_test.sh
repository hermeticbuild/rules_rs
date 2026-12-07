#!/usr/bin/env bash
set -euo pipefail

fixture_repo=$(dirname "$(realpath "$1")")
cargo=$(realpath "$2")
rules_rs=$(cd "$(dirname "$(realpath "$0")")/../../.." && pwd)
mkdir "$TEST_TMPDIR/consumer"
cd "$TEST_TMPDIR/consumer"
output_base="$TEST_TMPDIR/output"
unset TEST_TMPDIR
ln -s "$fixture_repo" source
cp "$rules_rs/.bazelversion" .
touch BUILD.bazel lib.rs
cat > Cargo.toml <<TOML
[package]
name = "consumer"
version = "0.1.0"
edition = "2021"
[lib]
path = "lib.rs"
[dependencies]
implicit = { git = "file://$PWD/source" }
boolean = { git = "file://$PWD/source" }
TOML
CARGO_HOME="$PWD/cargo-home" "$cargo" generate-lockfile

cat > MODULE.bazel <<'MODULE'
bazel_dep(name = "rules_rs", version = "0.0.0")
crate = use_extension("@rules_rs//rs:extensions.bzl", "crate", isolate = True)
crate.from_cargo(
    name = "crates",
    cargo_toml = "//:Cargo.toml",
    cargo_lock = "//:Cargo.lock",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = ["x86_64-unknown-linux-gnu"],
)
crate.annotation(crate = "implicit", workspace_cargo_toml = "a/Cargo.toml")
crate.annotation(crate = "boolean", workspace_cargo_toml = "b/Cargo.toml")
use_repo(crate, "crates")
MODULE

# Each alias should reach the member in its own workspace in the same checkout.
targets=$(bazel --batch --ignore_all_rc_files --output_base="$output_base" query \
    --override_module="rules_rs=$rules_rs" --experimental_isolated_extension_usages \
    'labels(actual, set(@crates//implicit-1.2.3 @crates//boolean-1.2.3))')
checkout=${targets%%//*}
grep -Fx "$checkout//a/crates/member:implicit" <<< "$targets"
grep -Fx "$checkout//b/member:boolean" <<< "$targets"

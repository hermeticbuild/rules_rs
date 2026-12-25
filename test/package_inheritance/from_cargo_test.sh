#!/usr/bin/env bash
set -euo pipefail

package=$(dirname "$(realpath "$0")")
rules_rs=$(cd "$package/../.." && pwd)
cargo=$(realpath "$1")
host=$("$cargo" -vV | sed -n 's/^host: //p')
cd "$TEST_TMPDIR"
unset TEST_TMPDIR

# Both Cargo workspaces must be discovered in one Git revision.
cp -R "$package/source" source
cp "$package/build.rs" source/alpha/member/
cp "$package/build.rs" source/bravo-member/
git -C source -c init.templateDir= init -q
git -C source add .
git -C source -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false commit -qm fixture
source_path=$(git -C source rev-parse --show-toplevel)
source_url="file:///${source_path#/}"

mkdir consumer
cd consumer
cp "$rules_rs/.bazelversion" "$package/inheritance_test.rs" ../source/alpha/LICENSE .
cp "$package/../license_metadata_test.bzl" "$package/../license_metadata_test.py" .
cat > Cargo.toml <<TOML
[package]
name = "consumer"
version = "0.1.0"
edition = "2021"
[lib]
path = "inheritance_test.rs"
[dependencies]
alpha = { git = "$source_url" }
bravo = { git = "$source_url" }
missing-license = { git = "$source_url" }
root-member = { git = "$source_url" }
TOML
CARGO_HOME="$PWD/cargo-home" "$cargo" generate-lockfile

cat > MODULE.bazel <<MODULE
bazel_dep(name = "rules_rs", version = "0.0.0")
bazel_dep(name = "bazel_skylib", version = "1.4.1")
bazel_dep(name = "package_metadata", version = "0.0.7")
bazel_dep(name = "rules_python", version = "1.6.3")
crate = use_extension("@rules_rs//rs:extensions.bzl", "crate", isolate = True)
crate.from_cargo(
    name = "crates",
    cargo_toml = "//:Cargo.toml",
    cargo_lock = "//:Cargo.lock",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = ["$host"],
)
crate.annotation(crate = "alpha", workspace_cargo_toml = "alpha/Cargo.toml")
crate.annotation(crate = "bravo", workspace_cargo_toml = "bravo/Cargo.toml")
crate.annotation(crate = "missing-license", workspace_cargo_toml = "alpha/Cargo.toml")
crate.annotation(crate = "root-member", workspace_cargo_toml = "root-member/Cargo.toml")
use_repo(crate, "crates")
MODULE
cat > BUILD.bazel <<'BUILD'
load("@rules_rs//rs:rust_test.bzl", "rust_test")
load(":license_metadata_test.bzl", "license_test")

rust_test(
    name = "inheritance_test",
    srcs = ["inheritance_test.rs"],
    edition = "2021",
    deps = ["@crates//alpha", "@crates//bravo", "@crates//missing-license"],
)

license_test(
    name = "inherited_license_metadata_test",
    expression = "NOASSERTION",
    original = "LICENSE",
    purl = "pkg:cargo/alpha@1.0.0",
    target = "@crates//alpha",
)

license_test(
    name = "missing_license_metadata_test",
    expression = "NOASSERTION",
    purl = "pkg:cargo/missing-license@1.0.0",
    target = "@crates//missing-license",
)
BUILD

run_bazel() {
    local command=$1
    shift
    bazel --batch --ignore_all_rc_files --output_base="$PWD/../output" "$command" \
        --override_module="rules_rs=$rules_rs" --experimental_isolated_extension_usages "$@"
}
bazel_test() {
    run_bazel test --test_output=errors "$@"
}
bazel_test //:inheritance_test //:inherited_license_metadata_test

if bazel_test //:missing_license_metadata_test >missing-license.log 2>&1; then
    echo "Collected a license file that does not exist" >&2
    exit 1
fi
if ! grep -E 'missing input file.*__rules_rs_cargo_license[.]txt' missing-license.log; then
    cat missing-license.log >&2
    exit 1
fi

# The metadata in MODULE.bazel.lock is relative to the previous manifest. Without the
# manifest in the key, as in older versions, it is ambiguous and must not be used.
sed -i.bak -e '/"missing-license"/s,alpha/Cargo.toml,alpha/missing-license/Cargo.toml,' \
    -e '/"root-member"/d' MODULE.bazel
sed -i.bak 's,_\[\\"root-member/Cargo.toml\\"\,\\"\\"\],,' MODULE.bazel.lock
grep -q '_root-member":' MODULE.bazel.lock
run_bazel build --nobuild @crates//missing-license @crates//root-member

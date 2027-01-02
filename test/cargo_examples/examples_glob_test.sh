#!/usr/bin/env bash
# Loads examples() of several packages, and changes the files between queries that use
# the same output base.
set -euo pipefail

package=$(dirname "$(realpath "$0")")
rules_rs=$(cd "$package/../.." && pwd)
tmp=$(mktemp -d)
bazel=(bazel --ignore_all_rc_files --output_base="$tmp/output")
trap '"${bazel[@]}" shutdown; rm -rf "$tmp"' EXIT
unset TEST_TMPDIR

mkdir -p "$tmp/workspace/"{app,explicit,missing}/{src,examples} "$tmp/workspace/other/app"
cd "$tmp/workspace"
cp "$rules_rs/.bazelversion" .
cat > MODULE.bazel <<'MODULE'
bazel_dep(name = "rules_rs", version = "0.0.0")
crate = use_extension("@rules_rs//rs:extensions.bzl", "crate", isolate = True)
crate.from_cargo(
    cargo_lock = "//:Cargo.lock",
    cargo_toml = "//:Cargo.toml",
    incompatible_no_root_alias_targets = True,
    incompatible_no_root_crate_data = True,
    platform_triples = ["x86_64-unknown-linux-gnu"],
)
use_repo(crate, "crates")
local_repository = use_repo_rule("@bazel_tools//tools/build_defs/repo:local.bzl", "local_repository")
local_repository(name = "other", path = "other")
MODULE
touch BUILD.bazel other/REPO.bazel {app,explicit,missing}/src/lib.rs
printf '[workspace]\nmembers = ["app", "explicit", "missing"]\nresolver = "3"\n' > Cargo.toml
echo 'version = 4' > Cargo.lock
for name in app explicit missing; do
    printf '\n[[package]]\nname = "%s"\nversion = "0.1.0"\n' "$name" >> Cargo.lock
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2024"\n' "$name" > "$name/Cargo.toml"
done
cat > app/BUILD.bazel <<'BUILD'
load("@crates//app:data.bzl", "all_crate_deps", "examples")

filegroup(
    name = "deps",
    srcs = all_crate_deps(),
)

[
    filegroup(
        name = "example_" + name,
        srcs = [example["src"]],
    )
    for name, example in examples().items()
]
BUILD

# The hub loads although this example has no source file.
printf '[[example]]\nname = "demo"\n' >> missing/Cargo.toml

# Cargo does not look into `examples` if there is nothing to find.
printf 'autoexamples = false\n[[example]]\nname = "run"\npath = "demos/run.rs"\n' >> explicit/Cargo.toml
mkdir explicit/demos
touch explicit/demos/run.rs
ln -s loop explicit/examples/loop
sed 's/@crates\/\/app:/@crates\/\/explicit:/' app/BUILD.bazel > explicit/BUILD.bazel

# The same package name in another repository.
echo 'load("@crates//app:data.bzl", _examples = "examples")
examples = _examples' > app_examples.bzl
echo 'load("@@//:app_examples.bzl", "examples")
examples()' > other/app/BUILD.bazel

query() {
    "${bazel[@]}" query --override_module="rules_rs=$rules_rs" \
        --experimental_isolated_extension_usages --repo_contents_cache="$tmp/repos" "$@"
}

expect_examples() {
    local actual
    actual=$(query "labels(srcs, filter(\"example_\", //${2:-app}:*))" | sort | tr '\n' ' ')
    if [[ "$actual" != "$1" ]]; then
        echo "Expected examples '$1', got '$actual'" >&2
        exit 1
    fi
}

expect_examples "//explicit:demos/run.rs " explicit

if query @other//app:all 2> "$tmp/error"; then
    echo "examples() accepted a caller in another repository" >&2
    exit 1
fi
grep -F 'Call examples() from the BUILD file of @@//app,' "$tmp/error"

mkdir app/examples/assets
expect_examples ""
rmdir app/examples/assets
expect_examples ""

# Cargo ignores the file `demo`, but finds an example in a directory with that name.
touch app/examples/demo
expect_examples ""
rm app/examples/demo
mkdir app/examples/demo
touch app/examples/demo/main.rs
expect_examples "//app:examples/demo/main.rs "

touch app/examples/other.rs
expect_examples "//app:examples/demo/main.rs //app:examples/other.rs "
rm -r app/examples
expect_examples ""

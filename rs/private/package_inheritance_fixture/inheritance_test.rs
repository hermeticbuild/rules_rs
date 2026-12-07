#![warn(rust_2018_idioms)]

// https://github.com/hermeticbuild/rules_rs/issues/273
#[test]
fn inherited_files_are_readable_across_package_boundaries() {
    assert_eq!(implicit::README, "implicit readme\n");
    assert_eq!(implicit::LICENSE, "implicit license");
    assert_eq!(implicit::AUTHORS, "implicit");
    assert_eq!(implicit::VERSION, "1.2.3");
    assert_eq!(implicit::RUST_VERSION, "1.85");
    assert_eq!(boolean::README, "boolean readme\n");
    assert_eq!(boolean::LICENSE, "boolean license");
    assert_eq!(named::LICENSE, "named license");
    assert_eq!(sibling::README, "sibling readme\n");
    assert_eq!(sibling::LICENSE, "sibling license");
    assert_eq!(same::README, "same readme\n");
    assert_eq!(same::LICENSE, "same license");
}

// https://github.com/hermeticbuild/rules_rs/pull/281#discussion_r4407344130
#[test]
fn explicit_false_disables_readme_discovery() {
    assert_eq!(disabled::README_PATH, "");
    assert_eq!(disabled::LICENSE, "disabled license");
}

#[test]
fn an_unread_missing_readme_keeps_its_declared_path() {
    assert_eq!(missing::README_PATH, "../docs/missing.md");
    assert_eq!(missing::README_IS_FILE, "false");
}

#[test]
fn inherited_paths_are_relative_to_the_crate() {
    assert_eq!(same::README_PATH, "README.md");
    assert_eq!(same::LICENSE_PATH, "LICENSE");
    assert_eq!(boolean::README_PATH, "../README.md");
    assert_eq!(implicit::LICENSE_PATH, "../../LICENSE");
    assert_eq!(sibling::README_PATH, "../workspace/README");
}

#[test]
fn inheritance_preserves_existing_crate_files() {
    assert_eq!(same::CRATE_INPUT, "crate-owned input\n");
}

#[test]
fn inherited_readme_from_an_upstream_bazel_package() {
    assert_eq!(named::README, "named readme\n");
    assert_eq!(named::README_IS_FILE, "true");
    assert!(!named::README_PATH.starts_with("../"));
    assert_eq!(named::CRATE_INPUT, "crate-owned input\n");
    assert_eq!(named::LICENSE_PATH, "../LICENSE");
}

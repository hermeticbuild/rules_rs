#[test]
fn each_member_inherits_its_own_workspace_description() {
    assert_eq!(alpha::DESCRIPTION, "Alpha workspace");
    assert_eq!(bravo::DESCRIPTION, "Bravo workspace");
}

#[test]
fn nested_member_reads_its_workspace_files() {
    assert_eq!(alpha::LICENSE, "Alpha license");
    assert_eq!(alpha::README.trim_end(), "Alpha readme");
}

#[test]
fn a_missing_explicit_license_keeps_its_declared_path() {
    assert_eq!(missing_license::LICENSE_PATH, "MISSING.txt");
}

#[test]
fn sibling_member_uses_its_own_workspace_and_preserves_its_files() {
    assert_eq!(bravo::LICENSE, "Bravo license");
    assert_eq!(bravo::CRATE_INPUT.trim_end(), "Crate-owned input");
    assert_eq!(bravo::README_PATH, "../bravo/missing.md");
    assert_eq!(bravo::README_IS_FILE, "false");
}

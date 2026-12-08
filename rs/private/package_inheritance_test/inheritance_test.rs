#[test]
fn each_member_inherits_its_own_workspace_description() {
    assert_eq!(alpha::DESCRIPTION, "Alpha workspace");
    assert_eq!(bravo::DESCRIPTION, "Bravo workspace");
}

#[test]
fn nested_member_reads_its_workspace_files() {
    assert_eq!(alpha::LICENSE_PATH, "../LICENSE");
    assert_eq!(alpha::LICENSE, "Alpha license");
    assert_eq!(alpha::README_PATH, "../README.txt");
    assert_eq!(alpha::README.trim_end(), "Alpha readme");
}

#[test]
fn sibling_member_uses_its_own_workspace_and_preserves_its_files() {
    assert_eq!(bravo::LICENSE, "Bravo license");
    assert_eq!(bravo::CRATE_INPUT.trim_end(), "Crate-owned input");
    assert_eq!(bravo::README_PATH, "../bravo/missing.md");
    assert_eq!(bravo::README_IS_FILE, "false");
}

#[test]
fn each_member_inherits_its_own_workspace_description() {
    assert_eq!(alpha::DESCRIPTION, "Alpha workspace");
    assert_eq!(bravo::DESCRIPTION, "Bravo workspace");
}

#[test]
fn path_dependency_inherits_from_its_own_workspace() {
    assert_eq!(member::source(), "workspace cfg-if");
    assert_eq!(member::VERSION, "1.2.3");
}

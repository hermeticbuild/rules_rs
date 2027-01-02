pub use patched_dep::dep_value;

pub fn crate_name() -> &'static str {
    module_path!()
}

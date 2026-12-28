include!(concat!(env!("OUT_DIR"), "/generated.rs"));

pub fn value_from_build_script() -> i32 {
    GENERATED_VALUE
}

use std::env;
use std::fs;
use std::path::Path;

fn main() {
    let out_dir = env::var("OUT_DIR").expect("OUT_DIR is set for build scripts");
    fs::write(
        Path::new(&out_dir).join("generated.rs"),
        "pub const GENERATED_VALUE: i32 = 40;\n",
    )
    .expect("write generated.rs");
}

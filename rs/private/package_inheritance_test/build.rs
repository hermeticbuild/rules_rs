use std::{env, fs, path::Path};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let license = fs::read_to_string(env::var("CARGO_PKG_LICENSE_FILE")?)?;
    println!("cargo:rustc-env=INHERITED_LICENSE={}", license.trim());
    let readme_exists = Path::new(&env::var("CARGO_PKG_README")?).is_file();
    println!("cargo:rustc-env=README_IS_FILE={readme_exists}");
    Ok(())
}

fn main() {
    if std::env::var_os("CARGO_FEATURE_NEW_NAME").is_some() {
        println!("cargo:rustc-env=NEW_INFO=new");
    }
    if std::env::var_os("CARGO_FEATURE_OLD_NAME").is_some() {
        println!("cargo:rustc-env=OLD_INFO=old");
    }
}

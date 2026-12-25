fn main() {
    #[cfg(feature = "emit")]
    println!("cargo:rustc-env=GENERATED={}", codegen::make());
}

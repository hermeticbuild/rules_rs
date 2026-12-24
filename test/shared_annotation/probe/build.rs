fn main() {
    println!("cargo::rustc-env=SHARED={}", std::env::var("SHARED").unwrap());
}

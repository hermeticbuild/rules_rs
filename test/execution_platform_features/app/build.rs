fn main() {
    // The feature `full` applies to this version of syn as well as the one for tests.
    println!("cargo:rustc-env=FILE_SIZE={}", std::mem::size_of::<syn::File>());
    println!("cargo:rustc-env=LINKAGE={}", linkage::MODE);
}

#[cfg(all(feature = "runtime", feature = "static"))]
compile_error!("the features are incompatible");

pub const MODE: &str = if cfg!(feature = "runtime") { "runtime" } else { "static" };

#[cfg(not(target_os = "macos"))]
pub use number_format::Buffer;
#[cfg(not(target_os = "macos"))]
pub use wire::encode;

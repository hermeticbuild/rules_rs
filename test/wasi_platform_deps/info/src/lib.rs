// These fail to compile when the build script has fewer features than the library.
#[cfg(feature = "new-name")]
pub const NEW_INFO: &str = env!("NEW_INFO");

#[cfg(feature = "old-name")]
pub const OLD_INFO: &str = env!("OLD_INFO");

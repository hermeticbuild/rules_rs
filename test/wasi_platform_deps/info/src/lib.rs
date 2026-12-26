// These fail to compile when the build script has fewer features than the library.
#[cfg(feature = "new-name")]
pub const NEW_INFO: &str = env!("NEW_INFO");

#[cfg(feature = "old-name")]
pub const OLD_INFO: &str = env!("OLD_INFO");

// The build script sees both features, so buffer must have the feature that they forward.
#[cfg(both_names)]
pub use buffer::Buffer;

// The annotation in MODULE.bazel sets these for both names of the plain Preview 1 target.
#[cfg(not(all(annotated_env, annotated_flag)))]
compile_error!("the annotation for the plain Preview 1 target is missing");

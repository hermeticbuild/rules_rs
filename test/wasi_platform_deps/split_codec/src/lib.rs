// Fails to compile when alloc does not enable the implicit feature of the optional dependency.
#[cfg(all(feature = "alloc", not(feature = "buffer")))]
compile_error!("the buffer feature is missing");

#[cfg(feature = "buffer")]
pub use buffer::Buffer;

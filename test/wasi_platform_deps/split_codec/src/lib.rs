// Fails to compile when split does not enable the implicit feature of the optional dependency.
#[cfg(all(feature = "split", not(feature = "buffer")))]
compile_error!("the buffer feature is missing");

#[cfg(feature = "buffer")]
pub use buffer::Split;

// Fails to compile when buffer does not get the forwarded feature.
#[cfg(all(feature = "alloc", feature = "buffer"))]
pub use buffer::Buffer;

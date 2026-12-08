#[cfg(feature = "leaked")]
compile_error!("unrelated workspace member affected the selected closure");

#[cfg(feature = "forwarded")]
pub fn forwarded() {}

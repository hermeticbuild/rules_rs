pub const VERSION: &str = env!("CARGO_PKG_VERSION");

cfg_if::cfg_if! {
    if #[cfg(any())] {
        pub fn source() -> &'static str { "unreachable" }
    } else {
        pub fn source() -> &'static str { "workspace cfg-if" }
    }
}

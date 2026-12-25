// `matrix-helper/forwarded` also enables the implicit feature, but only where the dependency exists.
#[cfg(feature = "matrix-helper")]
pub use matrix_helper::forwarded;

#[cfg(all(feature = "optional", unix, not(feature = "matrix-helper")))]
compile_error!("the feature that is specific to this platform is missing");

#[cfg(all(feature = "optional", unix))]
cfg_if::cfg_if! {
    if #[cfg(feature = "default")] {
        pub const VARIANT: &str = "default";
    } else {
        pub const VARIANT: &str = "optional";
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn dev_dependency() {
        assert_eq!(itoa::Buffer::new().format(1), "1");
    }
}

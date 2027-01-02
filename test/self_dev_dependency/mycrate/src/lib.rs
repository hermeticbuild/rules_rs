#[cfg(feature = "test-utils")]
pub fn test_helper() {}

pub fn value() -> u32 {
    1
}

#[cfg(test)]
mod tests {
    #[test]
    fn dev_dependency_uses_this_crate() {
        assert_eq!(mycrate_testing::value(), super::value());
    }
}

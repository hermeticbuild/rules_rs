pub fn consume() -> &'static str {
    renamed_dep::dep_value()
}

pub fn consume_library_name() -> &'static str {
    custom_name::crate_name()
}

#[cfg(test)]
mod tests {
    #[test]
    fn dependency_is_linked() {
        assert_eq!(super::consume(), "dep");
        assert_eq!(super::consume_library_name(), "custom_name");
        assert_eq!(custom_name::dep_value(), "dep");
    }
}

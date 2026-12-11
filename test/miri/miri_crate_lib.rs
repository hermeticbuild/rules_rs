miri_proc_macro::make_miri_value!();

fn private_value() -> i32 {
    miri_leaf::leaf_value() + 1
}

pub fn value() -> i32 {
    private_value() + 1
}

#[cfg(test)]
mod tests {
    #[test]
    fn reaches_private_items_and_deps() {
        assert_eq!(super::proc_macro_generated_value(), 7);
        assert_eq!(super::private_value(), 41);
        assert!(cfg!(miri));
    }
}

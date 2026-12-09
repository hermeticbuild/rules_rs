pub fn format_both(n: u64) -> (String, String) {
    (
        itoa::Buffer::new().format(n).to_owned(),
        itoa_1::Buffer::new().format(n).to_owned(),
    )
}

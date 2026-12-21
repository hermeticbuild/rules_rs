/// Formats a number with the WASI Preview 2 dependency.
pub fn format(n: u32) -> String {
    itoa::Buffer::new().format(n).to_owned()
}

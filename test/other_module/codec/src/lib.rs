pub fn encode(value: u16) -> [u8; 2] {
    value.to_be_bytes()
}

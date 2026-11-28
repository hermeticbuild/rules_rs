use dependency::Payload;

#[repr(C)]
pub struct Message {
    pub payload: Payload,
}

#[no_mangle]
pub extern "C" fn consume(message: *const Message) {
    let _ = message;
}

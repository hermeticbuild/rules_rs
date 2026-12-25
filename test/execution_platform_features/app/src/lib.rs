pub const FILE_SIZE: &str = env!("FILE_SIZE");
pub const LINKAGE: &str = env!("LINKAGE");

#[cfg(windows)]
pub const ANSWER: u32 = derive::answer!();

#[cfg(windows)]
pub use engine::GENERATED;

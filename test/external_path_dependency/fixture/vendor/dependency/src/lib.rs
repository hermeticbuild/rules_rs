#[cfg(target_env = "gnu")]
pub use gnu_runtime::gnu;

pub fn add(left: u32, right: u32) -> u32 {
    left + right
}

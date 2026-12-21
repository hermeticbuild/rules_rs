cfg_if::cfg_if! {
    if #[cfg(target_os = "linux")] {
        pub const OS: &str = "linux";
    } else {
        pub const OS: &str = "other";
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn selects_os() {
        assert_eq!(super::OS, if cfg!(target_os = "linux") { "linux" } else { "other" });
    }
}

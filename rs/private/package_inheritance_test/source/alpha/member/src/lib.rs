pub const DESCRIPTION: &str = env!("CARGO_PKG_DESCRIPTION");
pub const LICENSE_PATH: &str = env!("CARGO_PKG_LICENSE_FILE");
pub const LICENSE: &str = env!("INHERITED_LICENSE");
pub const README_PATH: &str = env!("CARGO_PKG_README");
pub const README: &str = include_str!(concat!("../", env!("CARGO_PKG_README")));

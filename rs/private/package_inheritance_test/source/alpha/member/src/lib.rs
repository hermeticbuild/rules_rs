pub const DESCRIPTION: &str = env!("CARGO_PKG_DESCRIPTION");
pub const LICENSE: &str = env!("INHERITED_LICENSE");
pub const README: &str = include_str!(concat!("../", env!("CARGO_PKG_README")));

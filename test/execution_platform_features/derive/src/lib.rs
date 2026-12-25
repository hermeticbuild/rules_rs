use proc_macro::TokenStream;
#[cfg(feature = "native-windows")]
use std::os::windows as _;

#[cfg(feature = "default")]
#[proc_macro]
pub fn answer(_: TokenStream) -> TokenStream {
    "42".parse().unwrap()
}

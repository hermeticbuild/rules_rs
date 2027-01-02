// rustc evaluates these cfgs itself, so an import fails to resolve when
// rules_rs selects dependencies for different cfg values.
#[cfg(target_os = "wasi")]
pub use helper::NAME as HELPER;

#[cfg(all(target_os = "wasi", target_env = ""))]
pub use empty_env::NAME as TARGET_ENV;

#[cfg(all(target_os = "wasi", target_env = "p1"))]
pub use p1_env::NAME as TARGET_ENV;

#[cfg(all(target_os = "wasi", target_env = "p2"))]
pub use p2_env::NAME as TARGET_ENV;

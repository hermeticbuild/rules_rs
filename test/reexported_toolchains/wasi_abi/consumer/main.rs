#[cfg(not(target_env = "p2"))]
use p1::ABI;
#[cfg(target_env = "p2")]
use p2::ABI;

fn main() {
    println!("{ABI}");
}

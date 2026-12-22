load("@rules_rust//rust/platform:triple.bzl", "triple")
load(
    "@rules_rust//rust/platform:triple_mappings.bzl",
    _triple_to_constraint_set = "triple_to_constraint_set",
)

# declare_platforms and the other helpers that use these constraint sets may
# run in any module's package, where string labels resolve in that module's
# repository mapping. It may see rules_rs and its dependencies under other
# names, or not at all, so their labels are canonical. Other labels stay as
# written: those of rules_rust check constraints, such as the WASI version,
# that the caller's copy owns, and a patched rules_rust may add constraints
# that only the caller sees.
_CANONICAL_REPOSITORIES = {
    "@%s//" % name: "@@%s//" % label.repo_name
    for name, label in {
        "apple_support": Label("@apple_support//:BUILD"),
        "llvm": Label("@llvm//:BUILD"),
        "platforms": Label("@platforms//:BUILD"),
        "rules_rs": Label("//:BUILD"),
    }.items()
}

def _canonicalize(constraints, llvm = None):
    repositories = _CANONICAL_REPOSITORIES
    if llvm != None:
        repositories = repositories | {"@llvm//": llvm}
    canonical = []
    for constraint in constraints:
        for prefix, repository in repositories.items():
            if constraint.startswith(prefix):
                constraint = repository + constraint.removeprefix(prefix)
                break
        canonical.append(constraint)
    return canonical

_RISCV_ISA_CONSTRAINTS = {
    "riscv32imac-unknown-none-elf": "@rules_rs//rs/platforms/constraints:rv32imac",
    "riscv32imc-unknown-none-elf": "@rules_rs//rs/platforms/constraints:rv32imc",
}

def _rust_constraints(target_triple):
    constraints = _triple_to_constraint_set(target_triple)
    t = triple(target_triple)

    if t.system in ("linux", "nixos"):
        if t.abi == "musl" or "musl" in target_triple:
            constraints.append("@rules_rs//rs/platforms/constraints:musl")
        else:
            constraints.append("@rules_rs//rs/platforms/constraints:glibc")
    elif t.system == "windows":
        if t.abi == None:
            fail("Windows platform triple {} must specify an ABI".format(target_triple))
        constraints.append("@llvm//constraints/windows/abi:" + t.abi)

        # Rust links MSVCRT for both GNU Windows target specs:
        # https://github.com/rust-lang/rust/blob/c935696dd07ca51e6fba2f6579919eea2a50863b/compiler/rustc_target/src/spec/base/windows_gnullvm.rs#L19
        # https://github.com/rust-lang/rust/blob/c935696dd07ca51e6fba2f6579919eea2a50863b/compiler/rustc_target/src/spec/base/windows_gnu.rs#L44
        if t.abi in ("gnu", "gnullvm"):
            constraints.append("@llvm//constraints/windows/crt:msvcrt")
    elif t.system == "nto" and t.abi in ("qnx710", "qnx800"):
        constraints.append("@rules_rs//rs/platforms/constraints:" + t.abi)

    riscv_isa_constraint = _RISCV_ISA_CONSTRAINTS.get(target_triple)
    if riscv_isa_constraint:
        constraints.append(riscv_isa_constraint)

    if target_triple.endswith("eabihf") or target_triple == "aarch64-unknown-none":
        constraints.append("@rules_rs//rs/platforms/constraints:hardfloat")
    elif target_triple.endswith("eabi") or target_triple == "aarch64-unknown-none-softfloat":
        constraints.append("@rules_rs//rs/platforms/constraints:softfloat")
    elif target_triple == "wasm32-wasip1-threads":
        constraints.append("@rules_rs//rs/platforms/constraints:wasm_threads_on")
    elif target_triple == "wasm32-wasip1":
        constraints.append("@rules_rs//rs/platforms/constraints:wasm_threads_off")

    return constraints

def unique_constraints(constraints):
    """Returns `constraints` without repeats, as the calling package resolves them.

    Two labels can name the same constraint, which Bazel rejects in a platform
    or config setting, once `declare_platforms`'s `llvm` maps them or the
    caller's repository mapping does.

    Args:
      constraints: Constraint labels.

    Returns:
      A list of labels.
    """
    return list({native.package_relative_label(c): None for c in constraints})

def llvm_repository(llvm):
    """Returns the canonical name of the repository of an LLVM module.

    Args:
      llvm: The repository of the LLVM module, as the calling package sees it,
        such as `"@llvm"`, or None for the one rules_rs uses.

    Returns:
      The canonical repository name, or None.
    """
    return native.package_relative_label(llvm + "//:BUILD").repo_name if llvm != None else None

def _llvm_prefix(llvm_repository):
    # The root module's repository name is empty.
    return "@@%s//" % llvm_repository if llvm_repository != None else None

def triple_to_rust_constraint_set(target_triple, llvm_repository = None):
    """Returns the constraints of a config setting for a target triple.

    Args:
      target_triple: The target triple.
      llvm_repository: The canonical name of the repository of the LLVM module
        that the platforms' apparent `@llvm//` labels name, if it isn't the one
        rules_rs uses.

    Returns:
      A list of constraint labels.
    """
    return _canonicalize(_rust_constraints(target_triple), llvm = _llvm_prefix(llvm_repository))

def triple_to_constraint_set(target_triple, llvm_repository = None):
    """Returns the constraints of a platform for a target triple.

    Args:
      target_triple: The target triple.
      llvm_repository: The canonical name of the repository of the LLVM module
        whose C/C++ toolchains the platform selects, if it isn't the one rules_rs
        uses.

    Returns:
      A list of constraint labels.
    """
    constraints = _rust_constraints(target_triple)
    t = triple(target_triple)
    if t.system in ("linux", "nixos"):
        if t.abi == "musl" or "musl" in target_triple:
            # Rustc passes `-no-pie` on musl so make sure we align.
            constraints.append("@llvm//constraints/libc:musl")
            constraints.append("@llvm//constraints/pie:off")
        else:
            # Leave the concrete glibc version to the consuming workspace. The
            # generated rules_rs platforms should still select LLVM's GNU
            # toolchains when used directly.
            constraints.append("@llvm//constraints/libc:unconstrained")

    return _canonicalize(constraints, llvm = _llvm_prefix(llvm_repository))

SUPPORTED_EXEC_TRIPLES = [
    "x86_64-unknown-linux-gnu",
    "aarch64-unknown-linux-gnu",
    "x86_64-pc-windows-msvc",
    "aarch64-pc-windows-msvc",
    "x86_64-apple-darwin",
    "aarch64-apple-darwin",
]

# See https://doc.rust-lang.org/beta/rustc/platform-support.html
SUPPORTED_TIER_1_AND_2_TRIPLES = [
    # Tier 1
    "aarch64-apple-darwin",  # ARM64 macOS (11.0+, Big Sur+)
    "aarch64-pc-windows-msvc",  # ARM64 Windows MSVC
    "aarch64-unknown-linux-gnu",  # ARM64 Linux (kernel 4.1+, glibc 2.17+)
    "i686-pc-windows-msvc",  # 32-bit MSVC (Windows 10+, Windows Server 2016+, Pentium 4) 1 2
    "i686-unknown-linux-gnu",  # 32-bit Linux (kernel 3.2+, glibc 2.17+, Pentium 4) 1
    "x86_64-pc-windows-gnu",  # 64-bit MinGW (Windows 10+, Windows Server 2016+)
    "x86_64-pc-windows-msvc",  # 64-bit MSVC (Windows 10+, Windows Server 2016+)
    "x86_64-unknown-linux-gnu",  # 64-bit Linux (kernel 3.2+, glibc 2.17+)

    # Tier 2 with host tools
    "aarch64-pc-windows-gnullvm",  # ARM64 MinGW (Windows 10+), LLVM ABI
    "aarch64-unknown-linux-musl",  # ARM64 Linux with musl 1.2.5
    # "aarch64-unknown-linux-ohos",      # ARM64 OpenHarmony
    "arm-unknown-linux-gnueabi",  # Armv6 Linux (kernel 3.2+, glibc 2.17)
    "arm-unknown-linux-gnueabihf",  # Armv6 Linux, hardfloat (kernel 3.2+, glibc 2.17)
    "armv7-unknown-linux-gnueabihf",  # Armv7-A Linux, hardfloat (kernel 3.2+, glibc 2.17)
    # "armv7-unknown-linux-ohos",        # Armv7-A OpenHarmony
    "loongarch64-unknown-linux-gnu",  # LoongArch64 Linux, LP64D ABI (kernel 5.19+, glibc 2.36), LSX required
    "loongarch64-unknown-linux-musl",  # LoongArch64 Linux, LP64D ABI (kernel 5.19+, musl 1.2.5), LSX required
    "i686-pc-windows-gnu",  # 32-bit MinGW (Windows 10+, Windows Server 2016+, Pentium 4) 1 2
    "powerpc-unknown-linux-gnu",  # PowerPC Linux (kernel 3.2+, glibc 2.17)
    "powerpc64-unknown-linux-gnu",  # PPC64 Linux (kernel 3.2+, glibc 2.17)
    "powerpc64le-unknown-linux-gnu",  # PPC64LE Linux (kernel 3.10+, glibc 2.17)
    "powerpc64le-unknown-linux-musl",  # PPC64LE Linux (kernel 4.19+, musl 1.2.5)
    "riscv64gc-unknown-linux-gnu",  # RISC-V Linux (kernel 4.20+, glibc 2.29)
    "s390x-unknown-linux-gnu",  # S390x Linux (kernel 3.2+, glibc 2.17)
    "x86_64-apple-darwin",  # 64-bit macOS (10.12+, Sierra+)
    "x86_64-pc-windows-gnullvm",  # 64-bit x86 MinGW (Windows 10+), LLVM ABI
    "x86_64-unknown-freebsd",  # 64-bit x86 FreeBSD
    #"x86_64-unknown-illumos",          # illumos
    "x86_64-unknown-linux-musl",  # 64-bit Linux with musl 1.2.5
    # "x86_64-unknown-linux-ohos",       # x86_64 OpenHarmony
    "x86_64-unknown-netbsd",  # NetBSD/amd64
    #"x86_64-pc-solaris",               # 64-bit x86 Solaris 11.4
    #"sparcv9-sun-solaris",             # SPARC V9 Solaris 11.4

    # Tier 2 without host tools
    "aarch64-apple-ios",  # ✓ ARM64 iOS
    "aarch64-apple-ios-macabi",  # ✓ Mac Catalyst on ARM64
    "aarch64-apple-ios-sim",  # ✓ Apple iOS Simulator on ARM64
    "aarch64-linux-android",  # ✓ ARM64 Android
    "aarch64-unknown-fuchsia",  # ✓ ARM64 Fuchsia
    "aarch64-unknown-none",  # * Bare ARM64, hardfloat
    "aarch64-unknown-none-softfloat",  # * Bare ARM64, softfloat
    "aarch64-unknown-uefi",  # ? ARM64 UEFI
    "arm-linux-androideabi",  # ✓ Armv6 Android
    "arm-unknown-linux-musleabi",  # ✓ Armv6 Linux with musl 1.2.5
    "arm-unknown-linux-musleabihf",  # ✓ Armv6 Linux with musl 1.2.5, hardfloat
    #"arm64ec-pc-windows-msvc",         # ✓ Arm64EC Windows MSVC
    #"armv5te-unknown-linux-gnueabi",   # ✓ Armv5TE Linux (kernel 4.4+, glibc 2.23)
    #"armv5te-unknown-linux-musleabi",  # ✓ Armv5TE Linux with musl 1.2.5
    "armv7-linux-androideabi",  # ✓ Armv7-A Android
    "armv7-unknown-linux-gnueabi",  # ✓ Armv7-A Linux (kernel 4.15+, glibc 2.27)
    "armv7-unknown-linux-musleabi",  # ✓ Armv7-A Linux with musl 1.2.5
    "armv7-unknown-linux-musleabihf",  # ✓ Armv7-A Linux with musl 1.2.5, hardfloat
    #"armv7a-none-eabi",                # * Bare Armv7-A
    #"armv7a-none-eabihf",              # * Bare Armv7-A, hardfloat
    #"armv7r-none-eabi",                # * Bare Armv7-R
    #"armv7r-none-eabihf",              # * Bare Armv7-R, hardfloat
    #"armv8r-none-eabihf",              # * Bare Armv8-R, hardfloat
    #"i586-unknown-linux-gnu",          # ✓ 32-bit Linux (kernel 3.2+, glibc 2.17, original Pentium) 3
    #"i586-unknown-linux-musl",         # ✓ 32-bit Linux (musl 1.2.5, original Pentium) 3
    "i686-linux-android",  # ✓ 32-bit x86 Android (Pentium 4 plus various extensions) 1
    "i686-pc-windows-gnullvm",  # ✓ 32-bit x86 MinGW (Windows 10+, Pentium 4), LLVM ABI 1
    "i686-unknown-freebsd",  # ✓ 32-bit x86 FreeBSD (Pentium 4) 1
    "i686-unknown-linux-musl",  # ✓ 32-bit Linux with musl 1.2.5 (Pentium 4) 1
    "i686-unknown-uefi",  # ? 32-bit UEFI (Pentium 4, softfloat) 2
    "loongarch64-unknown-none",  # * LoongArch64 Bare-metal (LP64D ABI)
    #"loongarch64-unknown-none-softfloat", # * LoongArch64 Bare-metal (LP64S ABI)
    #"nvptx64-nvidia-cuda",             # * –emit=asm generates PTX code that runs on NVIDIA GPUs
    # "riscv32i-unknown-none-elf",       # * Bare RISC-V (RV32I ISA)
    # "riscv32im-unknown-none-elf",      # * Bare RISC-V (RV32IM ISA)
    "riscv32imac-unknown-none-elf",  # * Bare RISC-V (RV32IMAC ISA)
    # "riscv32imafc-unknown-none-elf",   # * Bare RISC-V (RV32IMAFC ISA)
    "riscv32imc-unknown-none-elf",  # * Bare RISC-V (RV32IMC ISA)
    "riscv64gc-unknown-linux-musl",  # ✓ RISC-V Linux (kernel 4.20+, musl 1.2.5)
    "riscv64gc-unknown-none-elf",  # * Bare RISC-V (RV64IMAFDC ISA)
    # "riscv64im-unknown-none-elf",      # * Bare RISC-V (RV64IM ISA)
    # "riscv64imac-unknown-none-elf",    # * Bare RISC-V (RV64IMAC ISA)
    "sparc64-unknown-linux-gnu",  # ✓ SPARC Linux (kernel 4.4+, glibc 2.23)
    "thumbv6m-none-eabi",  # * Bare Armv6-M
    "thumbv7em-none-eabi",  # * Bare Armv7E-M
    "thumbv7em-none-eabihf",  # * Bare Armv7E-M, hardfloat
    "thumbv7m-none-eabi",  # * Bare Armv7-M
    # "thumbv7neon-linux-androideabi",   # ✓ Thumb2-mode Armv7-A Android with NEON
    # "thumbv7neon-unknown-linux-gnueabihf", # ✓ Thumb2-mode Armv7-A Linux with NEON (kernel 4.4+, glibc 2.23)
    # "thumbv8m.base-none-eabi",          # * Bare Armv8-M Baseline
    "thumbv8m.main-none-eabi",  # * Bare Armv8-M Mainline
    "thumbv8m.main-none-eabihf",  # * Bare Armv8-M Mainline, hardfloat
    "wasm32-unknown-emscripten",  # ✓ WebAssembly via Emscripten
    "wasm32-unknown-unknown",  # ✓ WebAssembly
    "wasm32-wasip1",  # ✓ WebAssembly with WASIp1
    "wasm32-wasip1-threads",  # ✓ WebAssembly with WASI Preview 1 and threads
    "wasm32-wasip2",  # ✓ WebAssembly with WASIp2
    # "wasm32v1-none",                    # * WebAssembly limited to 1.0 features and no imports
    "x86_64-apple-ios",  # ✓ 64-bit x86 iOS
    "x86_64-apple-ios-macabi",  # ✓ Mac Catalyst on x86_64
    #"x86_64-fortanix-unknown-sgx",      # ✓ Fortanix ABI for 64-bit Intel SGX
    "x86_64-linux-android",  # ✓ 64-bit x86 Android
    "x86_64-unknown-fuchsia",  # ✓ 64-bit x86 Fuchsia
    #"x86_64-unknown-linux-gnux32",      # ✓ 64-bit Linux (x32 ABI) (kernel 4.15+, glibc 2.27)
    "x86_64-unknown-none",  # * Freestanding/bare-metal x86_64, softfloat
    #"x86_64-unknown-redox",             # ✓ Redox OS
    "x86_64-unknown-uefi",  # ? 64-bit UEFI
]

SUPPORTED_TIER_3_TRIPLES = [
    "aarch64-unknown-freebsd",
    "aarch64-unknown-netbsd",
    "aarch64-unknown-nto-qnx710",
    "aarch64-unknown-nto-qnx800",
    "aarch64-unknown-openbsd",
    "arm64e-apple-darwin",
    "arm64e-apple-ios",
    "armv7-unknown-freebsd",
    "armv7-unknown-netbsd-eabihf",
    "bpfeb-unknown-none",
    "bpfel-unknown-none",
    "i386-apple-ios",
    "i686-apple-darwin",
    "i686-unknown-netbsd",
    "i686-unknown-openbsd",
    "powerpc-unknown-freebsd",
    "powerpc-unknown-linux-musl",
    "powerpc-unknown-netbsd",
    "powerpc-unknown-openbsd",
    "powerpc64-unknown-freebsd",
    "powerpc64-unknown-openbsd",
    "powerpc64le-unknown-freebsd",
    "riscv64-linux-android",
    "riscv64gc-unknown-freebsd",
    "riscv64gc-unknown-fuchsia",
    "riscv64gc-unknown-netbsd",
    "riscv64gc-unknown-openbsd",
    "s390x-unknown-linux-musl",
    "sparc64-unknown-netbsd",
    "sparc64-unknown-openbsd",
    "wasm64-unknown-unknown",
    "x86_64-pc-nto-qnx710",
    "x86_64-pc-nto-qnx800",
    "x86_64-unknown-openbsd",
]

ALL_TARGET_TRIPLES = SUPPORTED_TIER_1_AND_2_TRIPLES + SUPPORTED_TIER_3_TRIPLES

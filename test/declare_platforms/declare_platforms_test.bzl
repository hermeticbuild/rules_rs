"""Checks which rules_rs config setting a platform matches."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

TRIPLES = [
    "armv7-unknown-linux-musleabihf",
    "x86_64-pc-windows-gnu",
    "x86_64-unknown-linux-musl",
]

_SelectedInfo = provider(doc = "The selected value.", fields = ["value"])

def _selected_impl(ctx):
    return [_SelectedInfo(value = ctx.attr.value)]

selected = rule(
    implementation = _selected_impl,
    doc = "Records the value a select chose.",
    attrs = {"value": attr.string()},
)

def selected_triple():
    return select({
        "@rules_rs//rs/platforms/config:" + triple: triple
        for triple in TRIPLES
    } | {"//conditions:default": "none"})

def selected_isa():
    return select({
        "@renamed_rules_rs//:rv32i": "rv32i",
        "//conditions:default": "none",
    })

def selected_wasi():
    return select({
        "@rules_rs//rs/platforms/config:" + triple: triple
        for triple in ["wasm32-wasip1", "wasm32-wasip2"]
    } | {"//conditions:default": "none"})

def selected_own_wasi():
    return select({
        "@own_rules_rust//:wasi_preview_1": "wasm32-wasip1",
        "@own_rules_rust//:wasi_preview_2": "wasm32-wasip2",
        "//conditions:default": "none",
    })

def selected_aliased_wasi():
    return select({
        "@aliased_wasi_platforms//:wasi_preview_2": "wasm32-wasip2",
        "//conditions:default": "none",
    })

def selected_own_isa():
    return select({
        "@own_rules_rust//:rv32e": "rv32e",
        "//conditions:default": "none",
    })

def selected_libc():
    return select({
        "@fake_llvm//constraints/libc:musl": "fake_llvm musl",
        "@llvm//constraints/libc:musl": "llvm musl",
        "//conditions:default": "none",
    })

def selected_windows_abi():
    return select({
        "@fake_llvm//constraints/windows/abi:gnu": "fake_llvm gnu",
        "//conditions:default": "none",
    })

def selected_root_libc():
    return select({
        "//constraints/libc:unconstrained": "root unconstrained",
        "//conditions:default": "none",
    })

def selected_kernel():
    return select({
        "@fake_llvm//constraints/kernel/linux:6.12": "fake_llvm 6.12",
        "@llvm//constraints/kernel/linux:6.12": "llvm 6.12",
        "//conditions:default": "none",
    })

def selected_fpu():
    return select({
        # A config setting declared with the platform's `llvm`.
        "//declare_platforms:riscv32i-unknown-none-elf": "riscv32i ",
        "//conditions:default": "",
    }) + select({
        "@fake_llvm//constraints/fpu:vfpv4-d16": "fake_llvm vfpv4-d16",
        "@llvm//constraints/fpu:vfpv4-d16": "llvm vfpv4-d16",
        "//conditions:default": "none",
    })

def selected_windows_crt():
    return select({
        "@fake_llvm//constraints/windows/crt:msvcrt": "fake_llvm msvcrt",
        "@llvm//constraints/windows/crt:msvcrt": "llvm msvcrt",
        "//conditions:default": "none",
    })

def _resolved_rust_target_impl(ctx):
    toolchain = ctx.toolchains["@rules_rust//rust:toolchain_type"]
    return [_SelectedInfo(value = toolchain.target_flag_value if toolchain else "none")]

resolved_rust_target = rule(
    implementation = _resolved_rust_target_impl,
    doc = "Records the target of the Rust toolchain that resolves, or none.",
    toolchains = [config_common.toolchain_type("@rules_rust//rust:toolchain_type", mandatory = False)],
)

def _matches_test(platform, want):
    def impl(ctx):
        env = analysistest.begin(ctx)
        asserts.equals(env, want, analysistest.target_under_test(env)[_SelectedInfo].value)
        return analysistest.end(env)

    return analysistest.make(
        impl,
        config_settings = {"//command_line_option:platforms": str(platform)},
    )

def _renamed(triple):
    return Label("@renamed_rules_rs//:" + triple)

armv7_musleabihf_test = _matches_test(_renamed("armv7-unknown-linux-musleabihf"), "armv7-unknown-linux-musleabihf")
x86_64_windows_gnu_test = _matches_test(_renamed("x86_64-pc-windows-gnu"), "x86_64-pc-windows-gnu")
x86_64_musl_test = _matches_test(_renamed("x86_64-unknown-linux-musl"), "x86_64-unknown-linux-musl")

# The caller's own constraint, which a rules_rust patch adds for this triple.
riscv32i_isa_test = _matches_test(_renamed("riscv32i-unknown-none-elf"), "rv32i")

# A constraint that a patch to rules_rs's copy of rules_rust names in the
# rules_rust repository, and that only the caller's own copy declares.
own_riscv32e_isa_test = _matches_test(Label("@own_rules_rust//:riscv32e-unknown-none-elf"), "rv32e")

# A platform deriving from a WASI Preview 2 platform of a module with its own
# copy of rules_rust, that sets that copy's Preview 1.
own_child_wasip1_test = _matches_test(Label("@own_rules_rust//:wasm32_wasip2_child_wasip1"), "wasm32-wasip1")

# A WASI Preview 2 platform of a module whose own copy of rules_rust aliases
# its WASI version to rules_rs's copy's.
aliased_wasip2_test = _matches_test(Label("@aliased_wasi_platforms//:wasm32-wasip2"), "wasm32-wasip2")

# The libc of platforms for another LLVM module, and by default.
other_llvm_musl_libc_test = _matches_test(Label("@renamed_rules_rs//other_llvm:x86_64-unknown-linux-musl"), "fake_llvm musl")
other_llvm_musl_test = _matches_test(Label("@renamed_rules_rs//other_llvm:x86_64-unknown-linux-musl"), "x86_64-unknown-linux-musl")
default_llvm_musl_libc_test = _matches_test(_renamed("x86_64-unknown-linux-musl"), "llvm musl")

# Windows platforms for another LLVM module set its ABI and CRT constraints.
# Unless they are aliases of rules_rs's LLVM's, no Rust toolchain matches. A
# child that overrides the ABI and CRT of a generated platform gets one value of
# each, which every toolchain checks.
_OTHER = "@renamed_rules_rs//other_llvm:"
_ALIASED = "//declare_platforms/aliased_llvm:"

other_llvm_windows_gnu_abi_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-gnu"), "fake_llvm gnu")
other_llvm_windows_gnu_crt_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-gnu"), "fake_llvm msvcrt")
other_llvm_windows_gnu_rust_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-gnu"), "none")
other_llvm_windows_gnullvm_rust_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-gnullvm"), "none")
other_llvm_windows_msvc_rust_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-msvc"), "none")
other_llvm_windows_child_gnu_rust_test = _matches_test(Label(_OTHER + "x86_64-pc-windows-msvc_child_gnu"), "none")

aliased_llvm_windows_gnu_crt_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-gnu"), "llvm msvcrt")
aliased_llvm_windows_gnu_rust_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-gnu"), "x86_64-pc-windows-gnu")
aliased_llvm_windows_gnullvm_rust_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-gnullvm"), "x86_64-pc-windows-gnullvm")
aliased_llvm_windows_msvc_rust_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-msvc"), "x86_64-pc-windows-msvc")
aliased_llvm_windows_child_gnu_rust_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-msvc_child_gnu"), "x86_64-pc-windows-gnu")
aliased_llvm_windows_child_gnu_crt_test = _matches_test(Label(_ALIASED + "x86_64-pc-windows-msvc_child_gnu"), "llvm msvcrt")

# A platform for another LLVM module sets that module's constraint for an
# apparent LLVM label that a rules_rust patch adds, and keeps one that the
# patch pins with a canonical label. A config setting declared with the same
# `llvm` matches it.
other_llvm_fpu_test = _matches_test(Label(_OTHER + "riscv32i-unknown-none-elf"), "riscv32i fake_llvm vfpv4-d16")
other_llvm_pinned_kernel_test = _matches_test(Label(_OTHER + "riscv32i-unknown-none-elf"), "llvm 6.12")

# Platforms that name rules_rs's own LLVM.
same_llvm_windows_gnu_test = _matches_test(Label("//declare_platforms/same_llvm:x86_64-pc-windows-gnu"), "x86_64-pc-windows-gnu")

# The libc of platforms that name the root module as the LLVM module.
root_llvm_libc_test = _matches_test(Label("//declare_platforms/root_llvm:x86_64-unknown-linux-gnu"), "root unconstrained")

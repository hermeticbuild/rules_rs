"""Unit tests for `cfg_parser.bzl`."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load("//rs/platforms:triples.bzl", "ALL_TARGET_TRIPLES")
load(":cfg_parser.bzl", "cfg_matches", "cfg_matches_expr_for_cfg_attrs", "cfg_matches_expr_for_triples", "triple_to_cfg_attrs")

def _cfg(expr):
    return "cfg(%s)" % expr

def _cfg_parser_smoke_test_impl(ctx):
    env = unittest.begin(ctx)

    mac = "aarch64-apple-darwin"
    linux_gnu = "x86_64-unknown-linux-gnu"
    linux_musl = "aarch64-unknown-linux-musl"
    win = "x86_64-pc-windows-msvc"
    win_gnu = "x86_64-pc-windows-gnu"
    win_gnullvm = "aarch64-pc-windows-gnullvm"
    wasm = "wasm32-unknown-unknown"
    riscv32imac = "riscv32imac-unknown-none-elf"
    riscv64gc = "riscv64gc-unknown-linux-musl"
    thumbv6m = "thumbv6m-none-eabi"
    thumbv7em_hf = "thumbv7em-none-eabihf"
    msp430 = "msp430-none-elf"
    wasm32v1 = "wasm32v1-none"
    armv7_linux = "armv7-unknown-linux-gnueabihf"
    armeb_linux = "armeb-unknown-linux-gnueabi"
    arm64ec = "arm64ec-pc-windows-msvc"

    # MacOS facts facts
    asserts.true(env, cfg_matches(_cfg("unix"), mac))
    asserts.true(env, cfg_matches(_cfg('target_os = "macos"'), mac))
    asserts.true(env, cfg_matches(_cfg('target_arch = "aarch64"'), mac))
    asserts.equals(env, False, cfg_matches(_cfg("target_arch"), mac))
    asserts.true(env, cfg_matches(_cfg('target_family = "unix"'), mac))
    asserts.false(env, cfg_matches(_cfg("windows"), mac))

    # Linux facts
    asserts.true(env, cfg_matches(_cfg("unix"), linux_gnu))
    asserts.true(env, cfg_matches(_cfg('target_os = "linux"'), linux_gnu))
    asserts.true(env, cfg_matches(_cfg('target_env = "gnu"'), linux_gnu))
    asserts.false(env, cfg_matches(_cfg('target_env = "musl"'), linux_gnu))
    asserts.true(env, cfg_matches(_cfg('target_env = "musl"'), linux_musl))

    # Windows facts
    asserts.true(env, cfg_matches(_cfg("windows"), win))
    asserts.false(env, cfg_matches(_cfg("unix"), win))
    asserts.true(env, cfg_matches(_cfg('target_env = "msvc"'), win))
    asserts.true(env, cfg_matches(_cfg('target_family = "windows"'), win))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "64"'), win))
    asserts.true(env, cfg_matches(_cfg('target_env = "gnu"'), win_gnu))
    asserts.true(env, cfg_matches(_cfg('target_env = "gnullvm"'), win_gnullvm))

    # QNX cfg values match rustc 1.89 for both supported architectures.
    for arch in ["aarch64-unknown", "x86_64-pc"]:
        for version, target_env in [("710", "nto71"), ("800", "nto80")]:
            qnx = arch + "-nto-qnx" + version
            asserts.true(env, cfg_matches(_cfg("unix"), qnx))
            asserts.true(env, cfg_matches(_cfg('target_os = "nto"'), qnx))
            asserts.true(env, cfg_matches(_cfg('target_env = "%s"' % target_env), qnx))
            asserts.false(env, cfg_matches(_cfg("windows"), qnx))

    # Wasm facts
    asserts.true(env, cfg_matches(_cfg("wasm"), wasm))
    asserts.false(env, cfg_matches(_cfg("unix"), wasm))
    asserts.false(env, cfg_matches(_cfg("windows"), wasm))
    asserts.true(env, cfg_matches(_cfg('target_arch = "wasm32"'), wasm))
    asserts.true(env, cfg_matches(_cfg('target_os = "unknown"'), wasm))
    asserts.true(env, cfg_matches(_cfg('target_family = "wasm"'), wasm))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "32"'), wasm))

    # RISC-V triples include ISA extensions in the architecture component, but
    # Rust exposes the register width through cfg(target_arch).
    asserts.true(env, cfg_matches(_cfg('target_arch = "riscv32"'), riscv32imac))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "32"'), riscv32imac))
    asserts.false(env, cfg_matches(_cfg('target_arch = "riscv32imac"'), riscv32imac))
    asserts.true(env, cfg_matches(_cfg('target_arch = "riscv64"'), riscv64gc))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "64"'), riscv64gc))
    asserts.false(env, cfg_matches(_cfg('target_arch = "riscv64gc"'), riscv64gc))
    asserts.true(env, cfg_matches(_cfg('target_os = "none"'), riscv32imac))

    # Bare-metal triples may omit the vendor, and Rust reports every 32-bit Arm ISA as `arm`.
    asserts.true(env, cfg_matches(_cfg('target_os = "none"'), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_vendor = "unknown"'), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_env = ""'), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_abi = "eabi"'), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_arch = "arm"'), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "32"'), thumbv6m))
    asserts.false(env, cfg_matches(_cfg("unix"), thumbv6m))
    asserts.true(env, cfg_matches(_cfg('target_abi = "eabihf"'), thumbv7em_hf))
    asserts.true(env, cfg_matches(_cfg('target_pointer_width = "32"'), thumbv7em_hf))
    asserts.true(env, cfg_matches(_cfg('target_os = "none"'), msp430))
    asserts.true(env, cfg_matches(_cfg('target_abi = ""'), msp430))
    asserts.true(env, cfg_matches(_cfg('target_os = "none"'), wasm32v1))
    asserts.true(env, cfg_matches(_cfg('target_vendor = "unknown"'), wasm32v1))
    asserts.true(env, cfg_matches(_cfg('target_arch = "arm"'), armv7_linux))
    asserts.true(env, cfg_matches(_cfg('target_os = "linux"'), armv7_linux))
    asserts.true(env, cfg_matches(_cfg('target_arch = "arm64ec"'), arm64ec))
    asserts.true(env, cfg_matches(_cfg('target_arch = "arm"'), armeb_linux))
    asserts.true(env, cfg_matches(_cfg('target_endian = "big"'), armeb_linux))

    # Combinators
    asserts.false(env, cfg_matches(_cfg("any()"), mac))
    asserts.true(env, cfg_matches(_cfg("not(any())"), mac))
    asserts.true(env, cfg_matches(_cfg("all()"), mac))
    asserts.false(env, cfg_matches(_cfg("not(all())"), mac))
    asserts.false(env, cfg_matches(_cfg("false"), mac))
    asserts.true(env, cfg_matches(_cfg("true"), mac))
    asserts.true(env, cfg_matches(_cfg("any(true)"), mac))
    asserts.true(env, cfg_matches(_cfg("any(true, false)"), mac))
    asserts.true(env, cfg_matches(_cfg("all(true)"), mac))
    asserts.false(env, cfg_matches(_cfg("all(true, false)"), mac))
    asserts.true(env, cfg_matches(_cfg('feature = "serde"'), mac, features = ["serde"]))
    asserts.false(env, cfg_matches(_cfg('feature = "serde"'), mac))
    asserts.true(env, cfg_matches(_cfg('target_feature = "sse2"'), linux_gnu))
    asserts.false(env, cfg_matches(_cfg('target_feature = "sse2"'), mac))

    triples = [mac, linux_gnu, linux_musl, win, win_gnu, win_gnullvm, wasm, riscv32imac, riscv64gc]

    results = cfg_matches_expr_for_triples(_cfg('all(unix, any(target_env = "gnu", target_env = "musl"))'), triples)
    asserts.equals(env, results.matches, [linux_gnu, linux_musl, riscv64gc])

    results = cfg_matches_expr_for_triples(
        _cfg('any(target_arch = "aarch64", target_arch = "x86_64", target_arch = "x86")'),
        triples,
    )
    asserts.equals(env, results.matches, [mac, linux_gnu, linux_musl, win, win_gnu, win_gnullvm])

    # Cargo dependencies can target a specific triple instead of a cfg expression.
    results = cfg_matches_expr_for_triples(win_gnullvm, triples)
    asserts.equals(env, results.matches, [win_gnullvm])

    results = cfg_matches_expr_for_triples(_cfg('all(target_os = "windows", any(target_env = "msvc", target_env = "gnu", target_env = "gnullvm"))'), triples)
    asserts.equals(env, results.matches, [win, win_gnu, win_gnullvm])

    results = cfg_matches_expr_for_triples(_cfg('feature = "serde"'), triples, features = ["serde"])
    asserts.equals(env, results.matches, triples)

    results = cfg_matches_expr_for_triples(_cfg('feature = "serde"'), triples)
    asserts.equals(env, results.matches, [])

    info = cfg_matches_expr_for_cfg_attrs(
        _cfg('all(feature = "serde", target_feature = "sse2")'),
        [triple_to_cfg_attrs(linux_gnu)],
    )
    asserts.true(env, info.feature_cfg != None)
    asserts.equals(env, info.matches, [])

    info = cfg_matches_expr_for_cfg_attrs(win_gnullvm, [triple_to_cfg_attrs(win_gnullvm)])
    asserts.equals(env, None, info.feature_cfg)
    asserts.equals(env, info.matches, [win_gnullvm])

    info = cfg_matches_expr_for_cfg_attrs(
        _cfg('target_feature = "sse2"'),
        [triple_to_cfg_attrs(linux_gnu)],
    )
    asserts.equals(env, None, info.feature_cfg)
    asserts.equals(env, info.matches, [linux_gnu])

    return unittest.end(env)

cfg_parser_smoke_test = unittest.make(_cfg_parser_smoke_test_impl)

def _assert_attrs(env, triple, expected):
    """Asserts the named subset of `triple_to_cfg_attrs(triple)`.

    Expected values are `rustc --print cfg --target <triple>` output.
    """
    actual = triple_to_cfg_attrs(triple)
    for key, want in expected.items():
        asserts.equals(env, want, actual[key], "%s: %s" % (triple, key))

def _triple_normalization_test_impl(ctx):
    env = unittest.begin(ctx)

    # 32-bit Android: a 3-part triple whose third component is an OS with the
    # ABI glued onto it. Read positionally it yields target_os "androideabi",
    # which is neither "android" nor unix, so every cfg(unix) and
    # cfg(target_os = "android") dependency is dropped.
    for triple in ["armv7-linux-androideabi", "arm-linux-androideabi"]:
        _assert_attrs(env, triple, {
            "target_arch": "arm",
            "target_os": "android",
            "target_family": "unix",
            "target_abi": "eabi",
            "target_vendor": "unknown",
            "target_pointer_width": "32",
            "unix": True,
        })
        asserts.true(env, cfg_matches(_cfg("unix"), triple))
        asserts.true(env, cfg_matches(_cfg('target_os = "android"'), triple))
        asserts.true(env, cfg_matches(_cfg('target_arch = "arm"'), triple))

    # 64-bit Android is 3-part too, but its third component is a plain OS.
    _assert_attrs(env, "aarch64-linux-android", {
        "target_arch": "aarch64",
        "target_os": "android",
        "target_family": "unix",
        "target_vendor": "unknown",
        "unix": True,
    })

    # Bare-metal Arm: the third component is an ABI, so the OS sits in the
    # vendor slot and the triple names no vendor at all.
    _assert_attrs(env, "thumbv7m-none-eabi", {
        "target_arch": "arm",
        "target_os": "none",
        "target_family": "",
        "target_abi": "eabi",
        "target_vendor": "unknown",
        "target_pointer_width": "32",
        "unix": False,
    })
    _assert_attrs(env, "thumbv7em-none-eabihf", {
        "target_arch": "arm",
        "target_os": "none",
        "target_abi": "eabihf",
    })
    _assert_attrs(env, "armv7-rtems-eabihf", {
        "target_arch": "arm",
        "target_os": "rtems",
        "target_abi": "eabihf",
        "target_env": "newlib",
        "target_family": "unix",
        "unix": True,
    })

    # Apple spells 64-bit Arm arm64/arm64e; rustc reports aarch64.
    _assert_attrs(env, "arm64e-apple-ios", {
        "target_arch": "aarch64",
        "target_os": "ios",
        "target_pointer_width": "64",
    })
    _assert_attrs(env, "arm64_32-apple-watchos", {
        "target_arch": "aarch64",
        "target_pointer_width": "32",
        "target_family": "unix",
        "unix": True,
    })
    for os in ["tvos", "visionos"]:
        _assert_attrs(env, "aarch64-apple-" + os, {
            "target_os": os,
            "target_family": "unix",
            "unix": True,
        })

    # ARM64EC is a distinct Windows architecture, not an Apple spelling of
    # AArch64.
    _assert_attrs(env, "arm64ec-pc-windows-msvc", {
        "target_arch": "arm64ec",
        "target_os": "windows",
        "target_pointer_width": "64",
    })

    # Remaining arch spellings that differ from rustc's target_arch.
    _assert_attrs(env, "i686-unknown-linux-gnu", {
        "target_arch": "x86",
        "target_pointer_width": "32",
    })
    _assert_attrs(env, "bpfel-unknown-none", {"target_arch": "bpf", "target_pointer_width": "64"})

    # Endianness is read from the RAW arch, which is where the byte order is
    # spelled — normalizing first would make these two indistinguishable.
    _assert_attrs(env, "bpfeb-unknown-none", {
        "target_arch": "bpf",
        "target_endian": "big",
        "target_pointer_width": "64",
    })
    _assert_attrs(env, "powerpc64le-unknown-linux-gnu", {
        "target_arch": "powerpc64",
        "target_endian": "little",
    })
    _assert_attrs(env, "powerpc64-unknown-linux-gnu", {
        "target_arch": "powerpc64",
        "target_endian": "big",
    })

    # "eabi" is a substring of "eabihf"; the longer ABI must win.
    for triple, target_env, target_abi in [
        ("armv7-unknown-linux-gnueabihf", "gnu", "eabihf"),
        ("armeb-unknown-linux-gnueabi", "gnu", "eabi"),
        ("armv7-unknown-linux-musleabihf", "musl", "eabihf"),
        ("arm-unknown-linux-musleabi", "musl", "eabi"),
    ]:
        _assert_attrs(env, triple, {
            "target_arch": "arm",
            "target_env": target_env,
            "target_abi": target_abi,
        })

    # Unchanged: 4-part triples stay positional.
    _assert_attrs(env, "x86_64-unknown-linux-gnu", {
        "target_arch": "x86_64",
        "target_vendor": "unknown",
        "target_os": "linux",
        "target_env": "gnu",
        "target_family": "unix",
    })
    _assert_attrs(env, "aarch64-apple-darwin", {
        "target_arch": "aarch64",
        "target_vendor": "apple",
        "target_os": "macos",
    })
    _assert_attrs(env, "x86_64-pc-windows-msvc", {
        "target_arch": "x86_64",
        "target_vendor": "pc",
        "target_os": "windows",
        "target_family": "windows",
        "windows": True,
    })

    return unittest.end(env)

triple_normalization_test = unittest.make(_triple_normalization_test_impl)

# `rustc 1.95.0 --print cfg --target <triple>` for every supported triple,
# grouped by their `target_has_atomic` values.
_RUSTC_TARGET_HAS_ATOMIC = [
    (
        [],
        [
            "bpfeb-unknown-none",
            "bpfel-unknown-none",
            "riscv32imc-unknown-none-elf",
            "thumbv6m-none-eabi",
        ],
    ),
    (
        ["8", "16", "32", "ptr"],
        [
            "arm-linux-androideabi",
            "powerpc-unknown-freebsd",
            "powerpc-unknown-linux-gnu",
            "powerpc-unknown-linux-musl",
            "powerpc-unknown-netbsd",
            "powerpc-unknown-openbsd",
            "riscv32imac-unknown-none-elf",
            "thumbv7em-none-eabi",
            "thumbv7em-none-eabihf",
            "thumbv7m-none-eabi",
            "thumbv8m.main-none-eabi",
            "thumbv8m.main-none-eabihf",
        ],
    ),
    (
        ["8", "16", "32", "64", "ptr"],
        [
            "arm-unknown-linux-gnueabi",
            "arm-unknown-linux-gnueabihf",
            "arm-unknown-linux-musleabi",
            "arm-unknown-linux-musleabihf",
            "armv7-linux-androideabi",
            "armv7-unknown-freebsd",
            "armv7-unknown-linux-gnueabi",
            "armv7-unknown-linux-gnueabihf",
            "armv7-unknown-linux-musleabi",
            "armv7-unknown-linux-musleabihf",
            "armv7-unknown-netbsd-eabihf",
            "i386-apple-ios",
            "i686-apple-darwin",
            "i686-linux-android",
            "i686-pc-windows-gnu",
            "i686-pc-windows-gnullvm",
            "i686-pc-windows-msvc",
            "i686-unknown-freebsd",
            "i686-unknown-linux-gnu",
            "i686-unknown-linux-musl",
            "i686-unknown-netbsd",
            "i686-unknown-openbsd",
            "i686-unknown-uefi",
            "loongarch64-unknown-linux-gnu",
            "loongarch64-unknown-linux-musl",
            "loongarch64-unknown-none",
            "powerpc64-unknown-freebsd",
            "powerpc64-unknown-linux-gnu",
            "powerpc64-unknown-openbsd",
            "powerpc64le-unknown-freebsd",
            "powerpc64le-unknown-linux-gnu",
            "powerpc64le-unknown-linux-musl",
            "riscv64-linux-android",
            "riscv64gc-unknown-freebsd",
            "riscv64gc-unknown-fuchsia",
            "riscv64gc-unknown-linux-gnu",
            "riscv64gc-unknown-linux-musl",
            "riscv64gc-unknown-netbsd",
            "riscv64gc-unknown-none-elf",
            "riscv64gc-unknown-openbsd",
            "sparc64-unknown-linux-gnu",
            "sparc64-unknown-netbsd",
            "sparc64-unknown-openbsd",
            "wasm32-unknown-emscripten",
            "wasm32-unknown-unknown",
            "wasm32-wasip1",
            "wasm32-wasip1-threads",
            "wasm32-wasip2",
            "wasm64-unknown-unknown",
            "x86_64-linux-android",
            "x86_64-pc-nto-qnx710",
            "x86_64-pc-nto-qnx800",
            "x86_64-unknown-freebsd",
            "x86_64-unknown-linux-gnu",
            "x86_64-unknown-linux-musl",
            "x86_64-unknown-netbsd",
            "x86_64-unknown-none",
            "x86_64-unknown-openbsd",
            "x86_64-unknown-uefi",
        ],
    ),
    (
        ["8", "16", "32", "64", "128", "ptr"],
        [
            "aarch64-apple-darwin",
            "aarch64-apple-ios",
            "aarch64-apple-ios-macabi",
            "aarch64-apple-ios-sim",
            "aarch64-linux-android",
            "aarch64-pc-windows-gnullvm",
            "aarch64-pc-windows-msvc",
            "aarch64-unknown-freebsd",
            "aarch64-unknown-fuchsia",
            "aarch64-unknown-linux-gnu",
            "aarch64-unknown-linux-musl",
            "aarch64-unknown-netbsd",
            "aarch64-unknown-none",
            "aarch64-unknown-none-softfloat",
            "aarch64-unknown-nto-qnx710",
            "aarch64-unknown-nto-qnx800",
            "aarch64-unknown-openbsd",
            "aarch64-unknown-uefi",
            "arm64e-apple-darwin",
            "arm64e-apple-ios",
            "s390x-unknown-linux-gnu",
            "s390x-unknown-linux-musl",
            "x86_64-apple-darwin",
            "x86_64-apple-ios",
            "x86_64-apple-ios-macabi",
            "x86_64-pc-windows-gnu",
            "x86_64-pc-windows-gnullvm",
            "x86_64-pc-windows-msvc",
            "x86_64-unknown-fuchsia",
        ],
    ),
]

def _target_has_atomic_test_impl(ctx):
    env = unittest.begin(ctx)

    covered = []
    for widths, triples in _RUSTC_TARGET_HAS_ATOMIC:
        for triple in triples:
            asserts.equals(env, widths, triple_to_cfg_attrs(triple)["target_has_atomic"], triple)
            covered.append(triple)
    asserts.equals(env, sorted(ALL_TARGET_TRIPLES), sorted(covered), "triples missing from _RUSTC_TARGET_HAS_ATOMIC")

    # Crates add fallbacks such as portable-atomic for targets without native
    # atomics; they must not apply to targets that have them.
    linux_gnu = "x86_64-unknown-linux-gnu"
    asserts.true(env, cfg_matches(_cfg('target_has_atomic = "64"'), linux_gnu))
    asserts.true(env, cfg_matches(_cfg('target_has_atomic = "ptr"'), linux_gnu))
    asserts.false(env, cfg_matches(_cfg('not(target_has_atomic = "64")'), linux_gnu))
    asserts.false(env, cfg_matches(_cfg('target_has_atomic = "128"'), linux_gnu))
    asserts.true(env, cfg_matches(_cfg('target_has_atomic = "128"'), "x86_64-pc-windows-msvc"))
    asserts.true(env, cfg_matches(_cfg('not(target_has_atomic = "64")'), "thumbv7em-none-eabihf"))
    asserts.true(env, cfg_matches(_cfg('not(target_has_atomic = "ptr")'), "thumbv6m-none-eabi"))
    asserts.false(env, cfg_matches(_cfg("target_has_atomic"), linux_gnu))

    results = cfg_matches_expr_for_triples(
        _cfg('not(target_has_atomic = "ptr")'),
        [linux_gnu, "riscv32imac-unknown-none-elf", "riscv32imc-unknown-none-elf"],
    )
    asserts.equals(env, ["riscv32imc-unknown-none-elf"], results.matches)

    return unittest.end(env)

target_has_atomic_test = unittest.make(_target_has_atomic_test_impl)

def cfg_parser_tests():
    return unittest.suite(
        "cfg_parser_tests",
        cfg_parser_smoke_test,
        triple_normalization_test,
        target_has_atomic_test,
    )

"""Parses Cargo `cfg(...)` expressions and evaluates them against target triples."""

load(":semver.bzl", "parse_full_version")

_VARIADIC_CFG_OPS = ("all", "any")

_TARGET_CFG_KEYS = (
    "target_os",
    "target_family",
    "target_arch",
    "target_env",
    "target_vendor",
    "target_endian",
    "target_pointer_width",
    "target_abi",
)

def _get(xs, index, default):
    if index < len(xs):
        return xs[index]
    return default

def _emit_pending(frames, pending_ident, pending_eq_key):
    # Moves any pending identifier into a predicate node in the current frame.
    # If an '=' was seen but no string yet, that's a syntax error.
    if pending_eq_key:
        fail("cfg parse error: expected string literal after '=' for key '" + pending_eq_key[:-2] + "'.")
    if pending_ident:
        frames[len(frames) - 1]["args"].append({"kind": "pred", "name": pending_ident})

############################################
# Tokenizer
############################################

# Tokens: IDENT(name), STRING(value), LPAREN, RPAREN, COMMA, EQ
def _cfg_tokenize(expr):
    tokens = []
    ident_buf = []
    str_buf = []
    in_string = False
    in_escape = False

    for ch in expr.elems():
        if in_string:
            if in_escape:
                str_buf.append(ch)
                in_escape = False
            elif ch == "\\":
                in_escape = True
            elif ch == "\"":
                tokens.append({"t": "STRING", "v": "".join(str_buf)})
                str_buf = []
                in_string = False
            else:
                str_buf.append(ch)
        elif ch.isalpha() or ch == "_" or (ident_buf and ch.isdigit()):
            ident_buf.append(ch)
        else:
            if ident_buf != []:
                tokens.append({"t": "IDENT", "v": "".join(ident_buf)})
                ident_buf = []
            if ch == "(":
                tokens.append({"t": "LPAREN"})
            elif ch == ")":
                tokens.append({"t": "RPAREN"})
            elif ch == ",":
                tokens.append({"t": "COMMA"})
            elif ch == "=":
                tokens.append({"t": "EQ"})
            elif ch == "\"":
                in_string = True

            # ignore whitespace/other

    if in_string:
        fail("cfg parse error: unterminated string literal.")
    if ident_buf:
        tokens.append({"t": "IDENT", "v": "".join(ident_buf)})
    return tokens

############################################
# Parser (non-recursive; stack of frames)
############################################

def cfg_parse(expr):
    """Parses a Cargo `cfg(...)` expression.

    Args:
        expr: The expression, e.g. `cfg(all(unix, target_arch = "x86_64"))`.

    Returns:
        A tuple of the expression's AST and whether it tests a `feature`.
    """
    tokens = _cfg_tokenize(expr)
    frames = [{"fn": "__ROOT__", "args": []}]
    pending_ident = None
    pending_eq_key = None
    uses_feature_cfg = False

    for t in tokens:
        kind = t["t"]
        if kind == "IDENT":
            pending_ident = t["v"]
        elif kind == "LPAREN":
            if not pending_ident:
                fail("cfg parse error: '(' not following identifier.")
            frames.append({"fn": pending_ident, "args": []})
            pending_ident = None
        elif kind == "EQ":
            if not pending_ident:
                fail("cfg parse error: '=' must follow a key identifier.")
            pending_eq_key = pending_ident
            pending_ident = None
        elif kind == "STRING":
            if not pending_eq_key:
                fail("cfg parse error: string literal not expected here.")
            if pending_eq_key == "feature":
                uses_feature_cfg = True
            frames[-1]["args"].append({
                "kind": "eq",
                "key": pending_eq_key,
                "value": t["v"],
            })
            pending_eq_key = None
        elif kind == "COMMA":
            _emit_pending(frames, pending_ident, pending_eq_key)
            pending_ident = None
        elif kind == "RPAREN":
            _emit_pending(frames, pending_ident, pending_eq_key)
            pending_ident = None
            closed = frames.pop()
            if not frames:
                fail("cfg parse error: too many closing ')'.")
            fname = closed["fn"]
            args_list = closed["args"]
            parent = frames[-1]["args"]
            if fname == "cfg":
                if len(args_list) != 1:
                    fail("cfg parse error: cfg(...) must contain a single expression.")
                parent.append(args_list[0])
            elif fname in _VARIADIC_CFG_OPS:
                parent.append({"kind": fname, "args": args_list})
            elif fname == "not":
                if len(args_list) != 1:
                    fail("cfg parse error: not(...) must have exactly one argument.")
                parent.append({"kind": "not", "args": args_list})
            else:
                fail("cfg parse error: unknown function '" + fname + "'.")
        else:
            fail("cfg parse error: unknown token kind.")

    _emit_pending(frames, pending_ident, pending_eq_key)
    pending_ident = None

    if len(frames) != 1:
        fail("cfg parse error: unbalanced parentheses.")

    root_args = frames[0]["args"]
    if len(root_args) != 1:
        if not root_args:
            fail("cfg parse error: empty expression.")
        fail("cfg parse error: multiple top-level expressions; wrap with all(...)/any(...).")

    return root_args[0], uses_feature_cfg

############################################
# Triple → cfg attribute derivation
############################################

def _normalize_os(os_raw):
    if os_raw == "darwin":
        return "macos"
    return os_raw

# Architecture tokens that rustc reports under a different `target_arch` than
# the triple spells. Mirrors the `arch` field of rustc's target specs.
def _normalize_arch(arch_raw):
    # Apple spells 64-bit Arm arm64/arm64e/arm64_32. Preserve other arm64*
    # architectures such as Windows ARM64EC; every remaining arm* and thumb*
    # variant is 32-bit Arm.
    if arch_raw in ["arm64", "arm64_32", "arm64e"]:
        return "aarch64"
    if arch_raw.startswith("arm64"):
        return arch_raw
    if arch_raw.startswith("arm") or arch_raw.startswith("thumb"):
        return "arm"
    if arch_raw in ["i386", "i486", "i586", "i686"]:
        return "x86"

    # RISC-V target triples encode the enabled ISA extensions in their first
    # component, while Rust's cfg(target_arch) exposes only the register width.
    if arch_raw.startswith("riscv32"):
        return "riscv32"
    if arch_raw.startswith("riscv64"):
        return "riscv64"
    if arch_raw == "powerpc64le":
        return "powerpc64"
    if arch_raw.startswith("bpf"):
        return "bpf"
    return arch_raw

# ABIs that occupy the third component of a 3-part triple in place of an OS
# (thumbv7m-none-eabi, thumbv7em-none-eabihf).
_BARE_ABIS = ["eabi", "eabihf"]

# WASI triples omit the vendor and encode the preview in the OS component.
_WASI_ENVS = {
    "wasi": "",
    "wasip1": "p1",
    "wasip2": "p2",
}

# The first dated toolchains with https://github.com/rust-lang/rust/pull/126345.
_FIRST_P1_ENV_DATES = {
    "beta": "2024-07-23",
    "nightly": "2024-06-13",
}

def _wasi_env(wasi_os, rust_version):
    if wasi_os == "wasip2" or not rust_version:
        return _WASI_ENVS[wasi_os]

    # Rust 1.81 changed target_env from "" to "p1" for the Preview 1 targets,
    # including wasm32-wasi, the old name of wasm32-wasip1.
    channel, _, date = rust_version.partition("/")
    if channel in _FIRST_P1_ENV_DATES:
        has_p1_env = not date or date >= _FIRST_P1_ENV_DATES[channel]
    else:
        has_p1_env = parse_full_version(rust_version)[:2] >= (1, 81)
    return "p1" if has_p1_env else ""

def _split_triple(triple, rust_version):
    """Splits a triple into (arch, vendor, os, env, abi) for cfg evaluation.

    A 4-part triple is positional. A 3-part triple is not: the third component
    may be an OS, an ABI, or an OS with the ABI glued onto it.

    Args:
        triple (str): A platform triple, e.g. `armv7-linux-androideabi`.
        rust_version (str): The Rust release or channel, or "" for current Rust.

    Returns:
        Raw architecture and OS spellings, plus cfg vendor, environment and ABI.
    """
    parts = triple.split("-")
    arch = _get(parts, 0, "")
    vendor = _get(parts, 1, "unknown")
    os_raw = _get(parts, 2, "none")
    env = "-".join(parts[3:])
    abi = _abi_from_env(env)

    if arch == "wasm32" and vendor in _WASI_ENVS:
        # The optional third component names a target feature (wasm32-wasip1-threads).
        return arch, "unknown", "wasi", _wasi_env(vendor, rust_version), ""

    if vendor == "none":
        # <arch>-none[-<abi>]: these bare-metal triples omit the vendor. The
        # optional third component is an ABI or object format, not the OS.
        abi = os_raw if os_raw in _BARE_ABIS else ""
        vendor = "unknown"
        os_raw = "none"
        env = ""
    elif len(parts) == 3 and os_raw in _BARE_ABIS:
        # <arch>-<os>-<abi>: the OS sits in the vendor slot and the triple
        # carries no vendor at all (armv7-rtems-eabihf -> os "rtems").
        abi = os_raw
        os_raw = vendor
        vendor = "unknown"
    elif os_raw in ["android", "androideabi"]:
        # Android triples use linux as the system, not the vendor.
        if os_raw == "androideabi":
            abi = "eabi"
        os_raw = "android"
        vendor = "unknown"

    if os_raw == "nto":
        env = {"qnx710": "nto71", "qnx800": "nto80"}.get(env, env)
    elif os_raw == "rtems":
        env = "newlib"
    else:
        # Rust cfg separates the C library from the ABI in these environments.
        env = {
            "gnueabi": "gnu",
            "gnueabihf": "gnu",
            "musleabi": "musl",
            "musleabihf": "musl",
        }.get(env, env)

    return arch, vendor, os_raw, env, abi

def _family_for_os(os_name):
    if os_name == "windows":
        return "windows"
    if os_name in [
        "linux",
        "macos",
        "ios",
        "tvos",
        "watchos",
        "visionos",
        "freebsd",
        "netbsd",
        "openbsd",
        "dragonfly",
        "android",
        "solaris",
        "illumos",
        "aix",
        "haiku",
        "hurd",
        "nto",
        "rtems",
    ]:
        return "unix"
    return ""

def _family_for_arch_and_os(arch, os_name):
    if arch.startswith("wasm"):
        return "wasm"
    return _family_for_os(os_name)

def _pointer_width_for_arch(arch):
    if "64" in arch:
        return "64"

    arch32 = [
        "x86",
        "arm",
        "mips",
        "mipsel",
        "powerpc",
        "ppc",
        "sparc",
        "m68k",
    ]
    if "32" in arch or arch in arch32:
        return "32"

    return "64"

def _endian_for_arch(arch):
    big_set = ["m68k", "s390x", "sparc", "sparc64", "powerpc", "powerpc64"]
    if arch.endswith("be") or arch.endswith("eb") or arch in big_set:
        return "big"
    if arch.startswith("mips") and (not arch.endswith("el")):
        return "big"

    # Most contemporary targets are little-endian:
    return "little"

def _abi_from_env(env):
    # Very rough: surface a few commonly referenced ABIs. Longest first, so
    # "gnueabihf" reports "eabihf" rather than matching "eabi" on the way past.
    abi_pieces = ["gnuabi64", "eabihf", "eabi", "elf"]
    for abi_piece in abi_pieces:
        if abi_piece in env:
            return abi_piece
    return ""

def _target_has_feature(ctx, feature):
    # x86_64 baseline implies SSE2.
    if feature == "sse2":
        return ctx["target_arch"] == "x86_64"

    # AArch64 baseline implies NEON.
    if feature == "neon":
        return ctx["target_arch"] == "aarch64"

    return False

def triple_to_cfg_attrs(triple, rust_version = ""):
    """Derives the `cfg` attributes of a target triple.

    Args:
        triple: The target triple, e.g. `x86_64-unknown-linux-gnu`.
        rust_version: The Rust release or channel whose `cfg` values to use, e.g. `1.80.1`.
            Defaults to current Rust.

    Returns:
        A dict of `cfg` keys such as `target_os` to their values, the bare predicates such as
        `unix`, and the triple itself as `_triple`.
    """
    arch_raw, vendor_part, os_raw_part, env_part, abi_part = _split_triple(triple, rust_version)

    arch_norm = _normalize_arch(arch_raw)
    os_norm = _normalize_os(os_raw_part)
    fam = _family_for_arch_and_os(arch_norm, os_norm)

    # Width from the normalized arch (thumbv7m is 32-bit Arm, but matches no
    # entry in the raw table); endianness from the RAW arch, which is where the
    # byte order is spelled — powerpc64le is little-endian while powerpc64 is
    # big, and bpfeb is big-endian while bpfel is little.
    width = "32" if arch_raw == "arm64_32" else _pointer_width_for_arch(arch_norm)
    endian = _endian_for_arch(arch_raw)

    return {
        "_triple": triple,
        "target_arch": arch_norm,
        "target_vendor": vendor_part,
        "target_os": os_norm,
        "target_env": env_part,
        "target_family": fam,
        "target_endian": endian,
        "target_pointer_width": width,
        "target_abi": abi_part,

        # convenience booleans for bare predicates
        "true": True,
        "false": False,
        "unix": fam == "unix",
        "windows": fam == "windows",
        "wasm": fam == "wasm",
    }

############################################
# Evaluator (non-recursive; explicit stack)
############################################

def _eval_eq(ctx, key, value, has_feature):
    if key == "feature":
        return has_feature(value)
    if key == "target_feature":
        return _target_has_feature(ctx, value)
    return key in _TARGET_CFG_KEYS and ctx.get(key, "") == value

def cfg_matches_ast(ast, ctx, has_feature):
    todo = [ast]
    results = []
    for _ in range(200000):
        if not todo:
            break
        node = todo.pop()
        if type(node) == "tuple":
            # All children have been evaluated before their parent.
            op, count = node
            if op == "not":
                if count != 1:
                    fail("cfg eval error: not(...) arity mismatch.")
                results.append(not results.pop())
            elif op in _VARIADIC_CFG_OPS:
                values = [results.pop() for _ in range(count)]
                results.append(all(values) if op == "all" else any(values))
            else:
                fail("cfg eval error: unknown op '" + op + "'.")
            continue

        kind = node["kind"]
        if kind == "pred":
            # Only boolean entries represent bare configuration names.
            results.append(ctx.get(node["name"]) == True)
        elif kind == "eq":
            results.append(_eval_eq(ctx, node["key"], node["value"], has_feature))
        else:
            children = node["args"]
            todo.append((kind, len(children)))
            todo.extend(reversed(children))
    if todo:
        fail("cfg eval error: internal traversal did not finish.")
    if len(results) != 1:
        fail("cfg eval error: unexpected result stack size.")
    return results[0]

def cfg_matches(expr, triple, features = []):
    ast, _ = cfg_parse(expr)
    ctx = triple_to_cfg_attrs(triple)
    return cfg_matches_ast(ast, ctx, lambda name: name in features)

def cfg_matches_expr_for_triples(expr, triples, features = []):
    cfg_attrs = [triple_to_cfg_attrs(triple) for triple in triples]
    return cfg_matches_expr_for_cfg_attrs(expr, cfg_attrs, features)

def cfg_matches_expr_for_cfg_attrs(expr, cfg_attrs, features = []):
    if expr.startswith("cfg("):
        ast, uses_feature_cfg = cfg_parse(expr)
        return struct(
            matches = cfg_matches_ast_for_triples(ast, cfg_attrs, features),
            feature_cfg = ast if uses_feature_cfg else None,
        )
    else:
        # Cargo target table keys that aren't cfg(...) are literal triples.
        return struct(
            matches = [cfg_attr["_triple"] for cfg_attr in cfg_attrs if cfg_attr["_triple"] == expr],
            feature_cfg = None,
        )

def cfg_matches_ast_for_triples(ast, cfg_attrs, features = []):
    has_feature = lambda name: name in features
    return [cfg_attr["_triple"] for cfg_attr in cfg_attrs if cfg_matches_ast(ast, cfg_attr, has_feature)]

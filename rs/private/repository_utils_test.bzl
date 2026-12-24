load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":repository_utils.bzl", "render_rustc_flags")

def _branches(rendered):
    return [line.strip() for line in rendered.splitlines() if ": [" in line]

def _render_rustc_flags_impl(ctx):
    env = unittest.begin(ctx)
    gnu = "x86_64-unknown-linux-gnu"
    musl = "x86_64-unknown-linux-musl"
    imac = "riscv32imac-unknown-none-elf"
    imc = "riscv32imc-unknown-none-elf"
    nixos = "x86_64-unknown-nixos-gnu"
    frame = ["-C", "force-frame-pointers=yes"]
    for name, legacy, flags, flags_select, expected in [
        ("order", False, ["-C", "opt-level=2"], {gnu: frame, musl: []}, (["-C", "opt-level=2"], [
            '"@rules_rs//rs/platforms/config:%s": %s,' % (gnu, repr(frame)),
            '"@rules_rs//rs/platforms/config:%s": [],' % musl,
            '"//conditions:default": [],',
        ])),
        ("no platforms", False, ["-C", "opt-level=2"], {}, (["-C", "opt-level=2"], [])),
        ("platform of another hub", False, [], {gnu: frame, nixos: frame}, ([], [
            '"@rules_rs//rs/platforms/config:%s": %s,' % (gnu, repr(frame)),
            '"//conditions:default": [],',
        ])),
        ("only platforms of another hub", False, frame, {nixos: frame}, (frame, [])),
        # Two triples can share a legacy label, or have labels that match the same platforms.
        ("legacy label", True, [], {gnu: ["-lstatic=z", "-g"], musl: ["-lstatic=z"]}, (["-lstatic=z"], [
            '"@rules_rust//rust/platform:%s": ["-g"],' % gnu,
            '"//conditions:default": [],',
        ])),
        ("legacy constraints", True, [], {imac: [], imc: ["-g"]}, ([], [
            '"@rules_rust//rust/platform:%s": ["-g"],' % imc,
            '"//conditions:default": [],',
        ])),
    ]:
        common, rendered = render_rustc_flags(flags, flags_select, [gnu, musl, imac, imc], legacy)
        asserts.equals(env, expected, (common, _branches(rendered)), name)
    return unittest.end(env)

render_rustc_flags_test = unittest.make(_render_rustc_flags_impl)

def repository_utils_tests():
    return unittest.suite("repository_utils_tests", render_rustc_flags_test)

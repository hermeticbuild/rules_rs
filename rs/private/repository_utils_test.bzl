load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":repository_utils.bzl", "render_rustc_flags")

def _branches(rendered):
    return [line.strip() for line in rendered.splitlines() if ": [" in line]

def _render_rustc_flags_impl(ctx):
    env = unittest.begin(ctx)
    gnu = "x86_64-unknown-linux-gnu"
    musl = "x86_64-unknown-linux-musl"
    mac = "x86_64-apple-darwin"
    catalyst = "x86_64-apple-ios-macabi"
    imac = "riscv32imac-unknown-none-elf"
    imc = "riscv32imc-unknown-none-elf"
    default = "//conditions:default"
    opt = ["-C", "opt-level=2"]
    frame = ["-C", "force-frame-pointers=yes"]
    for name, triples, flags, flags_select, expected in [
        ("order", [gnu, musl], opt, {gnu: frame, musl: []}, (opt, {gnu: frame, default: []})),
        ("override", [gnu, musl], opt + ["-C", "opt-level=3"], {gnu: opt, musl: frame}, (opt + ["-C", "opt-level=3"], {gnu: opt, musl: frame, default: ["-C"]})),
        ("shared by some platforms", [gnu, musl], [], {gnu: frame + opt, musl: frame}, ([], {gnu: frame + opt, default: frame})),
        ("same on every platform", [gnu, musl], opt, {gnu: frame, musl: frame}, (opt + frame, {})),
        ("repeated on every platform", [gnu, musl], [], {gnu: opt + frame, musl: opt + frame}, (opt + frame, {})),
        ("different order", [gnu, musl], [], {gnu: ["-A", "-B"], musl: ["-B", "-A"]}, ([], {musl: ["-B", "-A"], default: ["-A", "-B"]})),
        ("no platforms", [gnu, musl], opt, {}, (opt, {})),
        # Catalyst also matches the condition of macOS, so it gets those flags if it has none of its own, and needs no branch.
        ("Catalyst", [mac, catalyst, gnu], [], {mac: frame, catalyst: [], gnu: []}, ([], {mac: frame, default: []})),
        ("Catalyst with shared flags", [mac, catalyst, gnu], opt, {mac: frame, catalyst: opt, gnu: []}, (opt, {mac: frame, default: []})),
        ("Catalyst with its own flags", [mac, catalyst, gnu], [], {mac: frame, catalyst: opt, gnu: []}, ([], {mac: frame, catalyst: opt, default: []})),
        ("Catalyst with another order", [gnu, mac, catalyst], [], {gnu: ["-A", "-B"], mac: ["-B", "-A"], catalyst: ["-A", "-B"]}, ([], {mac: ["-B", "-A"], catalyst: ["-A", "-B"], default: ["-A", "-B"]})),
        ("Catalyst not in the hub", [mac, gnu], [], {mac: frame, gnu: []}, ([], {mac: frame, default: []})),
        # A platform that the hub does not have can be a typo, which only fails to load if it has a branch.
        ("other platform", [gnu], [], {gnu: [], musl: frame}, ([], {musl: frame, default: []})),
        ("other platform with shared flags", [gnu], frame, {gnu: [], musl: frame}, (frame, {})),
    ]:
        common, rendered = render_rustc_flags(flags, flags_select, triples, False)
        expected_branches = {
            '"%s": %s' % (triple if triple == default else "@rules_rs//rs/platforms/config:" + triple, repr(items)): None
            for triple, items in expected[1].items()
        }
        asserts.equals(env, (expected[0], sorted(expected_branches)), (common, sorted([branch.removesuffix(",") for branch in _branches(rendered)])), name)

    # Two triples can share a legacy label, or have labels that match the same platforms.
    for flags_select, expected in [
        ({gnu: ["-lstatic=z", "-g"], musl: ["-lstatic=z"]}, (["-lstatic=z"], [
            '"@rules_rust//rust/platform:%s": ["-g"],' % gnu,
            '"//conditions:default": [],',
        ])),
        ({imac: [], imc: ["-g"]}, ([], [
            '"@rules_rust//rust/platform:%s": ["-g"],' % imc,
            '"//conditions:default": [],',
        ])),
    ]:
        common, rendered = render_rustc_flags([], flags_select, flags_select, True)
        asserts.equals(env, expected, (common, _branches(rendered)))
    return unittest.end(env)

render_rustc_flags_test = unittest.make(_render_rustc_flags_impl)

def repository_utils_tests():
    return unittest.suite("repository_utils_tests", render_rustc_flags_test)

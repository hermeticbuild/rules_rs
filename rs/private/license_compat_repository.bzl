"""Repository rule that maps Cargo license metadata to the available `package_metadata` API.

`rules_rs` keeps `package_metadata` at the version that its consumers can use
without breaking unrelated Bzlmod modules. Recent versions parse SPDX
expressions with `license(expression = ...)`, older versions declare a single
`license_kind(identifier = ...)`. This repository exposes `cargo_license` for
the resolved version so that `rust_crate` works with both.
"""

_SPDX_LIST = Label("@package_metadata//licenses/spdx:licenses.bzl")

_EXPRESSION_DEFS = '''"""License targets from Cargo metadata, for `package_metadata` with expressions."""

load("@package_metadata//licenses:defs.bzl", _license = "license", _license_exception_kind = "license_exception_kind", _license_kind = "license_kind")
load("@package_metadata//licenses/private:expression.bzl", "try_parse_license_expression")
load(":spdx_list.bzl", "EXCEPTIONS", "LICENSES")

_SPDX_IDS = {
    key: data["identifier"]
    for source in [LICENSES, EXCEPTIONS]
    for key, data in source.items()
}

def _custom_ids(tree):
    """Returns the license and exception identifiers of a parsed expression that are not SPDX."""
    licenses = {}
    exceptions = {}
    stack = [tree]
    for _ in range(100000):
        if not stack:
            break
        node = stack.pop()
        if "operands" in node:
            stack.extend(node["operands"])
        elif "license" in node:
            stack.append(node["license"])
            identifier = node["exception"]
            if identifier.lower() not in _SPDX_IDS:
                exceptions[identifier.lower()] = identifier
        elif "id" in node:
            identifier = node["id"]
            if identifier.lower() not in _SPDX_IDS:
                licenses[identifier.lower()] = identifier
    return sorted(licenses.values()), sorted(exceptions.values())

def cargo_license(name, expression, text = None):
    """Declares the license targets of a Cargo package.

    `expression` is the `license` field of the package manifest, in SPDX syntax
    or with Cargo's legacy `/` separator. Returns the label to pass in the
    `attributes` of a `package_metadata` target.
    """
    normalized = expression.replace("/", " OR ")
    parsed = try_parse_license_expression(normalized)
    if "error" in parsed:
        # Cargo does not validate the field. Keep the value readable and do not
        # claim a license that cannot be represented as an expression.
        _license_kind(
            name = name + "_kind",
            identifier = "NOASSERTION",
            full_name = expression,
        )
        _license(name = name, kind = ":" + name + "_kind", text = text)
        return ":" + name

    kinds = []
    license_ids, exception_ids = _custom_ids(parsed)
    for identifier in license_ids:
        kind_name = "{}.cargo_license.{}".format(name, identifier.lower())
        _license_kind(
            name = kind_name,
            identifier = identifier,
            full_name = identifier,
        )
        kinds.append(":" + kind_name)
    for identifier in exception_ids:
        kind_name = "{}.cargo_exception.{}".format(name, identifier.lower())
        _license_exception_kind(
            name = kind_name,
            identifier = identifier,
            full_name = identifier,
        )
        kinds.append(":" + kind_name)

    _license(
        name = name,
        expression = normalized,
        kinds = kinds,
        text = text,
    )
    return ":" + name
'''

_LEGACY_DEFS = '''"""License targets from Cargo metadata, for `package_metadata` without expressions."""

load("@package_metadata//licenses:defs.bzl", _license = "license", _license_kind = "license_kind")

def cargo_license(name, expression, text = None):
    """Declares the license targets of a Cargo package.

    `expression` is the `license` field of the package manifest. Returns the
    label to pass in the `attributes` of a `package_metadata` target.
    """
    _license_kind(
        name = name + "_kind",
        identifier = expression,
        full_name = expression,
    )
    _license(name = name, kind = ":" + name + "_kind", text = text)
    return ":" + name
'''

def _license_compat_repository_impl(rctx):
    rctx.file("BUILD.bazel", "")
    if rctx.path(_SPDX_LIST).exists:
        rctx.file("defs.bzl", _EXPRESSION_DEFS)
        rctx.file(
            "spdx_list.bzl",
            rctx.read(_SPDX_LIST).replace(
                'visibility("//licenses/...")',
                'visibility("public")',
            ),
        )
    else:
        rctx.file("defs.bzl", _LEGACY_DEFS)

license_compat_repository = repository_rule(
    implementation = _license_compat_repository_impl,
)

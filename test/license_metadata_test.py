"""Regression tests for https://github.com/hermeticbuild/rules_rs/issues/280."""

import json
import sys
from pathlib import Path

from python.runfiles import runfiles

_PRECEDENCE = {"OR": 1, "AND": 2, "WITH": 3}


def _render(node, parent=0):
    """Renders a license attribute node back to an SPDX expression."""
    operator = node.get("operator")
    if operator is None:
        identifier = node["kind"]["identifier"]
        return identifier + "+" if node.get("or_later") else identifier
    if operator == "WITH":
        text = "%s WITH %s" % (
            _render(node["operands"][0], _PRECEDENCE["WITH"]),
            node["exception"]["identifier"],
        )
    else:
        text = (" %s " % operator).join(
            _render(operand, _PRECEDENCE[operator]) for operand in node["operands"]
        )
    if _PRECEDENCE[operator] < parent:
        return "(%s)" % text
    return text


def main():
    manifest, purl, expression, *original = sys.argv[1:]
    resolver = runfiles.Create()
    entries = json.loads(Path(resolver.Rlocation(manifest)).read_text())
    files = {entry["path"]: Path(resolver.Rlocation(entry["runfile"])) for entry in entries}
    packages = [
        json.loads(file.read_text())
        for path, file in files.items()
        if path.endswith(".package-metadata.json")
    ]
    matches = [package for package in packages if package["purl"].partition("?")[0] == purl]
    assert len(matches) == 1, (purl, packages)
    attributes = matches[0]["attributes"]
    if not expression:
        assert attributes == {}, attributes
        return
    assert set(attributes) == {"build.bazel.attribute.license"}, attributes
    license_document = json.loads(files[attributes["build.bazel.attribute.license"]].read_text())
    assert _render(license_document["expression"]) == expression, (license_document, expression)
    if original:
        collected_text = files[license_document["text"]].read_bytes()
        original_text = Path(resolver.Rlocation(original[0])).read_bytes()
        assert collected_text == original_text
    else:
        assert "text" not in license_document, license_document


if __name__ == "__main__":
    main()

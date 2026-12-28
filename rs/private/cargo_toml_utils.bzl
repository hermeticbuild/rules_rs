"""Helpers for interpreting decoded Cargo.toml manifests."""

def cargo_toml_is_proc_macro(cargo_toml_json):
    """Whether a decoded Cargo.toml declares a procedural macro library."""
    lib = cargo_toml_json.get("lib", {})
    if lib.get("proc-macro") or lib.get("proc_macro"):
        return True

    crate_types = lib.get("crate-type", lib.get("crate_type", [])) or []
    return "proc-macro" in crate_types

_DEPENDENCY_TABLES = ["dependencies", "build-dependencies", "build_dependencies"]

def _dependency_packages(cargo_toml_json):
    packages = set()
    for tables in [cargo_toml_json] + cargo_toml_json.get("target", {}).values():
        for table in _DEPENDENCY_TABLES:
            for name, spec in tables.get(table, {}).items():
                packages.add(spec.get("package", name) if type(spec) == "dict" else name)
    return packages

def removed_dependencies(cargo_toml_json, patched_cargo_toml_json):
    """Returns the packages that only the unpatched manifest depends on."""
    return _dependency_packages(cargo_toml_json) - _dependency_packages(patched_cargo_toml_json)

def is_removed_dependency(label, removed):
    """Whether a `//<package>-<version>` crate label names one of the removed packages."""
    crate = str(label).rpartition("//")[2].partition(":")[0]
    for package in removed:
        if crate.startswith(package + "-") and crate.removeprefix(package + "-").partition(".")[0].isdigit():
            return True
    return False

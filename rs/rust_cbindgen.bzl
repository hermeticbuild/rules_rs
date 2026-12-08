"""Generate C or C++ headers from Rust targets using cbindgen."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@rules_rust//rust:rust_common.bzl", "CrateInfo")

def _crate_name_and_version(crate_id):
    parts = crate_id.split(" ")
    if len(parts) != 2 or not all(parts):
        fail("expected Cargo package identity 'name version', got {}".format(repr(crate_id)))
    return parts

def _root_path(crate):
    return paths.join(crate.root.path, crate.root_path) if crate.root.is_directory else crate.root.path

def _add_crate_arguments(ctx, args, crate):
    if not ctx.attr.crate_id:
        fail("crate_id is required when deps are specified")
    if ctx.file.src:
        fail("src can only be used without deps")

    crates = {crate.owner: (ctx.attr.crate_id, crate)}
    for target, crate_id in ctx.attr.deps.items():
        dep = target[CrateInfo]
        if dep.owner in crates:
            fail("crate is declared more than once: {}".format(dep.owner))
        crates[dep.owner] = (crate_id, dep)

    packages = []
    lock_packages = []
    roots = []
    sources = []
    for crate_id, info in crates.values():
        name, version = _crate_name_and_version(crate_id)
        src_path = _root_path(info)
        packages.append({
            "name": name,
            "version": version,
            "id": crate_id,
            "dependencies": [],
            "features": {},
            "manifest_path": paths.join(paths.dirname(src_path), "Cargo.toml"),
            "targets": [{
                "name": info.name,
                "kind": ["lib"],
                "src_path": src_path,
            }],
        })
        deps = sorted([
            crates[dep.crate_info.owner][0]
            for dep in info.deps.to_list()
            if dep.crate_info and dep.crate_info.owner in crates
        ])
        lock_packages.append("[[package]]\nname = {}\nversion = {}\ndependencies = {}\n".format(
            json.encode(name),
            json.encode(version),
            json.encode(deps),
        ))
        roots.append(info.root)
        sources.append(info.srcs)

    crate_dir = paths.dirname(_root_path(crate)) or "."
    metadata = ctx.actions.declare_file(ctx.label.name + ".metadata.json")
    ctx.actions.write(metadata, json.encode({
        "packages": packages,
        "version": 1,
        "workspace_root": crate_dir,
    }))

    # cbindgen reads dependency edges separately from source locations.
    # Project the Rust graph it will parse into the lockfile format it expects.
    lock = ctx.actions.declare_file(ctx.label.name + ".cbindgen.lock")
    ctx.actions.write(lock, "\n".join(lock_packages))
    args.add(crate_dir)
    args.add("--crate", _crate_name_and_version(ctx.attr.crate_id)[0])
    args.add("--parse-dependencies")
    args.add("--metadata", metadata)
    args.add("--lockfile", lock)
    return roots + [metadata, lock], sources

def _rust_cbindgen_impl(ctx):
    crate = ctx.attr.rust_target[CrateInfo]
    args = ctx.actions.args()
    if ctx.attr.deps:
        inputs, sources = _add_crate_arguments(ctx, args, crate)
    else:
        args.add(ctx.file.src or _root_path(crate))
        inputs, sources = [ctx.file.src or crate.root], [crate.srcs]

    if ctx.file.config:
        inputs.append(ctx.file.config)
        args.add("--config", ctx.file.config)
    if ctx.attr.language:
        args.add("--lang", ctx.attr.language)
    args.add("--output", ctx.outputs.out)
    ctx.actions.run(
        arguments = [args],
        executable = ctx.executable.cbindgen,
        inputs = depset(inputs, transitive = sources),
        mnemonic = "RustCbindgen",
        outputs = [ctx.outputs.out],
        progress_message = "Generating bindings for %{label}",
    )
    return [DefaultInfo(files = depset([ctx.outputs.out]))]

rust_cbindgen = rule(
    implementation = _rust_cbindgen_impl,
    doc = "Generate a C or C++ header from Rust sources with cbindgen.",
    attrs = {
        "cbindgen": attr.label(
            doc = "The cbindgen CLI executable.",
            cfg = "exec",
            executable = True,
            mandatory = True,
        ),
        "config": attr.label(
            doc = "A cbindgen TOML configuration file. Cargo-based macro expansion is unsupported.",
            allow_single_file = [".toml"],
        ),
        "crate_id": attr.string(
            doc = "The Cargo package name and version, separated by a space. Required with deps.",
        ),
        "deps": attr.label_keyed_string_dict(
            doc = "Rust dependencies for cbindgen to parse, keyed by target with Cargo package name and version as the value. Edges come from the Rust targets.",
            providers = [CrateInfo],
        ),
        "language": attr.string(
            doc = "Override the cbindgen output language.",
            values = ["", "c", "c++"],
        ),
        "out": attr.output(doc = "The generated header.", mandatory = True),
        "rust_target": attr.label(
            doc = "The Rust library or binary to generate bindings for.",
            mandatory = True,
            providers = [CrateInfo],
        ),
        "src": attr.label(
            doc = "An alternate entry source, such as a dedicated bindings module. Only used without deps.",
            allow_single_file = [".rs"],
        ),
    },
)

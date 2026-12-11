"""Miri test rule."""

load("@hermetic_launcher//launcher:lib.bzl", "launcher")
load("@rules_rust//rust/private:providers.bzl", "CrateInfo")
load("//rs/experimental/miri/private:compile.bzl", "add_miri_dependency_args", "miri_compile_aspect", "miri_direct_deps", "miri_process_wrapper_args", "miri_transitive_outputs")
load("//rs/experimental/miri/private:providers.bzl", "MiriCrateInfo")
load("//rs/experimental/miri/private:toolchain.bzl", "MIRI_TOOLCHAIN_TYPE")

def _default_crate_name(label):
    return label.name.replace("-", "_")

def _crate_root(ctx):
    if ctx.file.crate_root:
        return ctx.file.crate_root

    for src in ctx.files.srcs:
        if src.basename in ("main.rs", "lib.rs"):
            return src

    if len(ctx.files.srcs) == 1:
        return ctx.files.srcs[0]

    fail("miri_test requires crate_root when srcs does not contain main.rs or lib.rs")

def _test_crate(ctx):
    """Returns the test crate's sources, root, name and edition.

    With `crate` set, the library's sources are compiled again as the test crate,
    as rust_test(crate = ...) does, so the tests can reach its private items.
    """
    if not ctx.attr.crate:
        if not ctx.files.srcs:
            fail("miri_test requires srcs or crate")
        return struct(
            srcs = ctx.files.srcs,
            root = _crate_root(ctx),
            name = ctx.attr.crate_name or _default_crate_name(ctx.label),
            edition = ctx.attr.edition,
        )

    if ctx.files.srcs:
        fail("miri_test takes srcs or crate, not both")
    lib = ctx.attr.crate[CrateInfo]
    if lib.type not in ("lib", "rlib"):
        fail("miri_test crate must be a library, got {} ({})".format(ctx.attr.crate.label, lib.type))
    return struct(
        srcs = lib.srcs.to_list(),
        root = lib.root,
        name = ctx.attr.crate_name or lib.name,
        edition = lib.edition,
    )

def _test_direct_deps(ctx):
    direct_deps = miri_direct_deps(ctx.attr.deps, ctx.attr.aliases)
    if ctx.attr.crate:
        # The library's own deps are not in ctx.attr.deps. The aspect has already
        # compiled them and resolved their crate names.
        direct_deps = ctx.attr.crate[MiriCrateInfo].target.direct_deps + direct_deps
    return direct_deps

def _extern_arg(dep):
    return ["--extern", "{}={}".format(dep.name, dep.output.short_path)]

def _short_path_dirname(file):
    path = file.short_path
    idx = path.rfind("/")
    return path[:idx] if idx != -1 else "."

def _declare_test_executable(ctx):
    name = ctx.label.name
    if ctx.target_platform_has_constraint(ctx.attr._windows_constraint[platform_common.ConstraintValueInfo]):
        name += ".exe"
    return ctx.actions.declare_file(name)

def _test_crate_args(toolchain, test_crate):
    return [
        "--crate-name",
        test_crate.name,
        "--crate-type",
        "bin",
        "--edition",
        test_crate.edition,
        "--test",
        "--target",
        toolchain.target_triple,
        "--cfg=miri",
    ]

def _emit_miri_check_action(ctx, toolchain, test_crate, crate_args, direct_deps):
    output = ctx.actions.declare_file(ctx.label.name + ".miri_check.rmeta")
    args = ctx.actions.args()
    args.add(test_crate.root)
    args.add_all(crate_args)
    args.add_all([toolchain.miri_sysroot], format_each = "--sysroot=%s", expand_directories = False)
    args.add_all(ctx.attr.rustc_flags)
    add_miri_dependency_args(args, direct_deps)
    args.add(output, format = "--emit=metadata=%s")

    ctx.actions.run(
        executable = toolchain.process_wrapper,
        arguments = miri_process_wrapper_args(ctx, toolchain, [], args),
        env = ctx.attr.env | {
            "MIRI_BE_RUSTC": "target",
            "MIRI_SYSROOT": toolchain.miri_sysroot.path,
            "REPOSITORY_NAME": ctx.label.workspace_name,
        },
        inputs = depset(
            direct = test_crate.srcs + ctx.files.data + [test_crate.root],
            transitive = [toolchain.all_files] + [dep.transitive_inputs for dep in direct_deps],
        ),
        outputs = [output],
        mnemonic = "MiriTestCheck",
        progress_message = "Compiling Miri test %{label}",
        toolchain = MIRI_TOOLCHAIN_TYPE,
    )
    return output

def _miri_runfiles(ctx, toolchain, test_crate, args_file, check_output, direct_deps):
    runfiles = ctx.runfiles(
        files = test_crate.srcs + ctx.files.data + [test_crate.root, args_file, check_output, ctx.executable._runner],
        transitive_files = depset(transitive = [toolchain.all_files] + [dep.transitive_inputs for dep in direct_deps]),
    )
    return runfiles.merge_all(
        [ctx.attr._runner[DefaultInfo].default_runfiles] +
        [data[DefaultInfo].default_runfiles for data in ctx.attr.data if DefaultInfo in data],
    )

def _write_runner_args(ctx, toolchain, test_crate, crate_args, direct_deps):
    args_file = ctx.actions.declare_file(ctx.label.name + ".miri_runner_args")
    args = ctx.actions.args()
    args.set_param_file_format("multiline")
    args.add_all([
        toolchain.miri.short_path,
        "--sysroot",
        toolchain.miri_sysroot.short_path,
        test_crate.root.short_path,
    ])
    args.add_all(crate_args)
    args.add_all(direct_deps, map_each = _extern_arg)
    args.add_all(
        miri_transitive_outputs(direct_deps),
        map_each = _short_path_dirname,
        format_each = "-Ldependency=%s",
        uniquify = True,
    )
    args.add_all(ctx.attr.rustc_flags)
    args.add_all(ctx.attr.miri_flags)
    args.add("--")
    args.add_all(ctx.attr.args)
    ctx.actions.write(args_file, args)
    return args_file

def _launcher_args(ctx, args_file):
    embedded_args, transformed_args = launcher.args_from_entrypoint(ctx.executable._runner)
    embedded_args.append("@" + args_file.short_path)
    return embedded_args, transformed_args

def _miri_test_impl(ctx):
    toolchain = ctx.toolchains[MIRI_TOOLCHAIN_TYPE]
    test_crate = _test_crate(ctx)
    crate_args = _test_crate_args(toolchain, test_crate)
    direct_deps = _test_direct_deps(ctx)
    check_output = _emit_miri_check_action(ctx, toolchain, test_crate, crate_args, direct_deps)
    args_file = _write_runner_args(ctx, toolchain, test_crate, crate_args, direct_deps)

    executable = _declare_test_executable(ctx)
    embedded_args, transformed_args = _launcher_args(ctx, args_file)
    launcher.compile_stub(
        ctx = ctx,
        embedded_args = embedded_args,
        transformed_args = transformed_args,
        output_file = executable,
    )

    return [
        DefaultInfo(
            executable = executable,
            files = depset([executable, check_output]),
            runfiles = _miri_runfiles(ctx, toolchain, test_crate, args_file, check_output, direct_deps),
        ),
        RunEnvironmentInfo(environment = ctx.attr.env),
    ]

miri_test = rule(
    implementation = _miri_test_impl,
    attrs = {
        "crate": attr.label(
            doc = "A Rust library to test, as in rust_test(crate = ...). Its sources are compiled again as the test crate, so the tests can reach its private items. Mutually exclusive with srcs.",
            providers = [CrateInfo],
            aspects = [miri_compile_aspect],
        ),
        "crate_name": attr.string(doc = "Rust crate name. Defaults to the crate's name when crate is set, otherwise the target name with '-' replaced by '_'."),
        "crate_root": attr.label(allow_single_file = [".rs"]),
        "aliases": attr.label_keyed_string_dict(doc = "Remap direct dependencies to another extern crate name."),
        "data": attr.label_list(allow_files = True),
        "deps": attr.label_list(aspects = [miri_compile_aspect]),
        "edition": attr.string(default = "2021"),
        "env": attr.string_dict(doc = "Environment variables set while running Miri."),
        "miri_flags": attr.string_list(doc = "Extra flags passed to the Miri driver."),
        "rustc_flags": attr.string_list(doc = "Extra rustc-compatible flags passed to Miri."),
        "srcs": attr.label_list(allow_files = [".rs"]),
        "_runner": attr.label(
            default = Label("//rs/experimental/miri/private:miri_test_runner"),
            executable = True,
            cfg = "target",
        ),
        "_windows_constraint": attr.label(default = "@platforms//os:windows"),
    },
    test = True,
    toolchains = [
        MIRI_TOOLCHAIN_TYPE,
        launcher.finalizer_toolchain_type,
        launcher.template_toolchain_type,
    ],
)

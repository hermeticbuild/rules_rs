"""Miri compile aspects."""

load("@bazel_skylib//lib:structs.bzl", "structs")
load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")
load("@rules_rust//rust/platform:triple.bzl", _parse_triple = "triple")
load(
    "@rules_rust//rust/private:providers.bzl",
    "BuildInfo",
    "CrateGroupInfo",
    "CrateInfo",
    "DepInfo",
    "DepVariantInfo",
    "TestCrateInfo",
)
load("@rules_rust//rust/private:rustc.bzl", "rustc_compile")
load("@rules_rust//rust/private:utils.bzl", "determine_output_hash")
load("//rs/experimental/miri/private:providers.bzl", "MiriCrateInfo")
load("//rs/experimental/miri/private:toolchain.bzl", "MIRI_SYSROOT_TOOLCHAIN_TYPE", "MIRI_TOOLCHAIN_TYPE")

_CC_TOOLCHAIN_TYPE = "@bazel_tools//tools/cpp:toolchain_type"
_RUST_TOOLCHAIN_TYPE = "@rules_rust//rust:toolchain_type"

def _find_library_dir(rust_srcs):
    for src in rust_srcs:
        if src.path.endswith("/library/Cargo.toml"):
            return src.dirname
    fail("rust_srcs must contain library/Cargo.toml from the Rust source tree")

def _sanitize_for_rustc_metadata(value):
    return "".join([char if char.isalnum() else "_" for char in value.elems()])

def _crate_provider(target):
    if CrateInfo in target:
        return target[CrateInfo]
    if TestCrateInfo in target:
        return target[TestCrateInfo].crate
    return None

def _rustc_files(target, crate):
    env_files = list(crate.rustc_env_files)
    flag_files = []
    if DepInfo not in target:
        return struct(env_files = env_files, flag_files = flag_files)

    dep_env = target[DepInfo].dep_env
    if dep_env:
        env_files.append(dep_env)

    for build_info in target[DepInfo].transitive_build_infos.to_list():
        if build_info.rustc_env:
            env_files.append(build_info.rustc_env)
        if build_info.flags:
            flag_files.append(build_info.flags)

    return struct(env_files = env_files, flag_files = flag_files)

def _alias_for_dep(aliases, dep, dep_crate):
    for candidate in [dep, dep.label, dep_crate.owner]:
        if candidate in aliases:
            return aliases[candidate]
    return dep_crate.name

def miri_direct_deps(deps, aliases):
    """Collect target outputs and extern names for direct Miri dependencies.

    Args:
      deps: Targets annotated by a Miri compile aspect.
      aliases: Crate names keyed by target or label.

    Returns:
      Direct dependencies with their transitive inputs and outputs.
    """
    direct_deps = []
    for dep in deps:
        if MiriCrateInfo not in dep:
            continue
        miri_dep = dep[MiriCrateInfo]
        direct_deps.append(struct(
            name = _alias_for_dep(aliases, dep, miri_dep.crate_info),
            output = miri_dep.target.output,
            transitive_inputs = miri_dep.target.transitive_inputs,
            transitive_outputs = miri_dep.target.transitive_outputs,
        ))
    return direct_deps

def _host_dep_variants(deps, proc_macro_only = False):
    variants = []
    for dep in deps:
        # proc_macro_deps is an exec-configured copy of deps (the rules_rust fork's rust_library
        # passes both), so it also holds the crate's build script. Only its proc-macros belong
        # here; a second BuildInfo makes rustc_compile fail with "Several deps are providing
        # build information".
        if proc_macro_only and MiriCrateInfo not in dep and CrateInfo not in dep:
            continue
        crate_info = None
        dep_info = None
        if MiriCrateInfo in dep:
            if proc_macro_only and dep[MiriCrateInfo].crate_info.type != "proc-macro":
                continue
            host = dep[MiriCrateInfo].host
            crate_info = host.crate_info
            dep_info = host.dep_info
        elif CrateInfo in dep:
            if proc_macro_only and dep[CrateInfo].type != "proc-macro":
                continue
            fail("{} does not provide MiriCrateInfo".format(dep.label))

        if crate_info or BuildInfo in dep or CcInfo in dep or CrateGroupInfo in dep:
            variants.append(DepVariantInfo(
                build_info = dep[BuildInfo] if BuildInfo in dep else None,
                cc_info = dep[CcInfo] if CcInfo in dep else None,
                crate_group_info = dep[CrateGroupInfo] if CrateGroupInfo in dep else None,
                crate_info = crate_info,
                dep_info = dep_info,
            ))
    return variants

def miri_transitive_outputs(direct_deps):
    return depset(transitive = [dep.transitive_outputs for dep in direct_deps])

def _extern_arg(dep):
    return ["--extern", "{}={}".format(dep.name, dep.output.path)]

def _dirname(file):
    return file.dirname

def add_miri_dependency_args(args, direct_deps):
    args.add_all(direct_deps, map_each = _extern_arg)
    args.add_all(
        miri_transitive_outputs(direct_deps),
        map_each = _dirname,
        format_each = "-Ldependency=%s",
        uniquify = True,
    )

def miri_process_wrapper_args(ctx, toolchain, rustc_env_files, miri_args):
    process_wrapper_args = ctx.actions.args()
    process_wrapper_args.add_all(rustc_env_files, before_each = "--env-file")
    process_wrapper_args.add("--subst", "pwd=${pwd}")
    process_wrapper_args.add("--subst", "exec_root=${exec_root}")
    process_wrapper_args.add("--subst", "output_base=${output_base}")

    process_wrapper_args.add("--")
    process_wrapper_args.add(toolchain.miri)
    return [process_wrapper_args, miri_args]

def _rlib_output(ctx, crate, prefix, metadata):
    return ctx.actions.declare_file("{}/{}/lib{}-{}.rlib".format(
        prefix,
        ctx.label.name,
        crate.name,
        metadata,
    ))

def _miri_compile_action(target, ctx, crate, toolchain_type):
    toolchain = ctx.toolchains[toolchain_type]
    building_sysroot = toolchain_type == MIRI_SYSROOT_TOOLCHAIN_TYPE
    metadata = _sanitize_for_rustc_metadata(str(ctx.label))
    output = _rlib_output(ctx, crate, "miri_sysroot" if building_sysroot else "miri", metadata)
    rustc_files = _rustc_files(target, crate)
    aliases = dict(crate.aliases)
    aliases.update(ctx.rule.attr.aliases)
    if DepInfo in target:
        for dep in target[DepInfo].direct_crates.to_list():
            aliases[dep.dep.owner] = dep.name
    direct_deps = miri_direct_deps(ctx.rule.attr.deps, aliases)

    args = ctx.actions.args()
    args.add(crate.root)
    args.add(crate.name, format = "--crate-name=%s")
    args.add(crate.type, format = "--crate-type=%s")
    args.add(crate.edition, format = "--edition=%s")
    args.add(toolchain.target_triple, format = "--target=%s")
    direct_inputs = [crate.root]
    env = crate.rustc_env | {
        "MIRI_BE_RUSTC": "target",
        "REPOSITORY_NAME": ctx.label.workspace_name,
    }
    if building_sysroot:
        args.add("--cfg=miri")
        args.add("-Zforce-unstable-if-unmarked")
        args.add("-Aunexpected_cfgs")
        args.add("-Cdebug-assertions=off")
        args.add("-Coverflow-checks=on")
        args.add("-Cpanic=abort" if crate.name == "panic_abort" else "-Cpanic=unwind")
        env.update({
            "MIRI_CALLED_FROM_SETUP": "1",
            "MIRI_LIB_SRC": _find_library_dir(toolchain.rustc_srcs),
            "MIRI_SYSROOT": output.dirname,
        })
        mnemonic = "MiriSysrootRustc"
        progress_message = "Compiling Rust sysroot crate for Miri %{label}"
    else:
        args.add_all([toolchain.miri_sysroot], format_each = "--sysroot=%s", expand_directories = False)
        args.add("--cfg=miri")
        direct_inputs.append(toolchain.miri_sysroot)
        env["MIRI_SYSROOT"] = toolchain.miri_sysroot.path

        # The crate's own build script: its OUT_DIR, as rustc_compile sets it for the host
        # compile. Its flags and rustc env already come in through _rustc_files.
        for dep in ctx.rule.attr.deps:
            if BuildInfo in dep and dep[BuildInfo].out_dir:
                env["OUT_DIR"] = "${pwd}/" + dep[BuildInfo].out_dir.path
                direct_inputs.append(dep[BuildInfo].out_dir)
        mnemonic = "MiriRustc"
        progress_message = "Compiling Rust dependency for Miri %{label}"

    args.add(metadata, format = "-Cmetadata=%s")
    args.add(metadata, format = "-Cextra-filename=-%s")
    args.add(output, format = "--emit=link=%s")
    args.add_all(ctx.rule.attr.crate_features, before_each = "--cfg", format_each = 'feature="%s"')
    args.add_all(ctx.rule.attr.rustc_flags)
    args.add_all(rustc_files.flag_files, format_each = "@%s")
    add_miri_dependency_args(args, direct_deps)

    transitive_inputs = [dep.transitive_inputs for dep in direct_deps]
    ctx.actions.run(
        executable = toolchain.process_wrapper,
        arguments = miri_process_wrapper_args(ctx, toolchain, rustc_files.env_files, args),
        env = env,
        inputs = depset(
            direct = direct_inputs + rustc_files.env_files + rustc_files.flag_files,
            transitive = [crate.srcs, crate.compile_data, toolchain.all_files] + transitive_inputs,
        ),
        outputs = [output],
        mnemonic = mnemonic,
        progress_message = progress_message,
        toolchain = toolchain_type,
    )

    return struct(
        output = output,
        transitive_inputs = depset([output], transitive = transitive_inputs),
        transitive_outputs = depset([output], transitive = [dep.transitive_outputs for dep in direct_deps]),
    )

def _miri_host_toolchain(toolchain, rust_toolchain):
    parsed_target = _parse_triple(toolchain.exec_triple)

    # The rust_toolchain's flags carry over (structs.to_dict below) and are expanded against
    # its own sysroot, e.g. a -B into its gcc-ld for a proc-macro link, so stage that too.
    compile_files = depset([toolchain.host_miri_sysroot], transitive = [toolchain.all_files, rust_toolchain.sysroot_files])
    fields = structs.to_dict(rust_toolchain)
    fields.update({
        "all_files": compile_files,
        "channel": "nightly",
        "compile_files": compile_files,
        "process_wrapper": toolchain.process_wrapper,
        "rust_std": [],
        "rustc": toolchain.miri,
        "target_abi": parsed_target.abi,
        "target_arch": parsed_target.arch,
        "target_flag_value": toolchain.exec_triple,
        "target_json": None,
        "target_os": parsed_target.system,
        "target_triple": parsed_target,
        "_bootstrapping": False,
        "_toolchain_generated_sysroot": False,
    })
    return struct(**fields)

def _miri_host_crate_info_dict(crate, output, deps, proc_macro_deps):
    crate_info = structs.to_dict(crate)
    crate_info.pop("extra_named_deps")
    crate_info.update({
        "deps": deps,
        "metadata": None,
        "metadata_supports_pipelining": False,
        "output": output,
        "proc_macro_deps": proc_macro_deps,
        "rustc_output": None,
        "rustc_rmeta_output": None,
        "srcs": crate.srcs.to_list(),
    })
    return crate_info

def _miri_host_compile_action(ctx, crate):
    toolchain = ctx.toolchains[MIRI_TOOLCHAIN_TYPE]
    if crate.type == "proc-macro":
        output = ctx.actions.declare_file("miri_host/{}/{}".format(ctx.label.name, crate.output.basename))
        output_hash = determine_output_hash(crate.root, ctx.label)
    else:
        output_hash = _sanitize_for_rustc_metadata(str(ctx.label))
        output = _rlib_output(ctx, crate, "miri_host", output_hash)

    result = rustc_compile(
        ctx = ctx,
        attr = ctx.rule.attr,
        rust_toolchain = _miri_host_toolchain(toolchain, ctx.toolchains[_RUST_TOOLCHAIN_TYPE]),
        tool_file = toolchain.miri,
        toolchain = MIRI_TOOLCHAIN_TYPE,
        crate_info_dict = _miri_host_crate_info_dict(
            crate,
            output,
            _host_dep_variants(ctx.rule.attr.deps),
            _host_dep_variants(ctx.rule.attr.proc_macro_deps, proc_macro_only = True),
        ),
        extra_named_deps = crate.extra_named_deps,
        env = {
            "MIRI_BE_RUSTC": "host",
            "MIRI_SYSROOT": toolchain.host_miri_sysroot.path,
            "REPOSITORY_NAME": ctx.label.workspace_name,
        },
        file = ctx.rule.file,
        files = ctx.rule.files,
        include_coverage = False,
        mnemonic = "MiriHostRustc",
        output_hash = output_hash,
        progress_message = "Compiling Rust host dependency for Miri %{label}",
        rust_flags = [("--sysroot=%s", toolchain.host_miri_sysroot)],
        skip_expanding_rustc_env = True,
    )

    transitive_inputs = [result.compile_inputs]
    if crate.type == "proc-macro":
        transitive_inputs.append(crate.data)

    return struct(
        crate_info = result.crate_info,
        dep_info = result.dep_info,
        output = result.crate_info.output,
        transitive_inputs = depset([result.crate_info.output], transitive = transitive_inputs),
        transitive_outputs = depset([result.crate_info.output], transitive = [result.dep_info.transitive_crate_outputs]),
    )

def _miri_compile_aspect_impl(target, ctx):
    crate = _crate_provider(target)
    if not crate or crate.type not in ("lib", "rlib", "proc-macro"):
        return []

    host = _miri_host_compile_action(ctx, crate)

    # Proc macros run on the host. Other dependencies need target rlibs with MIR.
    compiled = host if crate.type == "proc-macro" else _miri_compile_action(target, ctx, crate, MIRI_TOOLCHAIN_TYPE)
    return [MiriCrateInfo(crate_info = crate, host = host, target = compiled)]

miri_compile_aspect = aspect(
    implementation = _miri_compile_aspect_impl,
    attr_aspects = ["deps", "proc_macro_deps"],
    fragments = ["cpp"],
    toolchains = [
        MIRI_TOOLCHAIN_TYPE,
        _RUST_TOOLCHAIN_TYPE,
        _CC_TOOLCHAIN_TYPE,
    ],
)

def _miri_sysroot_compile_aspect_impl(target, ctx):
    crate = _crate_provider(target)
    if not crate:
        return []

    if crate.type == "proc-macro":
        fail("Miri sysroot build does not support proc-macro crate targets: {}".format(ctx.label))

    if crate.type not in ("lib", "rlib"):
        return []

    compiled = _miri_compile_action(target, ctx, crate, MIRI_SYSROOT_TOOLCHAIN_TYPE)
    return [MiriCrateInfo(crate_info = crate, host = compiled, target = compiled)]

miri_sysroot_compile_aspect = aspect(
    implementation = _miri_sysroot_compile_aspect_impl,
    attr_aspects = ["deps"],
    toolchains = [MIRI_SYSROOT_TOOLCHAIN_TYPE],
)

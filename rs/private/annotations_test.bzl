load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":annotations.bzl", "UNSET_VISIBILITY", "annotation_for", "build_annotation_map")

_TRIPLES = [
    "aarch64-apple-darwin",
    "x86_64-unknown-linux-gnu",
]

def _mod(annotations = [], annotation_selects = []):
    return struct(
        tags = struct(
            annotation = annotations,
            annotation_select = annotation_selects,
        ),
    )

_ANNOTATION_DEFAULTS = {
    "additive_build_file": None,
    "additive_build_file_content": "",
    "allow_build_script_to_detect_nonhermetic_paths": False,
    "build_script_data": [],
    "build_script_env": {},
    "build_script_env_files": [],
    "build_script_tags": [],
    "build_script_toolchains": [],
    "build_script_tools": [],
    "crate_features": [],
    "data": [],
    "deps": [],
    "disable_pipelining": False,
    "extra_aliased_targets": {},
    "gen_binaries": [],
    "gen_build_script": "",
    "link_deps": [],
    "patch_args": [],
    "patch_tool": "",
    "patches": [],
    "rustc_env": {},
    "rustc_flags": [],
    "strip_prefix": "",
    "tags": [],
    "target_compatible_with": [],
    "use_git": False,
    "visibility": [UNSET_VISIBILITY],
    "workspace_cargo_toml": "",
}

_ANNOTATION_SELECT_DEFAULTS = {
    "build_script_data": [],
    "build_script_env": {},
    "build_script_tools": [],
    "crate_features": [],
    "deps": [],
    "link_deps": [],
    "rustc_flags": [],
    "target_compatible_with": [],
}

def _annotation(crate, version = "*", repositories = [], **kwargs):
    values = dict(_ANNOTATION_DEFAULTS)
    values.update(kwargs)
    return struct(crate = crate, repositories = repositories, version = version, **values)

def _annotation_select(crate, triples, version = "*", **kwargs):
    values = dict(_ANNOTATION_SELECT_DEFAULTS)
    values.update(kwargs)
    return struct(crate = crate, repositories = [], triples = triples, version = version, **values)

def _exact_annotation_replaces_wildcard_and_composes_with_select_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotations = [
                _annotation(
                    "example",
                    gen_build_script = "on",
                    link_deps = ["//:wildcard_link_dep"],
                    patches = ["//:wildcard.patch"],
                    use_git = True,
                    workspace_cargo_toml = "crate/Cargo.toml",
                ),
                _annotation(
                    "example",
                    version = "1.0.0",
                    link_deps = ["//:exact_link_dep"],
                    patches = ["//:exact.patch"],
                    rustc_env = {"RUSTC_ENV": "1"},
                ),
            ],
            annotation_selects = [
                _annotation_select(
                    "example",
                    ["x86_64-unknown-linux-gnu"],
                    version = "1.0.0",
                    rustc_flags = ["--cfg=exact"],
                ),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    annotation = annotation_for(annotations, "example", "1.0.0", "repo")
    asserts.equals(env, "auto", annotation.gen_build_script)
    asserts.equals(env, ["//:exact_link_dep"], annotation.link_deps)
    asserts.equals(env, ["//:exact.patch"], annotation.patches)
    asserts.equals(env, "Cargo.toml", annotation.workspace_cargo_toml)
    asserts.false(env, annotation.use_git)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["--cfg=exact"],
    }, annotation.rustc_flags_select)
    asserts.equals(env, {"RUSTC_ENV": "1"}, annotation.rustc_env)

    return unittest.end(env)

def _wildcard_and_exact_select_payloads_compose_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotation_selects = [
                _annotation_select(
                    "example",
                    ["x86_64-unknown-linux-gnu"],
                    build_script_env = {"COMMON": "wildcard", "OVERRIDE": "wildcard"},
                    deps = ["//:wildcard_dep"],
                    link_deps = ["//:wildcard_link_dep"],
                    rustc_flags = ["--cfg=wildcard"],
                    target_compatible_with = ["//:wildcard_constraint"],
                ),
                _annotation_select(
                    "example",
                    ["x86_64-unknown-linux-gnu"],
                    version = "1.0.0",
                    build_script_env = {"EXACT": "exact", "OVERRIDE": "exact"},
                    deps = ["//:exact_dep"],
                    link_deps = ["//:exact_link_dep"],
                    rustc_flags = ["--cfg=exact"],
                    target_compatible_with = ["//:exact_constraint"],
                ),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    annotation = annotation_for(annotations, "example", "1.0.0", "repo")
    asserts.equals(env, {
        "COMMON": "wildcard",
        "EXACT": "exact",
        "OVERRIDE": "exact",
    }, json.decode(annotation.build_script_env_select["x86_64-unknown-linux-gnu"]))
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["--cfg=wildcard", "--cfg=exact"],
    }, annotation.rustc_flags_select)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["//:wildcard_dep", "//:exact_dep"],
    }, annotation.deps_select)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["//:wildcard_link_dep", "//:exact_link_dep"],
    }, annotation.link_deps_select)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["//:wildcard_constraint", "//:exact_constraint"],
    }, annotation.target_compatible_with_select)

    return unittest.end(env)

def _wildcard_select_composes_with_exact_annotation_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotations = [
                _annotation(
                    "example",
                    version = "1.0.0",
                    patches = ["//:exact.patch"],
                ),
            ],
            annotation_selects = [
                _annotation_select(
                    "example",
                    ["x86_64-unknown-linux-gnu"],
                    rustc_flags = ["--cfg=wildcard"],
                ),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    annotation = annotation_for(annotations, "example", "1.0.0", "repo")
    asserts.equals(env, ["//:exact.patch"], annotation.patches)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["--cfg=wildcard"],
    }, annotation.rustc_flags_select)

    return unittest.end(env)

def _selected_windows_gnullvm_annotation_keeps_implicit_values_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotation_selects = [
                _annotation_select(
                    "windows_x86_64_gnullvm",
                    ["x86_64-unknown-linux-gnu"],
                    rustc_flags = ["--cfg=selected"],
                ),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    annotation = annotation_for(annotations, "windows_x86_64_gnullvm", "0.53.0", "repo")
    asserts.equals(env, "off", annotation.gen_build_script)
    asserts.equals(env, ["@repo//windows_x86_64_gnullvm_import_lib-0.53.0"], annotation.deps)
    asserts.equals(env, {"windows_x86_64_gnullvm_import_lib": "windows_import_lib"}, annotation.extra_aliased_targets)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["--cfg=selected"],
    }, annotation.rustc_flags_select)

    return unittest.end(env)

def _visibility_uses_annotation_selection_impl(ctx):
    env = unittest.begin(ctx)
    public = [Label("//visibility:public")]
    private = [Label("//visibility:private")]
    allowed = [Label("//rs/private:__pkg__")]
    mod = _mod(
        annotations = [
            _annotation("example", visibility = private, repositories = ["repo"]),
            _annotation("example", version = "1.0.0", visibility = allowed, repositories = ["repo"]),
            _annotation("empty", visibility = []),
        ],
        annotation_selects = [_annotation_select("example", _TRIPLES, version = "2.0.0", rustc_flags = ["--cfg=example"])],
    )
    annotations = build_annotation_map(mod, "repo", _TRIPLES)
    asserts.equals(env, allowed, annotation_for(annotations, "example", "1.0.0", "repo").visibility)
    asserts.equals(env, private, annotation_for(annotations, "example", "2.0.0", "repo").visibility)
    asserts.equals(env, private, annotation_for(annotations, "example", "3.0.0", "repo").visibility)
    asserts.equals(env, [], annotation_for(annotations, "empty", "1.0.0", "repo").visibility)
    asserts.equals(env, public, annotation_for(annotations, "unannotated", "1.0.0", "repo").visibility)
    other = build_annotation_map(mod, "other", _TRIPLES)
    asserts.equals(env, public, annotation_for(other, "example", "1.0.0", "other").visibility)
    return unittest.end(env)

def _crate_wildcard_annotation_merges_under_crate_annotation_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotations = [
                _annotation(
                    "*",
                    build_script_env = {"CFLAGS": "wildcard", "HOST_CC": "cc"},
                    build_script_toolchains = ["//:cc_env"],
                ),
                _annotation(
                    "example",
                    build_script_env = {"CFLAGS": "example"},
                    patches = ["//:example.patch"],
                ),
            ],
            annotation_selects = [
                _annotation_select(
                    "*",
                    ["aarch64-apple-darwin"],
                    build_script_env = {"MACOSX_DEPLOYMENT_TARGET": "11.0"},
                ),
                _annotation_select(
                    "example",
                    ["x86_64-unknown-linux-gnu"],
                    build_script_tools = ["//:tool"],
                ),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    annotation = annotation_for(annotations, "example", "1.0.0", "repo")
    asserts.equals(env, {"CFLAGS": "example", "HOST_CC": "cc"}, annotation.build_script_env)
    asserts.equals(env, ["//:cc_env"], [str(label) for label in annotation.build_script_toolchains])
    asserts.equals(env, ["//:example.patch"], annotation.patches)
    asserts.equals(env, {
        "aarch64-apple-darwin": [],
        "x86_64-unknown-linux-gnu": ["//:tool"],
    }, annotation.build_script_tools_select)
    asserts.equals(env, {"aarch64-apple-darwin": {"MACOSX_DEPLOYMENT_TARGET": "11.0"}}, {
        triple: json.decode(value)
        for triple, value in annotation.build_script_env_select.items()
    })

    unannotated = annotation_for(annotations, "other", "1.0.0", "repo")
    asserts.equals(env, {"CFLAGS": "wildcard", "HOST_CC": "cc"}, unannotated.build_script_env)
    asserts.equals(env, ["//:cc_env"], [str(label) for label in unannotated.build_script_toolchains])
    return unittest.end(env)

def _crate_annotation_single_values_layer_over_wildcard_impl(ctx):
    env = unittest.begin(ctx)
    public = [Label("//visibility:public")]
    private = [Label("//visibility:private")]
    wildcard_values = dict(
        allow_build_script_to_detect_nonhermetic_paths = True,
        disable_pipelining = True,
        gen_build_script = "off",
        patch_tool = "gpatch",
        use_git = True,
        visibility = private,
        workspace_cargo_toml = "crates/Cargo.toml",
    )
    annotations = build_annotation_map(
        _mod(annotations = [
            _annotation("*", **wildcard_values),
            _annotation("inherits", patches = ["//:inherits.patch"]),
            _annotation(
                "explicit",
                gen_build_script = "auto",
                visibility = public,
                workspace_cargo_toml = "Cargo.toml",
            ),
            _annotation("empty_visibility", visibility = []),
        ]),
        "repo",
        _TRIPLES,
    )

    for crate in ["inherits", "unannotated"]:
        annotation = annotation_for(annotations, crate, "1.0.0", "repo")
        asserts.true(env, annotation.allow_build_script_to_detect_nonhermetic_paths)
        asserts.true(env, annotation.disable_pipelining)
        asserts.equals(env, "off", annotation.gen_build_script)
        asserts.equals(env, "gpatch", annotation.patch_tool)
        asserts.true(env, annotation.use_git)
        asserts.equals(env, private, annotation.visibility)
        asserts.equals(env, "crates/Cargo.toml", annotation.workspace_cargo_toml)

    explicit = annotation_for(annotations, "explicit", "1.0.0", "repo")
    asserts.true(env, explicit.allow_build_script_to_detect_nonhermetic_paths)
    asserts.true(env, explicit.disable_pipelining)
    asserts.equals(env, "auto", explicit.gen_build_script)
    asserts.true(env, explicit.use_git)
    asserts.equals(env, public, explicit.visibility)
    asserts.equals(env, "Cargo.toml", explicit.workspace_cargo_toml)

    asserts.equals(env, [], annotation_for(annotations, "empty_visibility", "1.0.0", "repo").visibility)
    return unittest.end(env)

def _unset_single_values_use_defaults_impl(ctx):
    env = unittest.begin(ctx)
    annotations = build_annotation_map(
        _mod(
            annotations = [
                _annotation("*", patches = ["//:wildcard.patch"]),
                _annotation("example", patches = ["//:example.patch"]),
                _annotation("flagged", disable_pipelining = True, use_git = True),
            ],
            annotation_selects = [
                _annotation_select("selected", ["x86_64-unknown-linux-gnu"], deps = ["//:dep"]),
            ],
        ),
        "repo",
        _TRIPLES,
    )

    for crate in ["example", "selected", "unannotated"]:
        annotation = annotation_for(annotations, crate, "1.0.0", "repo")
        asserts.false(env, annotation.allow_build_script_to_detect_nonhermetic_paths)
        asserts.false(env, annotation.disable_pipelining)
        asserts.equals(env, "auto", annotation.gen_build_script)
        asserts.false(env, annotation.use_git)
        asserts.equals(env, [Label("//visibility:public")], annotation.visibility)
        asserts.equals(env, "Cargo.toml", annotation.workspace_cargo_toml)

    flagged = annotation_for(annotations, "flagged", "1.0.0", "repo")
    asserts.false(env, flagged.allow_build_script_to_detect_nonhermetic_paths)
    asserts.true(env, flagged.disable_pipelining)
    asserts.true(env, flagged.use_git)

    no_wildcard = build_annotation_map(_mod(annotations = [_annotation("example")]), "repo", _TRIPLES)
    annotation = annotation_for(no_wildcard, "example", "1.0.0", "repo")
    asserts.false(env, annotation.disable_pipelining)
    asserts.equals(env, "auto", annotation.gen_build_script)
    asserts.equals(env, [Label("//visibility:public")], annotation.visibility)
    asserts.equals(env, "Cargo.toml", annotation.workspace_cargo_toml)
    return unittest.end(env)

visibility_uses_annotation_selection_test = unittest.make(_visibility_uses_annotation_selection_impl)
crate_wildcard_annotation_merges_under_crate_annotation_test = unittest.make(_crate_wildcard_annotation_merges_under_crate_annotation_impl)
crate_annotation_single_values_layer_over_wildcard_test = unittest.make(_crate_annotation_single_values_layer_over_wildcard_impl)
unset_single_values_use_defaults_test = unittest.make(_unset_single_values_use_defaults_impl)

exact_annotation_replaces_wildcard_and_composes_with_select_test = unittest.make(_exact_annotation_replaces_wildcard_and_composes_with_select_impl)
wildcard_and_exact_select_payloads_compose_test = unittest.make(_wildcard_and_exact_select_payloads_compose_impl)
wildcard_select_composes_with_exact_annotation_test = unittest.make(_wildcard_select_composes_with_exact_annotation_impl)
selected_windows_gnullvm_annotation_keeps_implicit_values_test = unittest.make(_selected_windows_gnullvm_annotation_keeps_implicit_values_impl)

def annotations_tests():
    return unittest.suite(
        "annotations_tests",
        visibility_uses_annotation_selection_test,
        crate_wildcard_annotation_merges_under_crate_annotation_test,
        crate_annotation_single_values_layer_over_wildcard_test,
        unset_single_values_use_defaults_test,
        exact_annotation_replaces_wildcard_and_composes_with_select_test,
        wildcard_and_exact_select_payloads_compose_test,
        wildcard_select_composes_with_exact_annotation_test,
        selected_windows_gnullvm_annotation_keeps_implicit_values_test,
    )

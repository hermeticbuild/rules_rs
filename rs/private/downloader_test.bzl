"""Git metadata scratch paths (issue #276)."""

load("@bazel_skylib//lib:unittest.bzl", "asserts", "unittest")
load(":downloader.bzl", "new_downloader_state", "start_github_download")

def _git_manifest_downloads_impl(ctx):
    env = unittest.begin(ctx)
    state = new_downloader_state()
    files = {}
    outputs = []

    def download(url, output, allow_fail, block):
        outputs.append(output)

        # Model a case-insensitive filesystem and distinct manifest contents.
        files[output.lower()] = url.rsplit("/", 2)[-2]

    mctx = struct(download = download)
    for member in ["Parser", "parser", "Parser"]:
        manifest = "long-directory/" * 40 + member + "/Cargo.toml"
        start_github_download(mctx, state, {
            "git_source": ("https://github.com/org/repo", "rev"),
            "annotation": struct(workspace_cargo_toml = manifest),
        })

    asserts.equals(env, ["Parser", "parser"], [files[path.lower()] for path in outputs])
    for path in outputs:
        asserts.true(env, len(path) < 64, path)
    return unittest.end(env)

git_manifest_downloads_test = unittest.make(_git_manifest_downloads_impl)

def downloader_tests():
    unittest.suite("downloader_tests", git_manifest_downloads_test)

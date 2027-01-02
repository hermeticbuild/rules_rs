load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load(":unlabeled_member.bzl", "unlabeled_member")

def _unlabeled_member_failure_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "Set workspace_member_labels[\"codec\"]")
    return analysistest.end(env)

_unlabeled_member_failure_test = analysistest.make(_unlabeled_member_failure_impl, expect_failure = True)

def unlabeled_member_tests():
    unlabeled_member(
        name = "unlabeled_codec",
        member = "codec",
    )
    _unlabeled_member_failure_test(
        name = "unlabeled_member_test",
        target_under_test = ":unlabeled_codec",
    )

"""A target for a workspace member that has no label in a hub with `root_features`."""

def _unlabeled_member_impl(ctx):
    fail("This hub depends on the workspace member %s. Set workspace_member_labels[%r] to a target built with the features of the hub" % (ctx.attr.member, ctx.attr.member))

_unlabeled_member = rule(
    implementation = _unlabeled_member_impl,
    attrs = {"member": attr.string(mandatory = True)},
)

def unlabeled_member(name, member):
    _unlabeled_member(
        name = name,
        member = member,
        tags = ["manual"],
        visibility = ["//visibility:public"],
    )

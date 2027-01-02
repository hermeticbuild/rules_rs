"""Checks the records that examples() returns."""

def verify_examples(actual, expected):
    if actual != expected:
        fail("Expected examples %s, got %s" % (expected, actual))

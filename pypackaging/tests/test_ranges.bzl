"""Tests for ranges.bzl and specifiers.to_ranges.

The conformance tests compare the ranges with `packaging`, see
`test_packaging_conformance.bzl`.
"""

# buildifier: disable=bzl-visibility
load("//pypackaging/private/ranges:ranges.bzl", "ranges")

# buildifier: disable=bzl-visibility
load("//pypackaging/private/specifiers:specifiers.bzl", "specifiers")

# buildifier: disable=bzl-visibility
load("//pypackaging/private/version:version.bzl", "version")
load(":test_helpers.bzl", "unit_test_suite")

def _to_ranges(spec):
    return specifiers.to_ranges(specifiers.parse(spec))

def _test_to_ranges_impl(env, _target):
    # A release and its local versions, but not its post-releases.
    got = _to_ranges("==3.13")
    for v, want in [
        ("3.12.9", False),
        ("3.13rc1", False),
        ("3.13", True),
        ("3.13.0+local", True),
        ("3.13.post1", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(got, v)).equals(want)

    # Strings that are not versions are in no range.
    env.expect.that_bool(ranges.contains(ranges.FULL, "not a version")).equals(False)
    env.expect.that_bool(ranges.contains(ranges.FULL, version.parse("1.0"))).equals(True)
    env.expect.that_bool(ranges.contains([], "1.0")).equals(False)

    # `===` compares strings, not versions.
    env.expect.that_bool(_to_ranges("===3.13") == None).equals(True)

    # Specifier structs that were not created by parse.
    spec = struct(operator = ">=", version = "3.13")
    env.expect.that_bool(specifiers.to_ranges(spec) == _to_ranges(">=3.13")).equals(True)

def _test_try_parse_impl(env, _target):
    # The specifiers that packaging rejects.
    for spec in ["<3.13+local", "<foo", "==3.13rc1.*", ">=3.13.*", "~=3", "3.13"]:
        env.expect.where(spec = spec).that_bool(specifiers.try_parse(spec) == None).equals(True)

    spec = specifiers.try_parse(" >= 3.13 ")
    env.expect.that_str(spec.operator).equals(">=")
    env.expect.that_str(spec.version).equals("3.13")

def _test_single_representation_impl(env, _target):
    # The same set of versions always has the same range.
    for spec, other in [
        ("<3.13.0rc1", ">=3.13.0rc1"),
        ("==3.13", "!=3.13"),
        ("==3.13.*", "!=3.13.*"),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.union(_to_ranges(spec), _to_ranges(other)) == ranges.FULL,
        ).equals(True)
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.intersection(_to_ranges(spec), _to_ranges(other)) == [],
        ).equals(True)
        env.expect.where(spec = spec).that_bool(
            ranges.complement(_to_ranges(spec)) == _to_ranges(other),
        ).equals(True)

    for spec, other, want in [
        ("<3.13", "<3.13.0", True),
        ("==3", "==3.0.0", True),
        # `~=` does not match the pre-releases of `3.13.0`.
        ("~=3.13.0", "==3.13.*", False),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            _to_ranges(spec) == _to_ranges(other),
        ).equals(want)

    compatible = ranges.intersection(_to_ranges(">=3.13.0"), _to_ranges("==3.13.*"))
    env.expect.that_bool(_to_ranges("~=3.13.0") == compatible).equals(True)

    # Neither `<=3.13` nor `>3.13` matches the post-releases of `3.13`.
    env.expect.that_bool(ranges.complement(_to_ranges(">3.13")) == _to_ranges("<=3.13")).equals(False)

    env.expect.that_bool(ranges.complement(ranges.FULL) == []).equals(True)
    env.expect.that_bool(ranges.complement([]) == ranges.FULL).equals(True)

def _test_is_subset_impl(env, _target):
    for spec, other, want in [
        ("<3.13", "<3.13.0rc1", True),
        ("<3.13.0rc1", "<3.13", False),
        ("==3.13", "<=3.13", True),
        ("==3.13", "==3.13.*", True),
        ("==3.13.0+local", "==3.13", True),
        (">3.13", ">=3.13", True),
        (">=3.13", ">3.13", False),
        ("~=3.13.0", "==3.13.*", True),
    ]:
        env.expect.where(spec = spec, other = other).that_bool(
            ranges.is_subset(_to_ranges(spec), _to_ranges(other)),
        ).equals(want)

    env.expect.that_bool(ranges.is_subset([], _to_ranges("==3.13"))).equals(True)
    env.expect.that_bool(ranges.is_subset(_to_ranges("==3.13"), ranges.FULL)).equals(True)

def _test_combine_impl(env, _target):
    # >=3.9,<3.13 and ==3.10.* or ==3.12.*
    supported = ranges.intersection(_to_ranges(">=3.9"), _to_ranges("<3.13"))
    selected = ranges.union(_to_ranges("==3.10.*"), _to_ranges("==3.12.*"))
    both = ranges.intersection(supported, selected)
    for v, want in [
        ("3.9", False),
        ("3.10.4", True),
        ("3.11", False),
        ("3.12.0", True),
        ("3.13rc1", False),
    ]:
        env.expect.where(version = v).that_bool(ranges.contains(both, v)).equals(want)
    env.expect.that_int(len(both)).equals(2)
    env.expect.that_bool(ranges.is_subset(both, supported)).equals(True)

def ranges_test_suite(name):
    unit_test_suite(
        name = name,
        tests = {
            "test_ranges_combine": _test_combine_impl,
            "test_ranges_is_subset": _test_is_subset_impl,
            "test_ranges_single_representation": _test_single_representation_impl,
            "test_specifier_to_ranges": _test_to_ranges_impl,
            "test_specifier_try_parse": _test_try_parse_impl,
        },
    )

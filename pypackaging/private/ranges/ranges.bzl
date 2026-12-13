"""The sets of PEP 440 versions that version specifiers match.

Not in pypa/packaging. A range is a sorted list of disjoint segments, each a
`(lower, lower_inclusive, upper, upper_inclusive)` tuple, where the bounds
are compared with the `key` of versions and `None` means unbounded. A range
contains the same versions as the specifier that it was created from with
`contains(spec, version, prereleases = True)`, which is how the environment
markers compare versions.

Some specifiers have bounds between versions, e.g. `<3.13` is below all the
pre-releases of `3.13`. Such bounds are keys that no version has, made by
changing the suffix of the key of the version, so they depend on the layout
of the keys made by `_cmpkey` in version.bzl: `(epoch, release, suffix[,
local])`, where the suffix is a tuple of six ints that starts with the rank
of the pre-release, its number and the rank of the post-release. These
bounds are always inclusive as lower bounds and exclusive as upper bounds,
so that a range has a single representation and ranges can be compared with
`==`.
"""

load("//pypackaging/private/version:version.bzl", "try_parse_version")

visibility(["//", "//pypackaging/..."])

# A suffix below the suffix of every version, e.g. `3.13.dev0`, because the
# ranks of the pre-releases are at least -1.
_MIN_SUFFIX = (-2,)

# Appended to a suffix, or to its pre-release part, to sort above all the
# suffixes that start with it, because a longer tuple sorts above its prefix
# and the rank of the post-release is at most 1.
_MAX_RANK = 2

_FULL = [(None, False, None, False)]

def _trim(release):
    """Drops the trailing zeros of a release, like the version keys do."""
    for i in range(len(release), 0, -1):
        if release[i - 1] != 0:
            return release[:i]
    return ()

def _prefix(epoch, release):
    """Returns the range of `==release.*`.

    Args:
        epoch: The epoch.
        release: The release tuple to match.

    Returns:
        The range of the versions whose release, padded with zeros, starts
        with `release`, including their pre-, post- and local versions.
    """
    following = release[:-1] + (release[-1] + 1,)
    return [(
        (epoch, _trim(release), _MIN_SUFFIX),
        True,
        (epoch, following, _MIN_SUFFIX),
        False,
    )]

def _equal(v, wildcard):
    """Returns the range of `==v` or of `==v.*`."""
    if wildcard:
        return _prefix(v.epoch, v.release)
    if v.local != None:
        return [(v.key, True, v.key, True)]

    # Up to and including the local versions of `v`.
    epoch, release, suffix = v.key
    return [(v.key, True, (epoch, release, suffix + (_MAX_RANK,)), False)]

def specifier_ranges(operator, v, wildcard):
    """Returns the range of a valid specifier.

    Internal helper for `specifiers.to_ranges`; not part of the public API.

    Args:
        operator: The operator of the specifier, other than `===`.
        v: The parsed version of the specifier, without the `.*` suffix.
        wildcard: Whether the version of the specifier ends with `.*`.

    Returns:
        The range of the specifier.
    """
    if operator == "==":
        return _equal(v, wildcard)
    if operator == "!=":
        return _complement(_equal(v, wildcard))

    epoch, release, suffix = v.key
    if operator == ">=":
        return [(v.key, True, None, False)]
    if operator == "<=":
        return [(None, False, (epoch, release, suffix + (_MAX_RANK,)), False)]
    if operator == ">":
        # Above the post-releases of `v`, unless `v` is a post- or a
        # development release, and above the local versions of `v`.
        lower = (epoch, release, suffix[:2] + (_MAX_RANK,))
        if v.is_postrelease or v.dev:
            lower = (epoch, release, suffix + (_MAX_RANK,))
        return [(lower, True, None, False)]
    if operator == "<":
        # Below the pre-releases of `v`, or of its post-release, unless `v`
        # is a pre-release.
        upper = (epoch, release, _MIN_SUFFIX)
        if v.is_prerelease:
            upper = v.key
        elif v.post:
            upper = (epoch, release, suffix[:4] + (-1,))
        return [(None, False, upper, False)]
    if operator == "~=":
        return _intersection(
            [(v.key, True, None, False)],
            _prefix(epoch, v.release[:-1]),
        )
    fail("Invalid specifier: unknown operator {}".format(operator))

def _lower_key(segment):
    """Returns the key to sort the segments by their lower bounds."""
    if segment[0] == None:
        return (0,)
    return (1, segment[0], 0 if segment[1] else 1)

def _is_tighter(bound, inclusive, other, other_inclusive, direction):
    """Checks if a bound allows fewer versions than another one.

    Args:
        bound: The key of the bound, `None` if unbounded.
        inclusive: Whether the bound is inclusive.
        other: The key of the other bound of the same side.
        other_inclusive: Whether the other bound is inclusive.
        direction: `1` for the lower bounds and `-1` for the upper bounds.

    Returns:
        True if `bound` is tighter than `other`.
    """
    if bound == None:
        return False
    if other == None:
        return True
    if bound == other:
        return other_inclusive and not inclusive
    if direction > 0:
        return bound > other
    return bound < other

def _has_gap(upper, upper_inclusive, lower, lower_inclusive):
    """Checks if there are versions between an upper and a lower bound."""
    if upper == None or lower == None:
        return False
    if lower == upper:
        return not (upper_inclusive or lower_inclusive)
    return lower > upper

def _is_empty(lower, lower_inclusive, upper, upper_inclusive):
    """Checks if there are no versions between a lower and an upper bound."""
    if lower == None or upper == None:
        return False
    if lower == upper:
        return not (lower_inclusive and upper_inclusive)
    return lower > upper

def _union(left, right):
    """Returns the versions that are in either of two ranges.

    Args:
        left: A range, see `specifiers.to_ranges`.
        right: Another range.

    Returns:
        The union of the ranges.
    """
    result = []
    for segment in sorted(left + right, key = _lower_key):
        if result:
            last = result[-1]
            if not _has_gap(last[2], last[3], segment[0], segment[1]):
                if _is_tighter(last[2], last[3], segment[2], segment[3], -1):
                    result[-1] = last[:2] + segment[2:]
                continue
        result.append(segment)
    return result

def _intersection(left, right):
    """Returns the versions that are in both of two ranges.

    Args:
        left: A range, see `specifiers.to_ranges`.
        right: Another range.

    Returns:
        The intersection of the ranges.
    """
    result = []
    for segment in left:
        for lower, lower_inclusive, upper, upper_inclusive in right:
            if _is_tighter(segment[0], segment[1], lower, lower_inclusive, 1):
                lower, lower_inclusive = segment[0], segment[1]
            if _is_tighter(segment[2], segment[3], upper, upper_inclusive, -1):
                upper, upper_inclusive = segment[2], segment[3]
            if not _is_empty(lower, lower_inclusive, upper, upper_inclusive):
                result.append((lower, lower_inclusive, upper, upper_inclusive))
    return result

def _complement(range):
    """Returns the versions that are not in a range.

    Args:
        range: A range, see `specifiers.to_ranges`.

    Returns:
        The complement of the range.
    """
    result = []
    lower, lower_inclusive = None, False
    for segment in range:
        if segment[0] != None:
            result.append((lower, lower_inclusive, segment[0], not segment[1]))
        if segment[2] == None:
            return result
        lower, lower_inclusive = segment[2], not segment[3]
    result.append((lower, lower_inclusive, None, False))
    return result

def _contains(range, version):
    """Checks if a version is in a range.

    Args:
        range: A range, see `specifiers.to_ranges`.
        version: The version to check: a string or a struct returned by
            `version.parse`. A string that is not a valid PEP 440 version is
            in no range.

    Returns:
        True if the range contains the version, False otherwise.
    """
    if type(version) == "string":
        version = try_parse_version(version)
        if version == None:
            return False
    key = version.key
    return bool(_intersection(range, [(key, True, key, True)]))

def _is_subset(left, right):
    """Checks if all the versions of a range are in another range.

    Args:
        left: A range, see `specifiers.to_ranges`.
        right: Another range.

    Returns:
        True if `left` is a subset of `right`, False otherwise.
    """
    return not _intersection(left, _complement(right))

ranges = struct(
    FULL = _FULL,
    complement = _complement,
    contains = _contains,
    intersection = _intersection,
    is_subset = _is_subset,
    union = _union,
)

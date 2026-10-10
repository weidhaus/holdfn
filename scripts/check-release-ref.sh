#!/usr/bin/env bash
#
# Refuse to release from a ref that is missing a commit the release depends on.
# This is a release-time gate, not a merge-time one: the check has to fail
# closed on the exact ref about to be cut, not on a branch upstream of it.
#
# WEI-90 (bc8d593) stops the licence seal covering bytes that were never
# actually stored, so a release built without it is unsafe to ship even if
# everything else about the ref looks fine.
#
# WEI-80 (0b40d01) is the gate that refuses to bundle a Release build while
# the Polar ids are still placeholders. A ref without it still builds green,
# but the gate is absent from the binary, so "the release gate passes" cannot
# be checked at all on that build (WEI-207).
#
# 937b9a6 signs Developer ID builds with the team-pinned designated
# requirement. A build without it carries an identifier-only requirement, and
# Sparkle and TCC then trust any code that claims our identifier.
#
#   RELEASE_REF=origin/main ./scripts/check-release-ref.sh
#   ./scripts/check-release-ref.sh v1.2.0
#
set -euo pipefail

RELEASE_REF="${1:-${RELEASE_REF:-}}"
if [ -z "$RELEASE_REF" ]; then
    echo "usage: RELEASE_REF=<ref> $0, or $0 <ref>" >&2
    exit 1
fi

REQUIRED="bc8d593 WEI-90 licence-seal fix
0b40d01 WEI-80 release gate
937b9a6 team-pinned designated requirement"

missing=0
while read -r sha label; do
    if git merge-base --is-ancestor "$sha" "$RELEASE_REF"; then
        echo "ok: $RELEASE_REF carries the $label ($sha)"
    else
        echo "refusing: release ref '$RELEASE_REF' is missing the $label ($sha)"
        missing=1
    fi
done <<< "$REQUIRED"

exit "$missing"

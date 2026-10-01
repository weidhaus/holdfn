#!/usr/bin/env bash
#
# Refuse to release from a ref that is missing the licence-seal fix
# (WEI-90, commit bc8d593). That commit is the thing that stops the licence
# seal covering bytes that were never actually stored, so a release built
# without it is unsafe to ship even if everything else about the ref looks
# fine. This is a release-time gate, not a merge-time one: the check has to
# fail closed on the exact ref about to be cut, not on a branch upstream of it.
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

LICENCE_SEAL_FIX="bc8d593"

git merge-base --is-ancestor "$LICENCE_SEAL_FIX" "$RELEASE_REF" \
    || { echo "refusing: release ref '$RELEASE_REF' is missing the WEI-90 licence-seal fix ($LICENCE_SEAL_FIX)"; exit 1; }

echo "ok: $RELEASE_REF carries the licence-seal fix ($LICENCE_SEAL_FIX)"

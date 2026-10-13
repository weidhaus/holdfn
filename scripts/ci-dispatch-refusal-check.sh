#!/usr/bin/env bash
#
# Tell a GitHub Actions job that was refused at dispatch apart from one that
# actually ran and failed. Both show up as a red "failure" check, but only
# one of them means the code is broken.
#
# WEI-401: GitHub Actions went account-wide dark on 2026-10-11 because of a
# billing problem (failed payment or spending limit). Every job was refused
# before a single step ran, but the check still reported "failure", so it
# looked exactly like a real test regression. That outage ran for two days
# before anyone noticed, because nothing distinguished the two cases.
#
# The signature a refused-at-dispatch job leaves behind, confirmed against
# the WEI-401 runs: the job has zero recorded steps, and start/completion
# are under 5 seconds apart. A real test failure always has at least one
# step and almost never completes in under 5 seconds.
#
# Usage:
#   ./scripts/ci-dispatch-refusal-check.sh --repo weidhaus/aviary [--limit 10]
#
# Exit codes:
#   0  no refused-at-dispatch runs found among the checked runs
#   2  at least one refused-at-dispatch run found (real alert condition)
#   1  usage error, or `gh` could not be reached
#
# Requires: gh (authenticated), jq.

set -euo pipefail

REPO=""
LIMIT=10
MAX_REFUSAL_SECONDS=5

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --limit) LIMIT="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [ -z "$REPO" ]; then
  echo "usage: $0 --repo <owner/repo> [--limit N]" >&2
  exit 1
fi

runs_json=$(gh api "repos/${REPO}/actions/runs?per_page=${LIMIT}" --jq '.workflow_runs') || {
  echo "could not list runs for ${REPO} — check gh auth and repo access" >&2
  exit 1
}

refused_found=0

# process substitution (not a pipe) so the while loop runs in this shell —
# a piped `| while read` would run the loop in a subshell and silently lose
# any variable it sets back to the caller.
while IFS= read -r run; do
  run_id=$(echo "$run" | jq -r '.id')
  run_name=$(echo "$run" | jq -r '.display_title // .name')
  run_branch=$(echo "$run" | jq -r '.head_branch')
  run_url=$(echo "$run" | jq -r '.html_url')

  jobs_json=$(gh api "repos/${REPO}/actions/runs/${run_id}/jobs" --jq '.jobs') || continue

  while IFS= read -r job; do
    job_name=$(echo "$job" | jq -r '.name')
    step_count=$(echo "$job" | jq '.steps | length')
    started=$(echo "$job" | jq -r '.started_at')
    completed=$(echo "$job" | jq -r '.completed_at')

    started_epoch=$(date -u -d "$started" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$started" +%s)
    completed_epoch=$(date -u -d "$completed" +%s 2>/dev/null || date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$completed" +%s)
    duration=$((completed_epoch - started_epoch))

    if [ "$step_count" -eq 0 ] && [ "$duration" -le "$MAX_REFUSAL_SECONDS" ]; then
      echo "REFUSED_AT_DISPATCH  repo=${REPO} run=${run_id} job=\"${job_name}\" branch=${run_branch} duration=${duration}s title=\"${run_name}\" url=${run_url}"
      refused_found=1
    else
      echo "REAL_FAILURE         repo=${REPO} run=${run_id} job=\"${job_name}\" branch=${run_branch} duration=${duration}s title=\"${run_name}\" url=${run_url}"
    fi
  done < <(echo "$jobs_json" | jq -c '.[]')
done < <(echo "$runs_json" | jq -c '.[] | select(.status == "completed" and .conclusion == "failure")')

if [ "$refused_found" -eq 1 ]; then
  echo
  echo "At least one run was refused at dispatch, not a real test failure." >&2
  echo "Check: gh api repos/${REPO}/check-runs/<job-id>/annotations" >&2
  echo "This almost always means GitHub billing — see Settings > Billing & plans." >&2
  exit 2
fi

exit 0

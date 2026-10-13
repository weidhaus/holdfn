# Runbook: a CI check is red but the job never ran

## Symptom

A GitHub Actions check on a PR or on `main` shows `failure`, but:

- `gh run view --log-failed` says `log not found`.
- The run completed in a couple of seconds.
- Nothing in the diff looks like it could cause this.

This is not a test failure. It is GitHub refusing to start the job at all —
almost always because of account billing, not because of anything in the
repository.

## First check

Run the detection script against the affected repo:

```sh
./scripts/ci-dispatch-refusal-check.sh --repo weidhaus/<repo> --limit 10
```

- Exit code `2` and a `REFUSED_AT_DISPATCH` line: it's a dispatch refusal, go to **Fix** below.
- Exit code `0`, or `REAL_FAILURE` lines only: it's a genuine test failure — debug the diff as normal, this runbook doesn't apply.

To see the refusal reason directly without the script:

```sh
gh api repos/weidhaus/<repo>/actions/runs/<run-id>/jobs --jq '.jobs[] | {name, steps: (.steps | length), started_at, completed_at}'
gh api repos/weidhaus/<repo>/check-runs/<job-id>/annotations
```

A refused job has `steps: 0` and an annotation reading:

> The job was not started because recent account payments have failed or
> your spending limit needs to be increased. Please check the 'Billing &
> plans' section in your settings

## Fix

This is account-wide, not repo-specific — it affects every workflow in every
`weidhaus` repo at once. **Only the account owner can fix it**, nobody else
has access to Settings > Billing & plans for the `weidhaus` GitHub account:

1. GitHub -> Settings -> Billing & plans.
2. Check for a failed payment method, or an Actions spending limit that's been hit.
3. Fix the payment method, or raise the spending limit (this costs money — owner's call on amount, especially if more workflows have landed since the limit was last set).

## After the fix

Re-run the runs that were refused rather than waiting for the next push —
a refusal carries no information about the code, so there's nothing to
re-test by making a new commit:

```sh
gh run rerun <run-id> --repo weidhaus/<repo>
```

Re-run every refused run on `main` (or any branch whose result you actually
care about), not just the newest one — `main`'s guard may have been dark for
longer than it looked, since both a refusal and a real failure render as the
same red check in the GitHub UI.

## Escalation

If the detection script itself can't reach GitHub (`gh auth status` fails,
or API calls 401/403), that's a credential problem, not a billing one — see
[WEI-301](/WEI/issues/WEI-301) for known managed-GitHub-identity issues
before filing a new one.

If annotations mention something other than payments or spending limit
(e.g. an outage on GitHub's side, or an org policy change), this runbook
doesn't cover it — check https://www.githubstatus.com and escalate to the
owner with what the annotation actually says.

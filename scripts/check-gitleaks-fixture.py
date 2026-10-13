#!/usr/bin/env python3
"""WEI-241: run with Python 3 and gitleaks on PATH, in a full-history clone."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FINGERPRINT = (
    "20635af5e97119d1ccec9d69c379332033757528:"
    "Sources/holdfn/SelfTest.swift:generic-api-key:205"
)
GITLEAKS = shutil.which("gitleaks")
if not GITLEAKS:
    raise SystemExit("Install gitleaks before running this check.")


def scan(repo, report, *options):
    result = subprocess.run(
        [GITLEAKS, "git", str(repo), "--redact", "--no-banner",
         "--report-format=json", "--report-path=" + str(report), *options],
        cwd=repo, capture_output=True, text=True,
    )
    if result.returncode not in (0, 1) or not report.exists():
        raise RuntimeError("gitleaks did not complete: " + result.stderr)
    findings = json.loads(report.read_text())
    assert result.returncode == int(bool(findings)), "Unexpected scanner exit code"
    return findings


scratch = os.getenv("PAPERCLIP_RUN_SCRATCH_DIR") or os.getenv("PAPERCLIP_SCRATCH_DIR")
with tempfile.TemporaryDirectory(prefix="wei241-", dir=scratch) as directory:
    tmp = Path(directory)
    # Gitleaks always loads the source's ignore file too. A bare mirror gives
    # the unsuppressed baseline without modifying the user's working tree.
    history = tmp / "history.git"
    subprocess.run(["git", "clone", "--mirror", "--quiet", str(ROOT), str(history)],
                   check=True, capture_output=True)
    baseline = scan(history, tmp / "baseline.json", "--log-opts=--all")
    assert [f["Fingerprint"] for f in baseline] == [FINGERPRINT], \
        "History changed: independently review any additional findings"
    assert not scan(ROOT, tmp / "allowed.json", "--log-opts=--all"), \
        "Historical fixture was not suppressed"

    # Same rule, file and line; only the commit differs from the approved finding.
    repo = tmp / "future"
    repo.mkdir()
    shutil.copyfile(ROOT / ".gitleaksignore", repo / ".gitleaksignore")
    source = repo / "Sources/holdfn/SelfTest.swift"
    source.parent.mkdir(parents=True)
    synthetic = hashlib.sha256(b"WEI-241 synthetic credential; never usable").hexdigest()
    source.write_text("\n" * 204 + 'let api_key = "' + synthetic + '"\n')
    for args in (["init", "-q"], ["add", "."],
                 ["-c", "user.name=Security regression", "-c",
                  "user.email=security-test@example.invalid", "commit", "--no-verify", "-qm", "fixture"]):
        subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
    future = scan(repo, tmp / "future.json")
    assert any(f["RuleID"] == "generic-api-key" and
               f["File"] == "Sources/holdfn/SelfTest.swift" and
               f["StartLine"] == 205 and f["Fingerprint"] != FINGERPRINT
               for f in future), "New same-file secret was incorrectly suppressed"
    source.write_text(source.read_text() + 'let api_token = "' + synthetic[::-1] + '"\n')
    subprocess.run(["git", "add", "."], cwd=repo, check=True)
    assert scan(repo, tmp / "staged.json", "--staged"), \
        "Staged secret detection stopped working"

print("PASS: baseline finding, exact suppression, new same-line secret, staged secret")

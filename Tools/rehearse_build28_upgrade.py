#!/usr/bin/env python3
"""Exercise the real pre-Build28 -> integrated Build28 -> rollback -> reapply.

Uses only existing, exact Git checkpoints and paired engine archives. No remote,
branch update, pin promotion, simulated provider bytes, or source copy over the
active worktree. Apple rollback build is optional locally and mandatory in CI.
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from carwithin_engine_revisions import (
    ROOT, REVISION_DIR, RevisionError, checkpoint_matches_archive, git, load_archive,
    require_matching_rollback_context, restore_checkpoint, verify_active,
)

# The installed, user-confirmed 122 checkpoint. 124 has identical product code,
# but 122 is the actual previously built product and rollback acceptance target.
BASE_COMMIT = "7afdb8fea5456349f7ec3b9f65e65a27e098621a"
BASE_REVISION = "derplay-build65-116"
BUILD28_COMMIT = "2b17cab402d4fd8b9a16480211a870d42e471d7f"


def rehearse(output: Path, apple: bool = False) -> None:
    root = ROOT.resolve()
    output = output.resolve()
    if output.exists():
        raise RevisionError("choose a new evidence directory")
    if git(root, "status", "--porcelain=v1").stdout.strip():
        raise RevisionError("commit or preserve changes before the actual upgrade rehearsal")
    target = git(root, "rev-parse", "HEAD").stdout.strip()
    target_state = verify_active(root)
    target_revision = target_state["revisionID"]
    if target_revision == BASE_REVISION:
        raise RevisionError("current integrated engine is still the old revision")
    base_archive = load_archive(root / REVISION_DIR / f"{BASE_REVISION}.zip")
    target_archive = load_archive(root / REVISION_DIR / f"{target_revision}.zip")
    manifest = json.loads((root / "Upstream/manifest.json").read_text())
    if not any(item.get("commit") == BUILD28_COMMIT for item in manifest.get("reviewCandidates", [])):
        raise RevisionError("actual Build28 candidate snapshot is absent")
    if not checkpoint_matches_archive(root, BASE_COMMIT, base_archive) or not checkpoint_matches_archive(root, target, target_archive):
        raise RevisionError("real historical or active source pair does not match its full checkpoint")
    # Demonstrate why source-pair-only rollback is invalid for these actual
    # releases, before making even a disposable checkout change.
    try:
        require_matching_rollback_context(root, base_archive)
    except RevisionError as exc:
        if "mix incompatible integration contexts" not in str(exc):
            raise
        context_refusal = str(exc)
    else:
        raise RevisionError("old pair was incorrectly considered compatible with the current integrated product")

    output.mkdir(parents=True)
    evidence = {"baseCommit": BASE_COMMIT, "candidateSourceCommit": BUILD28_COMMIT,
                "integratedCommit": target, "integratedTree": git(root, "rev-parse", "HEAD^{tree}").stdout.strip(),
                "scope": "real local integrated Git upgrade, rollback and reapply; not a promoted upstream pin or hardware acceptance",
                "unsafePartialRollbackRefusal": context_refusal, "transitions": [], "checks": {}}

    def persist() -> None:
        (output / "transition.json").write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")

    def run_check(work: Path, name: str, argv: list[str]) -> None:
        with (output / (name + ".log")).open("wb") as log:
            process = subprocess.run(argv, cwd=work, stdout=log, stderr=subprocess.STDOUT)
        evidence["checks"][name] = process.returncode
        persist()
        print(f"{name}: exit {process.returncode}", flush=True)
        if process.returncode:
            raise RevisionError(f"{name} failed; see {output / (name + '.log')}")

    def confirm(work: Path, stage: str, commit: str, archive: dict, *, switch: bool) -> None:
        if switch:
            if git(work, "status", "--porcelain=v1").stdout.strip():
                raise RevisionError("refusing to switch a modified rehearsal checkout")
            git(work, "switch", "--detach", commit)
        if git(work, "rev-parse", "HEAD").stdout.strip() != commit or git(work, "status", "--porcelain=v1").stdout.strip():
            raise RevisionError("transition did not produce the exact clean checkpoint")
        actual = verify_active(work)
        if (actual["revisionID"] != archive["revision"]["revisionID"] or
                actual["providerUnitSHA256"] != archive["providerUnitSHA256"] or
                actual["adapterUnitSHA256"] != archive["adapterUnitSHA256"]):
            raise RevisionError("transition did not restore matching provider and adapter hashes")
        if not checkpoint_matches_archive(work, commit, archive):
            raise RevisionError("transition did not restore exact archived source bytes")
        tree = git(work, "rev-parse", "HEAD^{tree}").stdout.strip()
        evidence["transitions"].append({"stage": stage, "commit": commit, "tree": tree, **actual})
        persist()
        print(f"{stage}: {commit[:12]}, {actual['revisionID']}", flush=True)

    with tempfile.TemporaryDirectory(prefix="derplay-real-upgrade-") as temp:
        work = Path(temp) / "checkout"
        try:
            restore_checkpoint(root, BASE_REVISION, BASE_COMMIT, work)
            confirm(work, "previous-installed-baseline", BASE_COMMIT, base_archive, switch=False)
            confirm(work, "upgrade-to-integrated-build28", target, target_archive, switch=True)
            # Actual target source is checked by the other jobs in this same CI.
            # The transition check uses each checkout's own source and verifier.
            for script in ("verify_upstream_snapshots.py", "verify_architecture_ownership.py", "test_project_contract_wiring.py"):
                run_check(work, "upgrade-" + script.removesuffix(".py"), [sys.executable, "Tools/" + script])
            confirm(work, "rollback-to-installed-baseline", BASE_COMMIT, base_archive, switch=True)
            for script in ("verify_upstream_snapshots.py", "verify_architecture_ownership.py", "test_project_contract_wiring.py"):
                run_check(work, "rollback-" + script.removesuffix(".py"), [sys.executable, "Tools/" + script])
            # These real source-based recording fixtures belong to the historical
            # product, not the new test scripts. The current equivalents already
            # run in the architecture job; exercise the actual rollback runtime.
            for script in ("test_coarse_carwithin_engine.py", "test_autonomous_runtime_integration.py"):
                run_check(work, "rollback-" + script.removesuffix(".py"), [sys.executable, "Tools/" + script])
            # Compile the actual historical app on Apple as part of the final
            # single CI run, not a user-requested intermediate device test.
            if apple:
                if not shutil.which("xcodebuild") or not shutil.which("xcrun"):
                    evidence["appleRollbackBuild"] = "blocked: no Apple SDK"
                    persist()
                    raise RevisionError("Apple rollback build requires Xcode and xcrun")
                run_check(work, "rollback-apple-ios", ["xcodebuild", "-project", "TDSCarKit.xcodeproj",
                          "-scheme", "TDSCarKit", "-configuration", "Release", "-sdk", "iphoneos",
                          "-destination", "generic/platform=iOS", "-derivedDataPath", str(Path(temp) / "rollback-derived"),
                          "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "build"])
                evidence["appleRollbackBuild"] = "passed (historical unsigned app build only)"
            else:
                evidence["appleRollbackBuild"] = "not requested; Apple/device gate remains open"
            confirm(work, "reapply-integrated-build28", target, target_archive, switch=True)
            if evidence["transitions"][1] != {**evidence["transitions"][3], "stage": "upgrade-to-integrated-build28"}:
                raise RevisionError("reapply did not match the originally upgraded source identity")
            if evidence["transitions"][0] != {**evidence["transitions"][2], "stage": "previous-installed-baseline"}:
                raise RevisionError("rollback did not match the original installed baseline identity")
            evidence["completeSourceTransition"] = True
            persist()
        finally:
            if work.exists():
                git(root, "worktree", "remove", "--force", str(work), check=True)
    if (git(root, "rev-parse", "HEAD").stdout.strip() != target or
            git(root, "status", "--porcelain=v1").stdout.strip()):
        raise RevisionError("active worktree unexpectedly changed")
    evidence["activeCheckoutUnchanged"] = True
    persist()
    print("PASS: actual integrated Build28 upgrade, full rollback and byte-identical reapply; active checkout unchanged")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--apple", action="store_true", help="also compile the real historical rollback app on Apple")
    args = parser.parse_args()
    try:
        rehearse(args.output, args.apple)
    except (RevisionError, OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)

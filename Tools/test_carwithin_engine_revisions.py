#!/usr/bin/env python3
"""Exercise a reviewed provider upgrade and rollback in an isolated Git worktree."""
from __future__ import annotations

import hashlib
import importlib.util
import json
import subprocess
import sys
import tempfile
import zipfile
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Tools"))
import carwithin_source_unit as source_unit
import carwithin_engine_revisions as revisions


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def write(path: Path, data: bytes | str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode())


def run(root: Path, *args: str) -> str:
    return subprocess.run(["git", *args], cwd=root, check=True, text=True,
                          capture_output=True).stdout.strip()


def fixture(root: Path) -> None:
    (root / "Engines/CarWithin/Source").mkdir(parents=True)
    (root / "Engines/CarWithin/Adapter").mkdir(parents=True)
    write(root / "Engines/CarWithin/Source/Engine.swift", "enum Engine { static let value = 1 }\n")
    write(root / "Engines/CarWithin/Adapter/Host.swift", "enum Host { static let value = 1 }\n")
    shared = [
        "App/ProjectionAudioSession.swift", "App/ProjectionDisplayCompatibility.swift",
        "App/WiFiCredentials.swift", "App/DerPlay/Adapters/ReceiverProjectionSource.swift",
        "App/DerPlay/Adapters/ReceiverVideoSourceAdapter.swift",
    ]
    deps = ["Sources/TDSCarKitCore", "Modules/DerPlayIntegrationContracts", "Modules/DerPlayCarWithinTransport"]
    for path in shared:
        write(root / path, "// shared host fixture\n")
    for path in deps:
        write(root / path / "Package.swift", "// dependency fixture\n")
    manifest = {
        "schemaVersion": 2, "sourceRoot": "Engines/CarWithin/Source", "adapterRoot": "Engines/CarWithin/Adapter",
        "providerSources": ["Engines/CarWithin/Source/Engine.swift"],
        "hostAdapters": ["Engines/CarWithin/Adapter/Host.swift"],
        "sharedHostSources": shared, "sharedDependencies": deps,
        "note": "fixture",
    }
    write(root / "Engines/CarWithin/EngineSources.json", revisions.json_bytes(manifest))
    lock = source_unit.local_source_lock(root)
    write(root / "Engines/CarWithin/Version.lock.json", revisions.json_bytes(lock))
    origin_bytes = b"upstream CarWithin engine origin\n"
    helper_origin = b"upstream CarWithin helper origin\n"
    (root / "Upstream/snapshots/base.zip").parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(root / "Upstream/snapshots/base.zip", "w", compression=zipfile.ZIP_DEFLATED) as upstream_zip:
        upstream_zip.writestr("CarWithin/Engine.swift", origin_bytes)
    with zipfile.ZipFile(root / "Upstream/snapshots/candidate.zip", "w", compression=zipfile.ZIP_DEFLATED) as upstream_zip:
        upstream_zip.writestr("CarWithin/Engine.swift", origin_bytes)
        upstream_zip.writestr("CarWithin/Helper.swift", helper_origin)
    upstream = {
        "schemaVersion": 1, "repository": "https://example.invalid/CarWithin.git",
        "baseline": {"commit": "d" * 40, "archive": "Upstream/snapshots/base.zip", "sha256": sha((root / "Upstream/snapshots/base.zip").read_bytes())},
        "latestReviewed": {"commit": "a" * 40, "archive": "Upstream/snapshots/candidate.zip", "sha256": sha((root / "Upstream/snapshots/candidate.zip").read_bytes())},
    }
    write(root / "Upstream/manifest.json", revisions.json_bytes(upstream))
    write(root / "Upstream/SourceMap.json", revisions.json_bytes({"schemaVersion": 1, "routes": {
        "CarWithin/Engine.swift": {"destinations": ["Engines/CarWithin/Source/Engine.swift"], "reason": "fixture origin route"},
        "CarWithin/Helper.swift": {"destinations": ["Engines/CarWithin/Source/Helper.swift"], "reason": "fixture added origin route"}
    }}))
    write(root / "Upstream/IntegrationLedger.json", "{}\n")
    write(root / "Upstream/review-evidence/provenance.json", "{\"reviewed\":true}\n")
    write(root / "Upstream/review-evidence/decision.json", "{\"decision\":\"adapted\"}\n")
    write(root / "Upstream/review-evidence/helper-decision.json", "{\"decision\":\"direct-sync\"}\n")
    provider_hash = lock["providerUnitSHA256"]
    active = {
        "schemaVersion": 1, "revisionID": "fixture-base", "kind": "local-integrated", "status": "active",
        "sourceCommit": "1" * 40, "activeUpstreamCommit": None,
        "upstreamRepository": upstream["repository"], "providerUnitSHA256": provider_hash,
        "adapterUnitSHA256": lock["adapterUnitSHA256"],
    }
    write(root / "Engines/CarWithin/Revision.json", revisions.json_bytes(active))
    write(root / "TDSCarKit.xcodeproj/project.pbxproj", "fixture project\n")
    write(root / "Tools/generate_project.py", "import json; from pathlib import Path; m=json.loads(Path('Engines/CarWithin/EngineSources.json').read_text()); Path('TDSCarKit.xcodeproj/project.pbxproj').write_text('\\n'.join(m['providerSources'])+'\\n')\n")
    run(root, "init", "-b", "develop")
    run(root, "config", "user.email", "fixture@example.invalid")
    run(root, "config", "user.name", "Revision Fixture")
    run(root, "add", ".")
    run(root, "commit", "-m", "fixture baseline")


def candidate_archive(root: Path, output: Path) -> tuple[dict, dict]:
    manifest = revisions.read_json(root / "Engines/CarWithin/EngineSources.json")
    old = (root / manifest["providerSources"][0]).read_bytes()
    new = old.replace(b"value = 1", b"value = 2")
    helper_path = "Engines/CarWithin/Source/Helper.swift"
    helper = b"enum Helper { static let value = 2 }\n"
    candidate_sources = sorted([*manifest["providerSources"], helper_path])
    candidate_manifest = dict(manifest)
    candidate_manifest["providerSources"] = candidate_sources
    source_hashes = {manifest["providerSources"][0]: sha(new), helper_path: sha(helper)}
    provider_hash = revisions.unit_hash(source_hashes)
    active_revision = revisions.read_json(root / "Engines/CarWithin/Revision.json")
    active_lock = revisions.read_json(root / "Engines/CarWithin/Version.lock.json")
    upstream = revisions.read_json(root / "Upstream/manifest.json")
    revision = {
        "schemaVersion": 1, "revisionID": "fixture-upstream-2", "kind": "reviewed-upstream",
        "status": "reviewed-candidate", "upstreamRepository": upstream["repository"],
        "upstreamCommit": upstream["latestReviewed"]["commit"],
        "upstreamSnapshotSHA256": upstream["latestReviewed"]["sha256"],
        "baseRevisionID": active_revision["revisionID"],
        "baseProviderUnitSHA256": active_lock["providerUnitSHA256"],
        "baseAdapterUnitSHA256": active_lock["adapterUnitSHA256"],
        "providerUnitSHA256": provider_hash,
    }
    decision = {
        "disposition": "adapted", "reason": "fixture validates the reviewed candidate transaction",
        "evidenceSHA256": sha((root / "Upstream/review-evidence/decision.json").read_bytes()),
        "evidencePath": "Upstream/review-evidence/decision.json",
        "originCommit": upstream["latestReviewed"]["commit"],
        "originPath": "CarWithin/Engine.swift", "originSHA256": sha(b"upstream CarWithin engine origin\n"),
    }
    helper_decision = {
        "disposition": "direct-sync", "reason": "fixture validates provider source membership additions",
        "evidenceSHA256": sha((root / "Upstream/review-evidence/helper-decision.json").read_bytes()),
        "evidencePath": "Upstream/review-evidence/helper-decision.json",
        "originCommit": upstream["latestReviewed"]["commit"],
        "originPath": "CarWithin/Helper.swift", "originSHA256": sha(b"upstream CarWithin helper origin\n"),
    }
    review = {
        "schemaVersion": 1, "candidateRevisionID": revision["revisionID"],
        "baseRevisionID": revision["baseRevisionID"],
        "baseProviderUnitSHA256": revision["baseProviderUnitSHA256"],
        "baseAdapterUnitSHA256": revision["baseAdapterUnitSHA256"],
        "candidateProviderUnitSHA256": provider_hash,
        "evidence": {
            "sourceMapSHA256": sha((root / "Upstream/SourceMap.json").read_bytes()),
            "integrationLedgerSHA256": sha((root / "Upstream/IntegrationLedger.json").read_bytes()),
            "provenanceReportPath": "Upstream/review-evidence/provenance.json",
            "provenanceReportSHA256": sha((root / "Upstream/review-evidence/provenance.json").read_bytes()),
        },
        "decisions": {
            manifest["providerSources"][0]: decision,
            helper_path: helper_decision,
        },
    }
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("EngineSources.json", revisions.json_bytes(candidate_manifest))
        archive.writestr("revision.json", revisions.json_bytes(revision))
        archive.writestr("review.json", revisions.json_bytes(review))
        archive.writestr(manifest["providerSources"][0], new)
        archive.writestr(helper_path, helper)
    return revision, review


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="carwithin-revision-test-") as temp:
        root = Path(temp) / "repo"
        root.mkdir()
        fixture(root)
        baseline = (root / "Engines/CarWithin/Source/Engine.swift").read_bytes()
        adapter = (root / "Engines/CarWithin/Adapter/Host.swift").read_bytes()
        candidate = Path(temp) / "candidate.zip"
        revision, _ = candidate_archive(root, candidate)

        manifest = source_unit.load_engine_sources(root)
        archive = revisions.load_archive(candidate, active_manifest=manifest)
        report = revisions.candidate_report(root, archive)
        assert report["modified"] == ["Engines/CarWithin/Source/Engine.swift"]
        assert report["added"] == ["Engines/CarWithin/Source/Helper.swift"] and report["removed"] == []

        # A real filesystem rename failure before the old directory moves must
        # not cause the exception handler to delete the installed engine.
        replace = revisions.os.replace
        def fail_first_rename(src, dst):
            if Path(src) == root / revisions.SOURCE_ROOT:
                raise OSError("injected first live-directory rename failure")
            return replace(src, dst)
        with patch.object(revisions.os, "replace", side_effect=fail_first_rename):
            try:
                revisions.install_archive(root, archive, regenerate_project=True)
            except OSError:
                pass
            else:
                raise AssertionError("rename failure was not propagated")
        assert (root / "Engines/CarWithin/Source/Engine.swift").read_bytes() == baseline
        assert (root / "Engines/CarWithin/Adapter/Host.swift").read_bytes() == adapter
        assert not run(root, "status", "--porcelain")
        baseline_commit = run(root, "rev-parse", "HEAD")

        applied = revisions.apply_candidate(root, candidate, regenerate_project=True)
        assert applied["candidateRevisionID"] == revision["revisionID"]
        assert (root / "Engines/CarWithin/Source/Engine.swift").read_bytes() != baseline
        assert (root / "Engines/CarWithin/Adapter/Host.swift").read_bytes() == adapter
        assert (root / "Engines/CarWithin/Source/Helper.swift").is_file()
        assert "Helper.swift" in (root / "TDSCarKit.xcodeproj/project.pbxproj").read_text()
        assert revisions.verify_active(root)["revisionID"] == revision["revisionID"]
        assert revisions.read_json(root / "Engines/CarWithin/Revision.json")["activeUpstreamCommit"] == revision["upstreamCommit"]
        assert (root / "Upstream/CarWithin/revisions/fixture-base.zip").is_file()
        candidate_snapshot = revisions.load_archive(root / "Upstream/CarWithin/revisions/fixture-upstream-2.zip")
        assert candidate_snapshot["snapshotIncludesAdapters"]
        assert candidate_snapshot["adapterUnitSHA256"] == revisions.local_source_lock(root)["adapterUnitSHA256"]

        run(root, "add", ".")
        run(root, "commit", "-m", "fixture provider upgrade")
        # Simulate a later DerPlay-owned adapter change. A full rollback must
        # restore the provider/adapter pair that was active at the saved revision.
        write(root / "Engines/CarWithin/Adapter/Host.swift", "enum Host { static let value = 2 }\n")
        changed_lock = source_unit.local_source_lock(root)
        write(root / "Engines/CarWithin/Version.lock.json", revisions.json_bytes(changed_lock))
        run(root, "add", ".")
        run(root, "commit", "-m", "fixture DerPlay adapter source and lock")
        local_revision = revisions.record_local_revision(root, "fixture-adapter-change")
        assert local_revision["revisionID"] == "fixture-adapter-change"
        run(root, "add", ".")
        run(root, "commit", "-m", "fixture DerPlay adapter revision")

        rolled = revisions.rollback_revision(root, "fixture-base", regenerate_project=True)
        assert rolled["toRevisionID"] == "fixture-base"
        assert (root / "Engines/CarWithin/Source/Engine.swift").read_bytes() == baseline
        assert not (root / "Engines/CarWithin/Source/Helper.swift").exists()
        assert "Helper.swift" not in (root / "TDSCarKit.xcodeproj/project.pbxproj").read_text()
        assert (root / "Engines/CarWithin/Adapter/Host.swift").read_bytes() == adapter
        assert revisions.verify_active(root)["revisionID"] == "fixture-base"
        run(root, "add", ".")
        run(root, "commit", "-m", "fixture rollback to baseline")
        restored_candidate = revisions.rollback_revision(root, "fixture-upstream-2", regenerate_project=True)
        assert restored_candidate["toRevisionID"] == "fixture-upstream-2"
        assert (root / "Engines/CarWithin/Source/Helper.swift").is_file()
        assert (root / "Engines/CarWithin/Adapter/Host.swift").read_bytes() == adapter
        assert revisions.verify_active(root)["revisionID"] == "fixture-upstream-2"
        assert revisions.read_json(root / "Engines/CarWithin/Revision.json")["activeUpstreamCommit"] == revision["upstreamCommit"]

        # Recover the exact matching full source checkpoint without changing
        # the active provider pair or overwriting local files.
        active_before = revisions.verify_active(root)
        status_before = run(root, "status", "--porcelain")
        destination = Path(temp) / "historical-checkout"
        restored = revisions.restore_checkpoint(root, "fixture-base", baseline_commit, destination)
        assert restored["revisionID"] == "fixture-base" and restored["commit"] == baseline_commit
        assert (destination / "Engines/CarWithin/Source/Engine.swift").read_bytes() == baseline
        assert revisions.verify_active(root) == active_before
        assert run(root, "status", "--porcelain") == status_before
        run(root, "worktree", "remove", str(destination))
        try:
            revisions.restore_checkpoint(root, "fixture-upstream-2", baseline_commit, destination)
        except revisions.RevisionError:
            pass
        else:
            raise AssertionError("mismatched project checkpoint was accepted")
        # Source-pair rollback is only valid while the original shared context
        # still matches. A full historical checkout is required after host drift.
        run(root, "add", ".")
        run(root, "commit", "-m", "fixture return to candidate")
        shared = root / "App/ProjectionAudioSession.swift"
        write(shared, "// changed shared host ABI\n")
        run(root, "add", ".")
        run(root, "commit", "-m", "fixture shared host upgrade")
        before = run(root, "rev-parse", "HEAD")
        try:
            revisions.rollback_revision(root, "fixture-base")
        except revisions.RevisionError as exc:
            assert "mix incompatible integration contexts" in str(exc)
            assert "App/ProjectionAudioSession.swift" in str(exc)
        else:
            raise AssertionError("incompatible partial rollback accepted")
        assert run(root, "rev-parse", "HEAD") == before and not run(root, "status", "--porcelain")
        assert revisions.verify_active(root)["revisionID"] == "fixture-upstream-2"
        restored = revisions.restore_checkpoint(root, "fixture-base", baseline_commit, destination)
        assert (destination / "App/ProjectionAudioSession.swift").read_bytes() == b"// shared host fixture\n"
        assert shared.read_bytes() == b"// changed shared host ABI\n"
        run(root, "worktree", "remove", str(destination))
        print("PASS: incompatible partial rollback rejected without changing files; full checkout restores the original shared host")
        print("PASS: full matching project rollback checkout; current worktree unchanged; mismatched checkpoint rejected")
        print("PASS: failed pre-swap rename preserves live source and adapter bytes")

        # The review gate rejects a changed source path without a disposition.
        bad_review = {
            "schemaVersion": 1, "candidateRevisionID": "x", "candidateProviderUnitSHA256": "0" * 64,
            "decisions": {},
        }
        try:
            revisions.validate_review(bad_review, {"revisionID": "x"}, "0" * 64,
                                      changed_paths=["Engines/CarWithin/Source/Engine.swift"], require_base=False)
        except revisions.RevisionError:
            pass
        else:
            raise AssertionError("unreviewed changed provider path was accepted")

        print("PASS: complete provider candidate inspected, reviewed, atomically installed and locked")
        print("PASS: DerPlay-owned host adapter remained byte-identical during provider update")
        print("PASS: rollback restores the matching saved provider/adapter pair after later adapter drift")
        print("PASS: provider file-set change regenerated Xcode membership on apply and rollback")
        print("PASS: previous provider revision archived and restored by rollback")
        print("PASS: unreviewed provider path rejected")


if __name__ == "__main__":
    main()

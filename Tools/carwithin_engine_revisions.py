#!/usr/bin/env python3
"""Review, snapshot, atomically install, and roll back complete CarWithin provider revisions.

Upstream candidate archives contain EngineSources.json, revision.json, review.json,
and the complete providerSources tree; they cannot overwrite DerPlay-owned adapters.
Stored rollback snapshots pair both providerSources and hostAdapters so a rollback
restores the exact tested integration pair. Membership and Xcode source references
are updated transactionally when either set changes.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import zipfile
from pathlib import Path, PurePosixPath

from carwithin_source_unit import ROOT, load_engine_sources, local_source_lock, provider_hashes
from upstream_provenance import archive_files

ENGINE = Path("Engines/CarWithin")
SOURCE_ROOT = "Engines/CarWithin/Source"
ADAPTER_ROOT = "Engines/CarWithin/Adapter"
REVISION_FILE = ENGINE / "Revision.json"
MANIFEST_FILE = ENGINE / "EngineSources.json"
LOCK_FILE = ENGINE / "Version.lock.json"
REVISION_DIR = Path("Upstream/CarWithin/revisions")
HEX64 = re.compile(r"^[0-9a-f]{64}$")
HEX40 = re.compile(r"^[0-9a-f]{40}$")
REVISION_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$")
ALLOWED_DISPOSITIONS = {"direct-sync", "adapted", "equivalent"}


class RevisionError(RuntimeError):
    pass


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def json_bytes(value: dict) -> bytes:
    return (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def read_json(path: Path) -> dict:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RevisionError(f"cannot read JSON {path}: {exc}") from exc
    if not isinstance(value, dict):
        raise RevisionError(f"expected JSON object: {path}")
    return value


def safe_archive_path(value: str) -> PurePosixPath:
    path = PurePosixPath(value)
    if path.is_absolute() or not path.parts or any(part in ("", ".", "..") for part in path.parts):
        raise RevisionError(f"unsafe archive path: {value!r}")
    if "\\" in value or "\x00" in value:
        raise RevisionError(f"unsafe archive path: {value!r}")
    return path


def git(root: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(["git", *args], cwd=root, text=True, capture_output=True)
    if check and result.returncode:
        raise RevisionError(result.stderr.strip() or f"git {' '.join(args)} failed")
    return result


def require_clean(root: Path) -> None:
    status = git(root, "status", "--porcelain=v1").stdout
    if status.strip():
        raise RevisionError("working tree must be clean before engine apply/rollback; commit or preserve current changes first")
    branch = git(root, "branch", "--show-current").stdout.strip()
    if branch != "develop":
        raise RevisionError(f"engine apply/rollback is restricted to develop; current branch is {branch!r}")


def active_state(root: Path) -> tuple[dict, dict, dict]:
    manifest = load_engine_sources(root)
    revision = read_json(root / REVISION_FILE)
    lock = read_json(root / LOCK_FILE)
    expected_lock = local_source_lock(root)
    if lock != expected_lock:
        raise RevisionError("active source lock mismatch; review current provider/adapter changes before revision operations")
    current_hash = expected_lock["providerUnitSHA256"]
    if (revision.get("schemaVersion") != 1 or revision.get("status") != "active"
            or revision.get("providerUnitSHA256") != current_hash
            or revision.get("adapterUnitSHA256") != expected_lock["adapterUnitSHA256"]):
        raise RevisionError("active Revision.json does not match the installed provider and host-adapter bytes")
    if not REVISION_ID.fullmatch(str(revision.get("revisionID", ""))):
        raise RevisionError("active revision ID is invalid")
    return manifest, revision, lock



def unit_hash(hashes: dict[str, str]) -> str:
    return sha256(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode("utf-8"))


def validate_manifest(manifest: dict, active_manifest: dict | None = None, *, require_same_adapters: bool = True) -> list[str]:
    if manifest.get("schemaVersion") != 2 or manifest.get("sourceRoot") != SOURCE_ROOT or manifest.get("adapterRoot") != ADAPTER_ROOT:
        raise RevisionError("candidate EngineSources.json has an unsupported schema or source root")
    sources = manifest.get("providerSources")
    adapters = manifest.get("hostAdapters")
    if not isinstance(sources, list) or not sources or sources != sorted(sources) or len(sources) != len(set(sources)):
        raise RevisionError("candidate providerSources must be a non-empty sorted unique list")
    if not isinstance(adapters, list) or adapters != sorted(adapters) or len(adapters) != len(set(adapters)):
        raise RevisionError("candidate hostAdapters must be a sorted unique list")
    for value in sources:
        path = safe_archive_path(value)
        if not value.startswith(SOURCE_ROOT + "/") or path.suffix != ".swift":
            raise RevisionError(f"candidate provider source is outside Source/: {value}")
    for value in adapters:
        path = safe_archive_path(value)
        if not value.startswith(ADAPTER_ROOT + "/") or path.suffix != ".swift":
            raise RevisionError(f"candidate adapter is outside Adapter/: {value}")
    if len({Path(p).name for p in [*sources, *adapters]}) != len(sources) + len(adapters):
        raise RevisionError("candidate provider/adapter basenames collide")
    if active_manifest is not None:
        if require_same_adapters and adapters != active_manifest["hostAdapters"]:
            raise RevisionError("candidate attempts to replace DerPlay-owned hostAdapters; upstream candidates may update providerSources only")
        for key in ("sharedHostSources", "sharedDependencies"):
            if manifest.get(key) != active_manifest.get(key):
                raise RevisionError(f"candidate may not change host-owned {key}")
    return sources


def validate_revision(revision: dict, provider_unit_hash: str, *, candidate: bool) -> None:
    if revision.get("schemaVersion") != 1 or not REVISION_ID.fullmatch(str(revision.get("revisionID", ""))):
        raise RevisionError("candidate revision metadata is invalid")
    if revision.get("providerUnitSHA256") != provider_unit_hash:
        raise RevisionError("revision metadata provider hash does not match archive source bytes")
    if candidate:
        if revision.get("kind") != "reviewed-upstream" or not HEX40.fullmatch(str(revision.get("upstreamCommit", ""))):
            raise RevisionError("upstream candidate must identify a full 40-character upstream commit")
        if not REVISION_ID.fullmatch(str(revision.get("baseRevisionID", ""))):
            raise RevisionError("candidate baseRevisionID is missing or invalid")
        if not HEX64.fullmatch(str(revision.get("baseProviderUnitSHA256", ""))):
            raise RevisionError("candidate base provider hash is missing or invalid")
        if not HEX64.fullmatch(str(revision.get("baseAdapterUnitSHA256", ""))):
            raise RevisionError("candidate base host-adapter hash is missing or invalid")
    elif revision.get("kind") not in {"local-integrated", "reviewed-upstream"}:
        raise RevisionError("stored revision kind is unsupported")
    elif revision.get("snapshotIncludesAdapters") is True and not HEX64.fullmatch(str(revision.get("adapterUnitSHA256", ""))):
        raise RevisionError("stored source-unit snapshot is missing its host-adapter hash")


def load_archive(path: Path, *, active_manifest: dict | None = None) -> dict:
    if not path.is_file():
        raise RevisionError(f"revision archive not found: {path}")
    try:
        with zipfile.ZipFile(path) as archive:
            bad = archive.testzip()
            if bad:
                raise RevisionError(f"archive CRC failure: {bad}")
            entries: dict[str, bytes] = {}
            for info in archive.infolist():
                entry_name = info.filename[:-1] if info.is_dir() and info.filename.endswith("/") else info.filename
                rel = safe_archive_path(entry_name)
                if info.is_dir():
                    continue
                mode = (info.external_attr >> 16) & 0o170000
                if mode not in (0, stat.S_IFREG):
                    raise RevisionError(f"unsupported archive entry type: {info.filename}")
                if info.file_size > 64 * 1024 * 1024:
                    raise RevisionError(f"archive entry too large: {info.filename}")
                if info.filename in entries:
                    raise RevisionError(f"duplicate archive entry: {info.filename}")
                entries[info.filename] = archive.read(info)
    except zipfile.BadZipFile as exc:
        raise RevisionError(f"invalid ZIP archive: {exc}") from exc

    required = {"revision.json", "EngineSources.json"}
    if not required.issubset(entries):
        raise RevisionError("archive must contain revision.json and EngineSources.json")
    revision = json.loads(entries["revision.json"].decode("utf-8"))
    includes_adapters = revision.get("snapshotIncludesAdapters") is True
    manifest = json.loads(entries["EngineSources.json"].decode("utf-8"))
    sources = validate_manifest(manifest, active_manifest,
                                require_same_adapters=not includes_adapters)
    source_entries = {p for p in entries if p.startswith(SOURCE_ROOT + "/")}
    if source_entries != set(sources):
        missing, extra = sorted(set(sources) - source_entries), sorted(source_entries - set(sources))
        raise RevisionError(f"archive provider file set mismatch; missing={missing}, extra={extra}")
    adapter_entries = {p for p in entries if p.startswith(ADAPTER_ROOT + "/")}
    if includes_adapters:
        if adapter_entries != set(manifest["hostAdapters"]):
            raise RevisionError("rollback snapshot does not contain the complete host-adapter source set")
    elif adapter_entries:
        raise RevisionError("upstream candidate archives may not include DerPlay-owned host adapter bytes")
    allowed = required | set(sources) | adapter_entries | ({"review.json"} if "review.json" in entries else set())
    if set(entries) != allowed:
        raise RevisionError(f"archive entry set mismatch; unexpected={sorted(set(entries) - allowed)}, missing={sorted(allowed - set(entries))}")
    hashes = {p: sha256(entries[p]) for p in sources}
    provider_unit = unit_hash(hashes)
    review = json.loads(entries["review.json"].decode("utf-8")) if "review.json" in entries else None
    is_candidate = revision.get("kind") == "reviewed-upstream"
    validate_revision(revision, provider_unit, candidate=is_candidate)
    adapter_unit = None
    if includes_adapters:
        adapter_hashes = {p: sha256(entries[p]) for p in manifest["hostAdapters"]}
        adapter_unit = unit_hash(adapter_hashes)
        if revision.get("adapterUnitSHA256") != adapter_unit:
            raise RevisionError("rollback snapshot adapter hash does not match archived adapter bytes")
    if is_candidate and review is None:
        raise RevisionError("reviewed upstream candidate must include review.json")
    if review is not None:
        validate_review(review, revision, provider_unit, require_base=False)
    return {"entries": entries, "manifest": manifest, "revision": revision,
            "review": review, "hashes": hashes, "providerUnitSHA256": provider_unit,
            "adapterUnitSHA256": adapter_unit, "snapshotIncludesAdapters": includes_adapters}


def diff_provider(current: dict[str, str], candidate: dict[str, str]) -> dict:
    paths = sorted(set(current) | set(candidate))
    changed = [p for p in paths if current.get(p) != candidate.get(p)]
    return {
        "added": sorted(set(candidate) - set(current)),
        "removed": sorted(set(current) - set(candidate)),
        "modified": sorted(p for p in changed if p in current and p in candidate),
        "changed": changed,
    }


def validate_review(review: dict, revision: dict, candidate_hash: str, *,
                    current_revision: dict | None = None, current_hash: str | None = None,
                    current_adapter_hash: str | None = None,
                    changed_paths: list[str] | None = None, require_base: bool = True) -> None:
    if review.get("schemaVersion") != 1 or review.get("candidateRevisionID") != revision.get("revisionID"):
        raise RevisionError("review record does not identify this candidate revision")
    if review.get("candidateProviderUnitSHA256") != candidate_hash:
        raise RevisionError("review record is not bound to candidate provider bytes")
    if require_base:
        if current_revision is None or current_hash is None:
            raise RevisionError("internal review validation requires current revision")
        if review.get("baseRevisionID") != current_revision.get("revisionID") or revision.get("baseRevisionID") != current_revision.get("revisionID"):
            raise RevisionError("candidate was prepared against a different active revision")
        if review.get("baseProviderUnitSHA256") != current_hash or revision.get("baseProviderUnitSHA256") != current_hash:
            raise RevisionError("candidate base hash does not match active provider bytes")
        if current_adapter_hash is None or review.get("baseAdapterUnitSHA256") != current_adapter_hash or revision.get("baseAdapterUnitSHA256") != current_adapter_hash:
            raise RevisionError("candidate was prepared against a different DerPlay host-adapter revision")
    if changed_paths is not None:
        decisions = review.get("decisions")
        if not isinstance(decisions, dict) or set(decisions) != set(changed_paths):
            raise RevisionError("review decisions must cover every and only changed/added/removed provider path")
        for path, decision in decisions.items():
            if not isinstance(decision, dict) or decision.get("disposition") not in ALLOWED_DISPOSITIONS:
                raise RevisionError(f"changed path has no applicable reviewed disposition: {path}")
            if not isinstance(decision.get("reason"), str) or not decision["reason"].strip():
                raise RevisionError(f"changed path review is missing a reason: {path}")
            if not HEX64.fullmatch(str(decision.get("evidenceSHA256", ""))):
                raise RevisionError(f"changed path review is missing an evidence SHA256: {path}")
            if not HEX40.fullmatch(str(decision.get("originCommit", ""))):
                raise RevisionError(f"changed path review is missing its original Git commit: {path}")
            origin_path = decision.get("originPath")
            if not isinstance(origin_path, str) or not origin_path:
                raise RevisionError(f"changed path review is missing its original source path: {path}")
            safe_archive_path(origin_path)
            if not HEX64.fullmatch(str(decision.get("originSHA256", ""))):
                raise RevisionError(f"changed path review is missing its original source SHA256: {path}")
            evidence_path = decision.get("evidencePath")
            if not isinstance(evidence_path, str) or not evidence_path.startswith("Upstream/review-evidence/"):
                raise RevisionError(f"changed path review is missing a review-evidence path: {path}")
            safe_archive_path(evidence_path)


def write_archive(path: Path, manifest: dict, revision: dict, source_bytes: dict[str, bytes], review: dict | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp")
    with zipfile.ZipFile(temp, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        archive.writestr("EngineSources.json", json_bytes(manifest))
        archive.writestr("revision.json", json_bytes(revision))
        if review is not None:
            archive.writestr("review.json", json_bytes(review))
        for name in sorted(source_bytes):
            archive.writestr(name, source_bytes[name])
    os.replace(temp, path)


def current_source_bytes(root: Path, manifest: dict, *, include_adapters: bool = False) -> dict[str, bytes]:
    paths = [*manifest["providerSources"], *(manifest["hostAdapters"] if include_adapters else [])]
    return {p: (root / p).read_bytes() for p in paths}


def snapshot_active(root: Path, *, overwrite: bool = False, review: dict | None = None) -> Path:
    manifest, revision, lock = active_state(root)
    target = root / REVISION_DIR / f"{revision['revisionID']}.zip"
    snapshot_revision = dict(revision)
    snapshot_revision["snapshotIncludesAdapters"] = True
    snapshot_revision["adapterUnitSHA256"] = lock["adapterUnitSHA256"]
    payload = current_source_bytes(root, manifest, include_adapters=True)
    if target.exists() and not overwrite:
        existing = load_archive(target, active_manifest=manifest)
        stored_revision = existing["revision"]
        if (not existing["snapshotIncludesAdapters"]
                or existing["providerUnitSHA256"] != revision["providerUnitSHA256"]
                or existing["adapterUnitSHA256"] != lock["adapterUnitSHA256"]
                or stored_revision.get("revisionID") != revision.get("revisionID")
                or stored_revision.get("kind") != revision.get("kind")
                or existing["manifest"].get("providerSources") != manifest.get("providerSources")
                or existing["manifest"].get("hostAdapters") != manifest.get("hostAdapters")
                or stored_revision.get("upstreamCommit") != revision.get("upstreamCommit")):
            raise RevisionError(f"stored revision ID already exists with different identity or source bytes: {target}")
        if review is not None and existing.get("review") != review:
            raise RevisionError(f"stored revision ID already exists with different review evidence: {target}")
        return target
    write_archive(target, manifest, snapshot_revision, payload, review)
    checked = load_archive(target, active_manifest=manifest)
    if (checked["providerUnitSHA256"] != revision["providerUnitSHA256"]
            or checked["adapterUnitSHA256"] != lock["adapterUnitSHA256"]):
        raise RevisionError("snapshot archive did not reproduce active provider and adapter bytes")
    return target

def candidate_report(root: Path, archive: dict) -> dict:
    manifest, revision, _ = active_state(root)
    if archive["manifest"]["hostAdapters"] != manifest["hostAdapters"]:
        raise RevisionError("candidate host adapter membership differs from active DerPlay-owned adapters")
    current = provider_hashes(root, manifest)
    delta = diff_provider(current, archive["hashes"])
    return {"activeRevisionID": revision["revisionID"],
            "candidateRevisionID": archive["revision"]["revisionID"],
            "activeProviderUnitSHA256": unit_hash(current),
            "candidateProviderUnitSHA256": archive["providerUnitSHA256"], **delta}


def atomic_write(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp")
    temp.write_bytes(content)
    os.replace(temp, path)


def install_archive(root: Path, archive: dict, *, regenerate_project: bool) -> None:
    manifest_path, revision_path, lock_path = (root / MANIFEST_FILE, root / REVISION_FILE, root / LOCK_FILE)
    project_path = root / "TDSCarKit.xcodeproj/project.pbxproj"
    original_manifest = manifest_path.read_bytes()
    original_revision = revision_path.read_bytes()
    original_lock = lock_path.read_bytes()
    original_project = project_path.read_bytes() if project_path.exists() else None
    source_dir, adapter_dir = root / SOURCE_ROOT, root / ADAPTER_ROOT
    stage_source, backup_source = root / ENGINE / ".Source-staging", root / ENGINE / ".Source-rollback"
    stage_adapter, backup_adapter = root / ENGINE / ".Adapter-staging", root / ENGINE / ".Adapter-rollback"
    if any(p.exists() for p in (stage_source, backup_source, stage_adapter, backup_adapter)):
        raise RevisionError("stale source staging/rollback directory exists; inspect before continuing")
    includes_adapters = archive["snapshotIncludesAdapters"]
    try:
        for path, content in archive["entries"].items():
            if path.startswith(SOURCE_ROOT + "/"):
                staged = stage_source / Path(path).relative_to(SOURCE_ROOT)
            elif includes_adapters and path.startswith(ADAPTER_ROOT + "/"):
                staged = stage_adapter / Path(path).relative_to(ADAPTER_ROOT)
            else:
                continue
            staged.parent.mkdir(parents=True, exist_ok=True)
            staged.write_bytes(content)
        if not stage_source.is_dir():
            raise RevisionError("candidate staging produced no provider source directory")
        if includes_adapters and not stage_adapter.is_dir():
            raise RevisionError("rollback staging produced no host-adapter source directory")

        os.replace(source_dir, backup_source)
        os.replace(stage_source, source_dir)
        if includes_adapters:
            os.replace(adapter_dir, backup_adapter)
            os.replace(stage_adapter, adapter_dir)
        atomic_write(manifest_path, json_bytes(archive["manifest"]))
        active_revision = dict(archive["revision"])
        active_revision["status"] = "active"
        active_revision.pop("snapshotIncludesAdapters", None)
        if active_revision.get("kind") == "reviewed-upstream":
            active_revision["activeUpstreamCommit"] = active_revision.get("upstreamCommit")
        active_revision["adapterUnitSHA256"] = local_source_lock(root)["adapterUnitSHA256"]
        atomic_write(revision_path, json_bytes(active_revision))
        atomic_write(lock_path, json_bytes(local_source_lock(root)))
        new_manifest = load_engine_sources(root)
        old_manifest = json.loads(original_manifest)
        membership_changed = (new_manifest["providerSources"] != old_manifest["providerSources"]
                              or new_manifest["hostAdapters"] != old_manifest["hostAdapters"])
        if membership_changed:
            if not regenerate_project:
                raise RevisionError("provider/adapter source membership changed; rerun with project regeneration enabled")
            subprocess.run([sys.executable, str(root / "Tools/generate_project.py")], cwd=root, check=True)
        current_lock = local_source_lock(root)
        if json.loads(lock_path.read_text(encoding="utf-8")) != current_lock:
            raise RevisionError("installed provider/adapter lock failed verification")
        installed_revision = read_json(revision_path)
        if (installed_revision.get("providerUnitSHA256") != current_lock["providerUnitSHA256"]
                or installed_revision.get("adapterUnitSHA256") != current_lock["adapterUnitSHA256"]):
            raise RevisionError("installed revision metadata failed verification")
        shutil.rmtree(backup_source, ignore_errors=True)
        if backup_adapter.exists():
            shutil.rmtree(backup_adapter, ignore_errors=True)
    except Exception:
        # A staging/write/first rename failure can occur before the live
        # tree has moved. Never remove the live tree unless its backup exists.
        if backup_source.exists():
            if source_dir.exists():
                shutil.rmtree(source_dir)
            os.replace(backup_source, source_dir)
        if stage_source.exists():
            shutil.rmtree(stage_source)
        if includes_adapters and backup_adapter.exists():
            if adapter_dir.exists():
                shutil.rmtree(adapter_dir)
            os.replace(backup_adapter, adapter_dir)
        if stage_adapter.exists():
            shutil.rmtree(stage_adapter)
        atomic_write(manifest_path, original_manifest)
        atomic_write(revision_path, original_revision)
        atomic_write(lock_path, original_lock)
        if original_project is not None:
            atomic_write(project_path, original_project)
        raise

def apply_candidate(root: Path, candidate_path: Path, *, regenerate_project: bool = True) -> dict:
    require_clean(root)
    manifest, revision, lock = active_state(root)
    archive = load_archive(candidate_path, active_manifest=manifest)
    if archive["revision"].get("kind") != "reviewed-upstream":
        raise RevisionError("apply accepts only a reviewed upstream candidate")
    report = candidate_report(root, archive)
    if not report["changed"]:
        raise RevisionError("candidate has no provider source changes")
    review = archive["review"]
    validate_review(review, archive["revision"], archive["providerUnitSHA256"],
                    current_revision=revision, current_hash=lock["providerUnitSHA256"],
                    current_adapter_hash=lock["adapterUnitSHA256"],
                    changed_paths=report["changed"], require_base=True)
    upstream_manifest = read_json(root / "Upstream/manifest.json")
    if archive["revision"].get("upstreamRepository") != upstream_manifest.get("repository"):
        raise RevisionError("candidate repository does not match the pinned CarWithin upstream")
    reviewed = upstream_manifest.get("latestReviewed", {})
    if archive["revision"].get("upstreamCommit") != reviewed.get("commit"):
        raise RevisionError("candidate commit is not the exact latestReviewed upstream snapshot; review/pin the snapshot first")
    if archive["revision"].get("upstreamSnapshotSHA256") != reviewed.get("sha256"):
        raise RevisionError("candidate snapshot SHA256 does not match Upstream/manifest.json")
    evidence = review.get("evidence", {})
    for key, relpath in (("sourceMapSHA256", "Upstream/SourceMap.json"),
                         ("integrationLedgerSHA256", "Upstream/IntegrationLedger.json")):
        expected = sha256((root / relpath).read_bytes())
        if evidence.get(key) != expected:
            raise RevisionError(f"candidate review evidence is stale: {relpath}")
    report_path = evidence.get("provenanceReportPath")
    report_hash = evidence.get("provenanceReportSHA256")
    if not isinstance(report_path, str):
        raise RevisionError("candidate review is missing a provenance report path")
    report_file = root / safe_archive_path(report_path)
    if not report_path.startswith("Upstream/review-evidence/") or not report_file.is_file() or sha256(report_file.read_bytes()) != report_hash:
        raise RevisionError("candidate provenance report is missing or has changed")

    # Every changed provider file must point back to an exact file in one of the
    # immutable pinned snapshots and to a hash-bound review artifact.
    snapshots = {}
    for pin_name in ("baseline", "latestReviewed"):
        pin = upstream_manifest.get(pin_name, {})
        commit = pin.get("commit")
        archive_path = pin.get("archive")
        if not HEX40.fullmatch(str(commit or "")) or not isinstance(archive_path, str):
            raise RevisionError(f"upstream manifest has an invalid {pin_name} pin")
        snapshot_file = root / safe_archive_path(archive_path)
        if not snapshot_file.is_file() or sha256(snapshot_file.read_bytes()) != pin.get("sha256"):
            raise RevisionError(f"immutable upstream {pin_name} snapshot is missing or changed")
        snapshots[commit] = archive_files(snapshot_file)
    source_map = read_json(root / "Upstream/SourceMap.json")
    for path, decision in review["decisions"].items():
        origin_commit = decision["originCommit"]
        origin_path = decision["originPath"]
        origin_files = snapshots.get(origin_commit)
        if origin_files is None or origin_path not in origin_files:
            raise RevisionError(f"review origin does not exist in a pinned upstream snapshot: {path}")
        if sha256(origin_files[origin_path]) != decision["originSHA256"]:
            raise RevisionError(f"review origin bytes do not match the pinned upstream snapshot: {path}")
        evidence_path = root / safe_archive_path(decision["evidencePath"])
        if not evidence_path.is_file() or sha256(evidence_path.read_bytes()) != decision["evidenceSHA256"]:
            raise RevisionError(f"changed path review evidence is missing or changed: {path}")
        route = source_map.get("routes", {}).get(origin_path, {})
        destinations = set(route.get("destinations", []))
        destinations.update(route.get("originDestinations", {}).get(origin_commit, []))
        if path in archive["manifest"]["providerSources"]:
            if path not in destinations and path != origin_path:
                raise RevisionError(f"reviewed origin is not mapped to changed provider destination: {path}")
        elif not (destinations & set(archive["manifest"]["providerSources"])):
            raise RevisionError(f"removed provider source has no reviewed replacement destination: {path}")

    revisions_dir = root / REVISION_DIR
    candidate_store = revisions_dir / f"{archive['revision']['revisionID']}.zip"
    if candidate_store.exists():
        stored = load_archive(candidate_store, active_manifest=manifest)
        if (not stored["snapshotIncludesAdapters"]
                or stored["providerUnitSHA256"] != archive["providerUnitSHA256"]
                or stored["revision"].get("revisionID") != archive["revision"].get("revisionID")
                or stored["manifest"].get("providerSources") != archive["manifest"].get("providerSources")
                or stored["manifest"].get("hostAdapters") != manifest["hostAdapters"]
                or stored["adapterUnitSHA256"] != lock["adapterUnitSHA256"]):
            raise RevisionError("candidate revision ID already exists with different identity or paired adapter bytes")
    current_archive = snapshot_active(root)
    install_archive(root, archive, regenerate_project=regenerate_project)
    snapshot_active(root, review=review)
    return {"backup": str(current_archive.relative_to(root)), "installed": str(candidate_store.relative_to(root)), **report}


# A provider/adapter pair does not contain the rest of the product. Compare the
# original committed integration context before allowing an in-place pair-only
# rollback. Cross-version changes to these roots require a whole Git checkout.
ROLLBACK_CONTEXT_PATHS = (
    "App", "Modules", "Sources", "Native", "Vendor", "ThirdParty", "Legacy62Original",
    "ProjectionWidget", "Package.swift", "Tools/generate_project.py", "Tools/native_link_membership.py",
    "Upstream/manifest.json", "Upstream/SourceMap.json", "Upstream/IntegrationLedger.json",
)


def checkpoint_matches_archive(root: Path, commit: str, archive: dict) -> bool:
    """Bind a checkpoint to a complete stored pair, not just its revision name."""
    def blob(path: str) -> bytes:
        return subprocess.run(["git", "show", f"{commit}:{path}"], cwd=root,
                              check=True, capture_output=True).stdout
    try:
        revision = json.loads(blob(str(REVISION_FILE)))
        lock = json.loads(blob(str(LOCK_FILE)))
        manifest = json.loads(blob(str(MANIFEST_FILE)))
        return (archive["snapshotIncludesAdapters"] and revision.get("status") == "active"
                and revision.get("revisionID") == archive["revision"]["revisionID"]
                and lock.get("providerUnitSHA256") == archive["providerUnitSHA256"]
                and lock.get("adapterUnitSHA256") == archive["adapterUnitSHA256"]
                and revision.get("providerUnitSHA256") == archive["providerUnitSHA256"]
                and revision.get("adapterUnitSHA256") == archive["adapterUnitSHA256"]
                and manifest == archive["manifest"]
                and all(blob(path) == archive["entries"][path] for path in all_engine_paths(manifest)))
    except (subprocess.CalledProcessError, ValueError, KeyError, TypeError):
        return False


def require_matching_rollback_context(root: Path, archive: dict) -> str:
    # The first committed occurrence of a pair is its original integration
    # context. A later partial rollback must not become the reference context.
    history = git(root, "log", "--reverse", "--format=%H", "HEAD", "--", str(REVISION_FILE)).stdout.splitlines()
    original = next((commit for commit in history if checkpoint_matches_archive(root, commit, archive)), None)
    if original is None:
        raise RevisionError("no committed matching integration context; restore a verified full project checkpoint")
    changed = git(root, "diff", "--name-only", original, "HEAD", "--", *ROLLBACK_CONTEXT_PATHS).stdout.splitlines()
    current = load_engine_sources(root)
    # If membership is unchanged, the generated project should not have drifted
    # either. With changed membership, the existing generator restores it.
    if (all_engine_paths(current) == all_engine_paths(archive["manifest"])
            and git(root, "diff", "--name-only", original, "HEAD", "--",
                    "TDSCarKit.xcodeproj").stdout.strip()):
        changed.append("TDSCarKit.xcodeproj")
    if changed:
        raise RevisionError("pair-only rollback would mix incompatible integration contexts; "
                            f"restore-checkpoint {archive['revision']['revisionID']} {original} <new-directory>. "
                            "Changed context: " + ", ".join(changed[:12]) +
                            (f" (+{len(changed)-12} more)" if len(changed) > 12 else ""))
    return original


def rollback_revision(root: Path, revision_id: str, *, regenerate_project: bool = True) -> dict:
    require_clean(root)
    manifest, current_revision, _ = active_state(root)
    if not REVISION_ID.fullmatch(revision_id):
        raise RevisionError("invalid rollback revision ID")
    target = root / REVISION_DIR / f"{revision_id}.zip"
    archive = load_archive(target, active_manifest=manifest)
    if archive["revision"].get("revisionID") != revision_id:
        raise RevisionError("rollback archive revision ID does not match requested ID")
    original_context = require_matching_rollback_context(root, archive)
    current_archive = snapshot_active(root)
    install_archive(root, archive, regenerate_project=regenerate_project)
    return {"backup": str(current_archive.relative_to(root)), "restored": str(target.relative_to(root)),
            "fromRevisionID": current_revision["revisionID"], "toRevisionID": revision_id,
            "matchingIntegrationCommit": original_context}


def restore_checkpoint(root: Path, revision_id: str, commit: str, destination: Path) -> dict:
    """Recover the entire matching project in a separate detached worktree.

    A source-pair rollback alone does not recover the historical SourceMap,
    SDK/shared sources, project generator or acceptance tools. Require a
    reachable exact Git commit and match its engine bytes to the stored pair.
    No checkout/reset of the active branch, network or publication is involved.
    """
    if not REVISION_ID.fullmatch(revision_id) or not HEX40.fullmatch(commit):
        raise RevisionError("a valid revision ID and full 40-character checkpoint commit are required")
    destination = destination.resolve()
    if destination.exists() or destination.is_relative_to(root.resolve()):
        raise RevisionError("choose a new destination outside the active project")
    if git(root, "merge-base", "--is-ancestor", commit, "HEAD", check=False).returncode:
        raise RevisionError("checkpoint must be reachable from the active local history")
    archive = load_archive(root / REVISION_DIR / f"{revision_id}.zip")
    if not archive["snapshotIncludesAdapters"] or archive["revision"]["revisionID"] != revision_id:
        raise RevisionError("the stored archive is not the requested paired revision")
    if not checkpoint_matches_archive(root, commit, archive):
        raise RevisionError("checkpoint does not match the stored revision and paired source membership")
    git(root, "worktree", "add", "--detach", str(destination), commit)
    try:
        verified = verify_active(destination)
        if git(destination, "status", "--porcelain=v1").stdout.strip():
            raise RevisionError("restored checkpoint is not clean")
    except Exception:
        git(root, "worktree", "remove", str(destination), check=False)
        raise
    return {"commit": commit, "tree": git(destination, "rev-parse", "HEAD^{tree}").stdout.strip(),
            "worktree": str(destination), "scope": "full historical source checkout; Apple/device acceptance separate", **verified}


def all_engine_paths(manifest: dict) -> list[str]:
    return [*manifest["providerSources"], *manifest["hostAdapters"]]


def verify_active(root: Path) -> dict:
    manifest, revision, lock = active_state(root)
    return {"revisionID": revision["revisionID"], "providerFiles": len(manifest["providerSources"]),
            "adapterFiles": len(manifest["hostAdapters"]), "providerUnitSHA256": lock["providerUnitSHA256"],
            "adapterUnitSHA256": lock["adapterUnitSHA256"]}



def record_local_revision(root: Path, revision_id: str) -> dict:
    """Record a committed DerPlay adapter-only revision without changing provider bytes."""
    require_clean(root)
    if not REVISION_ID.fullmatch(revision_id):
        raise RevisionError("invalid local revision ID")
    load_engine_sources(root)
    lock = read_json(root / LOCK_FILE)
    expected_lock = local_source_lock(root)
    if lock != expected_lock:
        raise RevisionError("record the current provider/adapter byte lock before recording a local revision")
    previous = read_json(root / REVISION_FILE)
    if previous.get("providerUnitSHA256") != lock["providerUnitSHA256"]:
        raise RevisionError("local adapter revision cannot change provider bytes; use a reviewed upstream candidate")
    if previous.get("adapterUnitSHA256") == lock["adapterUnitSHA256"]:
        raise RevisionError("no DerPlay host-adapter byte change to record")
    if revision_id == previous.get("revisionID") or (root / REVISION_DIR / f"{revision_id}.zip").exists():
        raise RevisionError(f"local revision ID already exists or repeats the active ID: {revision_id}")
    previous_archive_path = root / REVISION_DIR / f"{previous['revisionID']}.zip"
    if not previous_archive_path.is_file():
        raise RevisionError("snapshot the previous provider/adapter pair before changing host adapters")
    previous_archive = load_archive(previous_archive_path)
    if (not previous_archive["snapshotIncludesAdapters"]
            or previous_archive["revision"].get("revisionID") != previous.get("revisionID")
            or previous_archive["providerUnitSHA256"] != previous.get("providerUnitSHA256")
            or previous_archive["adapterUnitSHA256"] != previous.get("adapterUnitSHA256")):
        raise RevisionError("previous rollback snapshot does not match the active provider/adapter baseline")
    current_commit = git(root, "rev-parse", "HEAD").stdout.strip()
    revision = {
        "schemaVersion": 1,
        "revisionID": revision_id,
        "kind": "local-integrated",
        "status": "active",
        "sourceCommit": current_commit,
        "derivedFromRevisionID": previous.get("revisionID"),
        "activeUpstreamCommit": previous.get("upstreamCommit") or previous.get("activeUpstreamCommit"),
        "upstreamRepository": previous.get("upstreamRepository"),
        "providerUnitSHA256": lock["providerUnitSHA256"],
        "adapterUnitSHA256": lock["adapterUnitSHA256"],
    }
    atomic_write(root / REVISION_FILE, json_bytes(revision))
    snapshot = snapshot_active(root)
    return {"revisionID": revision_id, "sourceCommit": current_commit,
            "providerUnitSHA256": lock["providerUnitSHA256"],
            "adapterUnitSHA256": lock["adapterUnitSHA256"],
            "snapshot": snapshot.relative_to(root).as_posix()}

def list_revisions(root: Path) -> list[dict]:
    result = []
    folder = root / REVISION_DIR
    if not folder.exists():
        return result
    for path in sorted(folder.glob("*.zip")):
        archive = load_archive(path)
        result.append({"revisionID": archive["revision"]["revisionID"],
                       "kind": archive["revision"]["kind"],
                       "providerUnitSHA256": archive["providerUnitSHA256"],
                       "adapterUnitSHA256": archive.get("adapterUnitSHA256"),
                       "snapshotIncludesAdapters": archive["snapshotIncludesAdapters"],
                       "archive": path.relative_to(root).as_posix()})
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("verify", help="verify active provider/adapter locks and revision identity")
    local = sub.add_parser("record-local", help="record a committed DerPlay host-adapter-only revision")
    local.add_argument("revision_id")
    snapshot = sub.add_parser("snapshot", help="archive the current provider and host-adapter pair for rollback")
    snapshot.add_argument("--overwrite", action="store_true")
    inspect = sub.add_parser("inspect", help="compare a complete candidate archive without modifying the worktree")
    inspect.add_argument("candidate", type=Path)
    apply = sub.add_parser("apply", help="atomically install a reviewed upstream provider candidate")
    apply.add_argument("candidate", type=Path)
    apply.add_argument("--no-regenerate-project", action="store_true")
    rollback = sub.add_parser("rollback", help="restore a previously stored complete provider revision")
    rollback.add_argument("revision_id")
    rollback.add_argument("--no-regenerate-project", action="store_true")
    checkout = sub.add_parser("restore-checkpoint", help="restore a matching full project checkpoint in a new isolated worktree")
    checkout.add_argument("revision_id")
    checkout.add_argument("commit", help="exact local Git checkpoint commit (40 characters)")
    checkout.add_argument("destination", type=Path)
    sub.add_parser("list", help="list stored provider revisions")
    args = parser.parse_args()
    try:
        if args.command == "verify":
            result = verify_active(ROOT)
        elif args.command == "record-local":
            result = record_local_revision(ROOT, args.revision_id)
        elif args.command == "snapshot":
            require_clean(ROOT)
            path = snapshot_active(ROOT, overwrite=args.overwrite)
            result = {"snapshot": path.relative_to(ROOT).as_posix(), **verify_active(ROOT)}
        elif args.command == "inspect":
            manifest, _, _ = active_state(ROOT)
            candidate = load_archive(args.candidate, active_manifest=manifest)
            result = candidate_report(ROOT, candidate)
        elif args.command == "apply":
            result = apply_candidate(ROOT, args.candidate, regenerate_project=not args.no_regenerate_project)
        elif args.command == "rollback":
            result = rollback_revision(ROOT, args.revision_id, regenerate_project=not args.no_regenerate_project)
        elif args.command == "restore-checkpoint":
            result = restore_checkpoint(ROOT, args.revision_id, args.commit, args.destination)
        else:
            result = {"revisions": list_revisions(ROOT)}
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0
    except (RevisionError, OSError, ValueError, KeyError, json.JSONDecodeError, subprocess.CalledProcessError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())

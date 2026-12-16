#!/usr/bin/env python3
"""Verify pinned CarWithin snapshots and patch evidence against manifest hashes."""
from pathlib import Path
import hashlib, json, zipfile

ROOT = Path(__file__).resolve().parents[1]
manifest = json.loads((ROOT / "Upstream/manifest.json").read_text(encoding="utf-8"))
for key in ("baseline", "latestReviewed", "upstreamPatch"):
    item = manifest[key]
    path = ROOT / item["archive" if key != "upstreamPatch" else "path"]
    assert path.is_file(), f"missing pinned evidence: {path}"
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    assert actual == item["sha256"], f"SHA256 mismatch: {path}"
    if path.suffix == ".zip":
        with zipfile.ZipFile(path) as zf:
            bad = zf.testzip()
            assert bad is None, f"corrupt ZIP member: {bad}"
    print(f"PASS: {path.relative_to(ROOT)} ({actual})")
assert manifest["baseline"]["commit"].startswith("ffc00a14")
assert manifest["latestReviewed"]["commit"].startswith("75d6b348")
for relative in manifest.get("analysisEvidence", []):
    evidence = ROOT / relative
    assert evidence.is_file(), f"missing analysis evidence: {evidence}"
    print(f"PASS: {relative}")
for item in manifest.get("reviewCandidates", []):
    path = ROOT / item["archive"]
    assert hashlib.sha256(path.read_bytes()).hexdigest() == item["sha256"]
    with zipfile.ZipFile(path) as zf:
        assert zf.testzip() is None
    print(f"PASS: review candidate bytes: {item['archive']} (not promoted)")
print("PASS: upstream pin metadata")

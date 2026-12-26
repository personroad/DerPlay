#!/usr/bin/env python3
"""Validate the declared CarWithin / DerPlay source ownership boundary."""
from __future__ import annotations
import fnmatch, json, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "Architecture/ownership.json"

def fail(message: str) -> None:
    print(f"FAIL: {message}")
    raise SystemExit(1)

def main() -> int:
    data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    rules = data.get("rules", [])
    if not rules:
        fail("ownership rules are empty")
    owners = {r.get("owner") for r in rules}
    required = {"carwithin-core", "derplay-integration", "derplay-application", "shared-boundary", "app-host-configuration"}
    missing = required - owners
    if missing:
        fail(f"missing owner categories: {sorted(missing)}")

    # Every known shared path must be accounted for. A deleted path is retained in
    # the audit list with an explicit tombstone, not silently forgotten.
    removed = set(data.get("intentionallyRemovedSharedPaths", []))
    for rel in data.get("sharedFilesFromThreeWayAudit", []):
        if rel in removed:
            continue
        if not (ROOT / rel).is_file():
            fail(f"known shared path missing without tombstone: {rel}")

    # The reusable core must not import product UI or app-owned adapters.
    core = ROOT / "Sources/DerPlayProtocolCore"
    forbidden = ("import DerPlay", "import UIKit", "import SwiftUI", "App/DerPlay")
    for source in core.rglob("*.swift"):
        text = source.read_text(encoding="utf-8", errors="replace")
        for token in forbidden:
            if token in text:
                fail(f"upstream core boundary violation: {source.relative_to(ROOT)} contains {token!r}")

    # Ensure every Swift file in the DerPlay-owned tree is covered by an app or
    # integration ownership rule.
    app_patterns = [r["pattern"] for r in rules if r["owner"] in {"derplay-integration", "derplay-application"}]
    for source in (ROOT / "App/DerPlay").rglob("*.swift"):
        rel = source.relative_to(ROOT).as_posix()
        if not any(fnmatch.fnmatch(rel, pattern) for pattern in app_patterns):
            fail(f"DerPlay-owned source is not covered by ownership rules: {rel}")

    for rel in data.get("retiredDerPlayPaths", []):
        if (ROOT / rel).exists():
            fail(f"retired DerPlay implementation path was reintroduced: {rel}")

    # Standalone DerPlay integration packages must be covered by explicit ownership
    # rules as well; they must not silently drift back into the upstream-owned tree.
    integration_patterns = [r["pattern"] for r in rules if r.get("owner") == "derplay-integration"]
    package_roots = sorted((ROOT / "Modules").glob("DerPlay*/Sources"))
    package_files = [source for package_root in package_roots for source in package_root.rglob("*.swift")]
    for source in package_files:
        rel = source.relative_to(ROOT).as_posix()
        if not any(fnmatch.fnmatch(rel, pattern) for pattern in integration_patterns):
            fail(f"DerPlay integration package source is not covered by ownership rules: {rel}")
        text = source.read_text(encoding="utf-8", errors="replace")
        for token in ("import DerPlayProtocolCore", "import CarWithinCore", "import UIKit", "import SwiftUI"):
            if token in text:
                fail(f"integration policy package depends on host/upstream implementation: {rel} contains {token!r}")

    print("PASS: ownership manifest is valid")
    print(f"PASS: {len(data['sharedFilesFromThreeWayAudit'])} overlapping upstream paths are tracked")
    print(f"PASS: {len(package_files)} extracted integration package sources are ownership-checked")
    print(f"PASS: {len(data.get('retiredDerPlayPaths', []))} migrated source paths remain retired")
    print(f"PASS: {len(removed)} deleted shared paths have explicit tombstones")
    print("PASS: CarWithin core has no DerPlay/UI imports")
    print(f"PASS: {len(list((ROOT / 'App/DerPlay').rglob('*.swift')))} DerPlay Swift files are covered")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())

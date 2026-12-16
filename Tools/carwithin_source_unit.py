#!/usr/bin/env python3
"""Authoritative CarWithin provider/host-adapter membership and byte lock."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOT = "Engines/CarWithin/Source"
ADAPTER_ROOT = "Engines/CarWithin/Adapter"


def _safe_files(root: Path, paths: list[str], expected_root: str, label: str) -> list[str]:
    if paths != sorted(paths) or len(paths) != len(set(paths)):
        raise ValueError(f"{label} must be unique and sorted")
    for value in paths:
        rel = PurePosixPath(value)
        if rel.is_absolute() or ".." in rel.parts or "." in rel.parts or not value.startswith(expected_root + "/"):
            raise ValueError(f"invalid {label} path: {value}")
        path = root / value
        if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(root.resolve()):
            raise ValueError(f"invalid {label} file: {value}")
    return paths


def load_engine_sources(root: Path = ROOT) -> dict:
    manifest = json.loads((root / "Engines/CarWithin/EngineSources.json").read_text(encoding="utf-8"))
    if manifest.get("schemaVersion") != 2:
        raise ValueError("unsupported CarWithin source manifest; expected schemaVersion 2")
    if (manifest.get("sourceRoot"), manifest.get("adapterRoot")) != (SOURCE_ROOT, ADAPTER_ROOT):
        raise ValueError("unexpected CarWithin source roots")

    provider = _safe_files(root, manifest.get("providerSources", []), SOURCE_ROOT, "providerSources")
    adapters = _safe_files(root, manifest.get("hostAdapters", []), ADAPTER_ROOT, "hostAdapters")
    actual_provider = sorted(p.relative_to(root).as_posix() for p in (root / SOURCE_ROOT).rglob("*.swift") if p.is_file())
    actual_adapters = sorted(p.relative_to(root).as_posix() for p in (root / ADAPTER_ROOT).rglob("*.swift") if p.is_file())
    if provider != actual_provider or not provider:
        raise ValueError("providerSources does not exactly cover the CarWithin provider implementation")
    if adapters != actual_adapters:
        raise ValueError("hostAdapters does not exactly cover the DerPlay-owned host adapter")

    all_names = [Path(p).name for p in [*provider, *adapters]]
    retained = [*root.glob("App/*.swift"), *(root / "App/DerPlay").rglob("*.swift"),
                *(root / "Sources/TDSCarKitCore").rglob("*.swift")]
    if len(all_names) != len(set(all_names)) or set(all_names) & {p.name for p in retained}:
        raise ValueError("CarWithin exclusion basename collision")

    for path in [*manifest.get("sharedHostSources", []), *manifest.get("sharedDependencies", [])]:
        rel = PurePosixPath(path)
        if rel.is_absolute() or ".." in rel.parts or "." in rel.parts:
            raise ValueError(f"invalid shared dependency path: {path}")
        if not (root / path).exists():
            raise ValueError(f"missing shared host dependency: {path}")
    return manifest


def all_engine_sources(manifest: dict) -> list[str]:
    return sorted([*manifest["providerSources"], *manifest["hostAdapters"]])


def provider_hashes(root: Path = ROOT, manifest: dict | None = None) -> dict[str, str]:
    manifest = manifest or load_engine_sources(root)
    return {path: hashlib.sha256((root / path).read_bytes()).hexdigest()
            for path in manifest["providerSources"]}


def adapter_hashes(root: Path = ROOT, manifest: dict | None = None) -> dict[str, str]:
    manifest = manifest or load_engine_sources(root)
    return {path: hashlib.sha256((root / path).read_bytes()).hexdigest()
            for path in manifest["hostAdapters"]}


def _unit_hash(hashes: dict[str, str]) -> str:
    return hashlib.sha256(json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def local_source_lock(root: Path = ROOT) -> dict:
    manifest = load_engine_sources(root)
    provider = provider_hashes(root, manifest)
    adapters = adapter_hashes(root, manifest)
    combined = {**provider, **adapters}
    return {
        "schemaVersion": 2,
        "scope": "Local CarWithin provider and DerPlay host-adapter bytes only; not an upstream release or complete binary dependency lock.",
        "manifestSHA256": hashlib.sha256((root / "Engines/CarWithin/EngineSources.json").read_bytes()).hexdigest(),
        "providerSHA256": provider,
        "providerUnitSHA256": _unit_hash(provider),
        "adapterSHA256": adapters,
        "adapterUnitSHA256": _unit_hash(adapters),
        "sourceUnitSHA256": _unit_hash(combined),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--excluded-names", action="store_true")
    mode.add_argument("--implementation-files", action="store_true")
    mode.add_argument("--adapter-files", action="store_true")
    mode.add_argument("--all-files", action="store_true")
    mode.add_argument("--record-lock", action="store_true")
    mode.add_argument("--verify-lock", action="store_true")
    args = parser.parse_args()
    manifest = load_engine_sources()
    if args.record_lock or args.verify_lock:
        lock = ROOT / "Engines/CarWithin/Version.lock.json"
        expected = local_source_lock()
        if args.record_lock:
            lock.write_text(json.dumps(expected, indent=2) + "\n", encoding="utf-8")
        elif json.loads(lock.read_text(encoding="utf-8")) != expected:
            raise SystemExit("local source unit lock mismatch: review provider and adapter changes before recording a new lock")
        print("Provider SHA256:", expected["providerUnitSHA256"])
        print("Host-adapter SHA256:", expected["adapterUnitSHA256"])
        print("Combined source-unit SHA256:", expected["sourceUnitSHA256"])
    elif args.excluded_names:
        print(" ".join(Path(p).name for p in all_engine_sources(manifest)))
    elif args.implementation_files:
        print("\n".join(manifest["providerSources"]))
    elif args.adapter_files:
        print("\n".join(manifest["hostAdapters"]))
    elif args.all_files:
        print("\n".join(all_engine_sources(manifest)))
    else:
        print(f"PASS: {len(manifest['providerSources'])} provider files and {len(manifest['hostAdapters'])} DerPlay host adapters have separate ownership")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

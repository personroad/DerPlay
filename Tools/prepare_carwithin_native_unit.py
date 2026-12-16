#!/usr/bin/env python3
"""Stage the actual local CarWithin source unit as an isolated SwiftPM library.

The staging directory is disposable. No checked-in package or duplicate runtime
is added to the app, and no provider file is patched for the standalone build.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
from pathlib import Path

from carwithin_source_unit import ROOT, load_engine_sources, local_source_lock

ENTRY_FILES = (
    "Engines/CarWithin/Adapter/CarWithinProviderEntry.swift",
    "Engines/CarWithin/Adapter/CarWithinInfoEntry.swift",
)
SHARED_FILES = (
    "App/ProjectionAudioSession.swift",
    "App/ProjectionDisplayCompatibility.swift",
    "App/DerPlay/Adapters/ReceiverProjectionSource.swift",
)


def stage(work: Path, root: Path = ROOT) -> dict:
    root = root.resolve()
    manifest = load_engine_sources(root)
    if not set(ENTRY_FILES) <= set(manifest["hostAdapters"]):
        raise ValueError("active adapter revision lacks the native provider entry files")
    if not set(SHARED_FILES) <= set(manifest["sharedHostSources"]):
        raise ValueError("native provider shared source membership disagrees with manifest")
    if local_source_lock(root) != json.loads((root / "Engines/CarWithin/Version.lock.json").read_text()):
        raise ValueError("active provider/adapter source lock is invalid")
    work.mkdir(parents=True, exist_ok=True)
    provider = work / "CarWithinNativeUnit"
    consumer = work / "CarWithinNativeConsumer"
    # Never overwrite an existing package; the caller supplies a fresh staging path.
    provider.mkdir()
    consumer.mkdir()
    target = provider / "Sources/CarWithinNativeUnit"
    target.mkdir(parents=True)
    files = sorted([*manifest["providerSources"], *ENTRY_FILES, *SHARED_FILES,
                    *(p.relative_to(root).as_posix() for p in (root / "Sources/TDSCarKitCore").rglob("*.swift"))])
    copied = {}
    for rel in files:
        dest = target / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / rel, dest)
        copied[rel] = hashlib.sha256(dest.read_bytes()).hexdigest()
    shutil.copytree(root / "Sources/CTDSCarKitCrypto", provider / "Sources/CTDSCarKitCrypto")
    contracts = json.dumps(str(root / "Modules/DerPlayIntegrationContracts"), ensure_ascii=False)
    transport = json.dumps(str(root / "Modules/DerPlayCarWithinTransport"), ensure_ascii=False)
    (provider / "Package.swift").write_text(f'''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "CarWithinNativeUnit", platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "CarWithinNativeUnit", type: .dynamic, targets: ["CarWithinNativeUnit"])],
    dependencies: [.package(path: {contracts}), .package(path: {transport})],
    targets: [
        .target(name: "CTDSCarKitCrypto", linkerSettings: [.linkedFramework("Security")]),
        .target(name: "CarWithinNativeUnit", dependencies: ["CTDSCarKitCrypto",
            .product(name: "DerPlayIntegrationContracts", package: "DerPlayIntegrationContracts"),
            .product(name: "DerPlayCarWithinTransport", package: "DerPlayCarWithinTransport")])
    ])
''')
    (consumer / "Package.swift").write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "CarWithinNativeConsumer", platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../CarWithinNativeUnit")],
    targets: [.executableTarget(name: "CarWithinNativeConsumer", dependencies: [
        .product(name: "CarWithinNativeUnit", package: "CarWithinNativeUnit")])])
''')
    consumer_sources = consumer / "Sources/CarWithinNativeConsumer"
    consumer_sources.mkdir(parents=True)
    shutil.copyfile(root / "Tools/CarWithinNativeConsumer.swift", consumer_sources / "Consumer.swift")
    # An iPhoneOS consumer is a distinct dynamic library, not an executable
    # package product (iOS SwiftPM does not launch command-line executables).
    ios_consumer = work / "CarWithinIOSConsumer"
    ios_sources = ios_consumer / "Sources/CarWithinIOSConsumer"
    ios_sources.mkdir(parents=True)
    (ios_consumer / "Package.swift").write_text('''// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "CarWithinIOSConsumer", platforms: [.iOS(.v16)],
    products: [.library(name: "CarWithinIOSConsumer", type: .dynamic, targets: ["CarWithinIOSConsumer"])],
    dependencies: [.package(path: "../CarWithinNativeUnit")],
    targets: [.target(name: "CarWithinIOSConsumer", dependencies: [
        .product(name: "CarWithinNativeUnit", package: "CarWithinNativeUnit")])])
''')
    shutil.copyfile(root / "Tools/CarWithinIOSConsumer.swift", ios_sources / "Consumer.swift")
    crypto = {p.relative_to(provider).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
              for p in sorted((provider / "Sources/CTDSCarKitCrypto").rglob("*")) if p.is_file()}
    dependencies = {}
    for name in ("DerPlayIntegrationContracts", "DerPlayCarWithinTransport"):
        module = root / "Modules" / name
        for path in [module / "Package.swift", *sorted((module / "Sources").rglob("*"))]:
            if path.is_file():
                dependencies[path.relative_to(root).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    evidence = {"sourceFiles": copied, "nativeCryptoFiles": crypto, "packageSourceFiles": dependencies,
                "providerUnitSHA256": local_source_lock(root)["providerUnitSHA256"],
                "adapterUnitSHA256": local_source_lock(root)["adapterUnitSHA256"],
                "scope": "Standalone macOS runtime and iPhoneOS library linkage probes; not production iOS linkage."}
    (work / "SourceEvidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    return evidence


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    args = parser.parse_args()
    result = stage(args.work.resolve())
    print(f"Staged {len(result['sourceFiles'])} actual Swift files; provider SHA256 {result['providerUnitSHA256']}")

#!/usr/bin/env python3
"""Focused Swift semantic gate for the Build020 PXC declaration regression.

This is deliberately a small type-check fixture for the exact property/function
shape changed in PxcConnection.swift. The complete iOS target is still
semantically compiled by the Release xcodebuild job.
"""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "App/Protocols/EasyConn/PxcConnection.swift"
source = SOURCE.read_text(encoding="utf-8")

property_match = re.search(r"(?m)^\s*var directNativeRevision: Int\?\s*\{", source)
function_match = re.search(r"(?m)^\s*@discardableResult\s*\n\s*func waitForH264Request\(\) throws -> Int\s*\{", source)
assert property_match, "directNativeRevision computed property is missing"
assert function_match, "@discardableResult must decorate waitForH264Request()"
assert not re.search(
    r"(?m)^\s*@discardableResult\s*\n\s*var directNativeRevision\b", source
), "@discardableResult must not decorate a computed property"
assert source.count("func waitForH264Request() throws -> Int") == 1
for declaration in (
    "func requestDirectKeyframeIfNeeded(revision: Int) -> Bool",
    "func retireDirectVideoReferences(revision: Int)",
    "func offerDirectH264(_ data: Data, keyframe: Bool, revision: Int)",
    "var hasWrittenDirectVideo: Bool",
):
    assert declaration in source, f"Build020 direct FIFO interface changed unexpectedly: {declaration}"

swiftc = shutil.which("swiftc")
assert swiftc, "swiftc is required for the Swift semantic gate"

fixture = r'''
final class NativeCore {
    var directNativeRevision: Int? { 7 }
    func waitForMediaPull() throws -> Int { 42 }
}

final class PxcConnectionSemanticFixture {
    let openCfMoto: NativeCore? = NativeCore()

    var directNativeRevision: Int? {
        return openCfMoto?.directNativeRevision
    }

    @discardableResult
    func waitForH264Request() throws -> Int {
        if let openCfMoto { return try openCfMoto.waitForMediaPull() }
        return 0
    }
}

func exercise(_ connection: PxcConnectionSemanticFixture) throws {
    _ = connection.directNativeRevision
    _ = try connection.waitForH264Request()
}
'''
invalid_fixture = r'''
@discardableResult
var invalidComputedProperty: Int? { 1 }
'''
with tempfile.TemporaryDirectory(prefix="derplay-build021-swift-") as temp:
    temp = Path(temp)
    good = temp / "PxcConnectionSemanticFixture.swift"
    bad = temp / "InvalidDiscardableProperty.swift"
    good.write_text(fixture, encoding="utf-8")
    bad.write_text(invalid_fixture, encoding="utf-8")
    subprocess.run(
        [swiftc, "-swift-version", "5", "-typecheck", str(good)],
        check=True,
        timeout=45,
        capture_output=True,
        text=True,
    )
    rejected = subprocess.run(
        [swiftc, "-swift-version", "5", "-typecheck", str(bad)],
        timeout=45,
        capture_output=True,
        text=True,
    )
    assert rejected.returncode != 0, "Swift compiler unexpectedly accepted @discardableResult on a property"
    assert "@discardableResult" in rejected.stderr

print("PASS: production annotation placement, Build020 PXC interface, Swift 5 semantic type-check, invalid-property negative control")

# Build261: catch the actual pending-title vehicle model mismatch before Xcode.
import sys
subprocess.run([sys.executable, str(ROOT / 'Tools/test_pending_vehicle_title261.py')], check=True)

# Build278: exercise the real preview delivery/retirement callback in the
# existing preflight gate. Do not rely on a device-independent test being run manually.
subprocess.run([sys.executable, str(ROOT / 'Tools/test_preview_run_retirement.py')], check=True)

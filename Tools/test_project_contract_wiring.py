#!/usr/bin/env python3
from pathlib import Path

root = Path(__file__).resolve().parents[1]
project = (root / "TDSCarKit.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
assert "relativePath = Modules/DerPlayIntegrationContracts;" in project
assert "productName = DerPlayIntegrationContracts;" in project
assert 'path = "App/DerPlay/Adapters/DerPlayProjectionModeAdapter.swift"' in project
assert (root / "Modules/DerPlayIntegrationContracts/Package.swift").is_file()
print("PASS: local contract package is linked into the iOS app target")
print("PASS: app-owned mode adapter is included in generated Xcode sources")

assert "relativePath = Modules/DerPlayAutomotiveEasyConn;" in project
assert "productName = DerPlayAutomotiveEasyConn;" in project
assert (root / "Modules/DerPlayAutomotiveEasyConn/Package.swift").is_file()
print("PASS: DerPlay Automotive EasyConn adapter package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayVehicleProfiles;" in project
assert "productName = DerPlayVehicleProfiles;" in project
assert (root / "Modules/DerPlayVehicleProfiles/Package.swift").is_file()
print("PASS: DerPlay vehicle profile registry package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayReceiverSupport;" in project
assert "productName = DerPlayReceiverSupport;" in project
assert (root / "Modules/DerPlayReceiverSupport/Package.swift").is_file()
print("PASS: DerPlay receiver support package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayCarWithinTransport;" in project
assert "productName = DerPlayCarWithinTransport;" in project
assert (root / "Modules/DerPlayCarWithinTransport/Package.swift").is_file()
print("PASS: separate CarWithin Apple control listener package is linked into the iOS app target")

#!/usr/bin/env python3
"""Verify shared media, phone and Siri key routing for CarLife, EasyConn and CarLink."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
carlife = (ROOT / "App/Protocols/CarLife/CarLifeOutput.swift").read_text()
pxc = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Protocol/PxcSteering.swift").read_text()
direct = (ROOT / "App/Protocols/CarLink/CarLinkDirect.swift").read_text()
relay = (ROOT / "App/Protocols/CarLink/CarLinkRelay.swift").read_text()

for code in ("case 2, 3, 5, 6: .hookSwitch", "case 85: .playPause", "case 87: .next",
             "case 88: .previous", "case 126, 127: .playPause", "case 231: .siri"):
    assert code in carlife

assert "case home, back, select, knobPrevious, knobNext, previous, next, play, pause, playPause, siri, hookSwitch" in pxc
assert "case 0x1300, 0x1301: return .hookSwitch" in pxc
assert direct.count(".hookSwitch]") == 1
assert relay.count(".hookSwitch]") == 1
print("PASS: CarLife, EasyConn and CarLink media/call/Siri key routing")

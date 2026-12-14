#!/usr/bin/env python3
"""Regression checks for the selected, conflict-aware CarWithin upstream ports."""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]

def read(path):
    return (ROOT / path).read_text(encoding="utf-8")

annex = read("Sources/TDSCarKitCore/AnnexB.swift")
codec = read("Sources/TDSCarKitCore/VideoCodec.swift")
ws = read("Sources/TDSCarKitCore/WebSocketFraming.swift")
video = read("App/VideoOutputServer.swift")
pxc = read("App/PxcConnection.swift")
plist = read("App/Info.plist")
project = read("TDSCarKit.xcodeproj/project.pbxproj")

assert "unitRanges(in data: Data)" in annex
assert "lengthPrefixed(_ ranges: [Range<Int>], in data: Data)" in annex
assert "annexB(_ ranges: [Range<Int>], in data: Data)" in annex
assert "nalType(firstByte: UInt8)" in codec
assert "WebSocketFraming.appendHeader" in video
assert "AnnexB.unitRanges(in: accessUnit)" in video
assert "playerStats" in video, "DerPlay browser playback statistics must be preserved"
assert "Sources/TDSCarKitCore/WebSocketFraming.swift" in project
assert "private var lifecycle = PxcSessionLifecycle()" in pxc
assert "while lifecycle.releasingSockets { condition.wait() }" in pxc
assert "lifecycle.finishClose()" in pxc and "condition.broadcast()" in pxc
assert "_airplay._tcp" in plist and "NSLocalNetworkUsageDescription" in plist
assert "Bonjour 服务注册被 iOS 拒绝（NoAuth）" in read("Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift")
for path in ["App/PxcConnection.swift", "App/VideoOutputServer.swift", "Sources/TDSCarKitCore/AnnexB.swift", "Sources/TDSCarKitCore/VideoCodec.swift", "Sources/TDSCarKitCore/WebSocketFraming.swift"]:
    text = read(path)
    assert "<<<<<<<" not in text and ">>>>>>>" not in text and "=======" not in text, path
print("PASS: selected upstream media-core optimizations, WebSocket framing, PXC close synchronization, DerPlay diagnostics, and Bonjour authorization retained")

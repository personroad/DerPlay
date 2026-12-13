#!/usr/bin/env python3
"""Static regression guard for idle AirPlay screen-mirroring compatibility.

This checks that the AVSampleBufferDisplayLayer is not allocated or attached
when DerPlay opens, that it is created only for incoming video/PiP, and that
screen-capture/audio/lifecycle diagnostics remain wired. Device behavior still
requires an iPhone + AirPlay receiver test.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
surface = (ROOT / "App/H264Surface.swift").read_text()
receiver = (ROOT / "App/ReceiverViewController.swift").read_text()

assert "private var display: AVSampleBufferDisplayLayer?" in surface
assert "private var display = AVSampleBufferDisplayLayer()" not in surface

init_match = re.search(r"override init\(frame: CGRect\) \{(?P<body>.*?)\n    \}", surface, re.S)
assert init_match, "H264Surface initializer not found"
assert "AVSampleBufferDisplayLayer()" not in init_match.group("body")
assert "installDisplay" not in init_match.group("body")

layout_match = re.search(r"override func layoutSubviews\(\) \{(?P<body>.*?)\n    \}", surface, re.S)
assert layout_match and "guard let display else { return }" in layout_match.group("body")
assert "ensureDisplayLayerInstalled()" not in layout_match.group("body")

ensure_match = re.search(r"private func ensureDisplayLayerInstalled\(\).*?\n    \}", surface, re.S)
assert ensure_match and "AVSampleBufferDisplayLayer()" in ensure_match.group(0)
assert "layer.insertSublayer(display, at: 0)" in ensure_match.group(0)
assert surface.count("AVSampleBufferDisplayLayer()") == 1, "display layer must have one controlled allocation site"

enqueue_match = re.search(r"func enqueue\(accessUnit: Data, codec: VideoCodec\).*?\n    \}\n\n    func suspendForExternalOutput", surface, re.S)
assert enqueue_match and "ensureDisplayLayerInstalled()" in enqueue_match.group(0)
reset_match = re.search(r"func reset\(\).*?\n    \}", surface, re.S)
assert reset_match and "removeDisplayLayer()" in reset_match.group(0)
assert "display.flushAndRemoveImage()" in surface
assert "self.display = nil" in surface
assert "existingPictureInPictureLayer: AVSampleBufferDisplayLayer? { display }" in surface
pip = (ROOT / "App/CarPlayPictureInPicture.swift").read_text()
readiness = re.search(r"private func sourceReadinessChanged\(_ note: Notification\).*?\n    \}", pip, re.S)
assert readiness and "existingPictureInPictureLayer" in readiness.group(0)
assert "surface.pictureInPictureLayer" not in readiness.group(0), "late AVKit notification must not recreate an idle display layer"

assert "UIScreen.capturedDidChangeNotification" in receiver
assert "screenCaptureStateChanged(_ note: Notification)" in receiver
assert "screen.isCaptured" in receiver
assert "session.category.rawValue" in receiver
assert "session.mode.rawValue" in receiver
assert "session.categoryOptions.rawValue" in receiver
assert "audioRouteChanged" in receiver
assert "H264Surface initialized; displayLayer=\\(videoSurface.hasDisplayLayer)" in receiver
for event in ("willResignActive", "didBecomeActive", "willEnterForeground", "didEnterBackground"):
    assert f'logScreenCaptureDiagnostics("{event}")' in receiver, event

print("PASS: no idle AVSampleBufferDisplayLayer; lazy first-video creation; release on reset; screen-capture/audio/lifecycle diagnostics wired")

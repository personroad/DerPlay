#!/usr/bin/env python3
"""Static regression guard for normal iPhone system Screen Mirroring.

The app must decline iOS non-interactive external-display scenes (otherwise a
second DerPlay window replaces normal mirroring), while keeping its optional
in-app AirPlay HLS sender isolated and explicitly user-selected. Device behavior
still requires an iPhone + UxPlay test.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
surface = (ROOT / "App/H264Surface.swift").read_text()
receiver = (ROOT / "App/DerPlay/UI/ReceiverViewController.swift").read_text()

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
# The important iOS 16–26 fix: don't attach DerPlay's SceneDelegate/window to
# the non-interactive external-display scene offered by system Screen Mirroring.
app_delegate = (ROOT / "App/DerPlay/Application/AppDelegate.swift").read_text()
scene_guard = re.search(r"func application\(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,.*?\n    }", app_delegate, re.S)
assert scene_guard and "connectingSceneSession.role == .windowApplication" in scene_guard.group(0)
assert "configuration.delegateClass = nil" in scene_guard.group(0)
assert scene_guard.group(0).index("guard connectingSceneSession.role == .windowApplication") < scene_guard.group(0).index("configuration.delegateClass = SceneDelegate.self")
scene_connect = re.search(r"func scene\(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions\).*?\n    }", app_delegate, re.S)
assert scene_connect and "session.role == .windowApplication" in scene_connect.group(0)
assert scene_connect.group(0).index("session.role == .windowApplication") < scene_connect.group(0).index("UIWindow(windowScene:")

# Keep system mirroring OS-owned while restoring a separate, on-demand app media route.
assert "static let menuOrder: [Self] = [.browser, .airPlay, .carLinkDirect" in receiver
assert "row(HeadUnitOutput.airPlay.title" in receiver
assert "config.airPlayStreamID = outputMode == .airPlay ? UUID() : nil" in receiver
assert "installAirPlayRoutePickerIfNeeded()" in receiver
assert "picker.prioritizesVideoDevices = true" in receiver
assert "player.allowsExternalPlayback = true" in receiver
assert "player.usesExternalPlaybackWhileExternalScreenIsActive = false" in receiver
assert "savedCandidate == .airPlay ? .browser : savedCandidate" not in receiver
assert 'defaults.set(HeadUnitOutput.browser.rawValue, forKey: "headUnitOutputV2")' not in receiver
# The runtime _airplay._tcp service in CarPlayControlListener is the incoming CarPlay
# accessory endpoint; it is not the app's outgoing HLS media route. Keep it.
native = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
assert 'type: "_airplay._tcp"' in (ROOT / "App/Protocols/CarPlay/Transport/CarPlayControlListener.swift").read_text()
assert "airPlayStreamID: configuration.airPlayStreamID" in native
print("PASS: external-display scenes declined; iPhone system mirroring remains OS-owned; app AirPlay HLS is selectable, session-scoped and explicitly routed")

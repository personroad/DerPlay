#!/usr/bin/env python3
"""Static regression guard for normal iPhone system Screen Mirroring.

The app must decline iOS non-interactive external-display scenes (otherwise a
second DerPlay window replaces normal mirroring), while preserving the native
CarPlay accessory and keeping the retired outgoing video service absent. Device behavior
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

# The outgoing video mode was explicitly retired in Build024. The native
# incoming accessory and system screen mirroring are still independent.
assert "static let menuOrder: [Self] = [.browser, .carLinkDirect" in receiver
assert "case browser, carLife, tailing = 3," in receiver
assert 'let retiredVideoOutput = savedOutput == 2' in receiver
assert 'let restoredOutput: HeadUnitOutput = retiredVideoOutput ? .browser : savedCandidate' in receiver
assert 'defaults.set(false, forKey: "videoOutputEnabled")' in receiver
assert 'defaults.set(HeadUnitOutput.browser.rawValue, forKey: "headUnitOutputV2")' in receiver
assert 'func audioRouteChanged(' in receiver and 'self.refreshHandlebarBluetooth()' in receiver
native = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
config = (ROOT / "App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift").read_text()
video = (ROOT / "App/DerPlay/Outputs/Browser/VideoOutputServer.swift").read_text()
mp4 = (ROOT / "App/DerPlay/Outputs/Browser/FragmentedMP4.swift").read_text()
for source in (receiver, native, config, video, mp4):
    for retired in ('airPlayStreamID', 'onAirPlayReady', 'CarPlayHLS', 'AVRoutePickerView', 'hlsKeyframeTimer', '/airplay/', 'airPlayOutputSections'):
        assert retired not in source, retired
assert 'type: "_airplay._tcp"' in (ROOT / "App/Protocols/CarPlay/Transport/CarPlayControlListener.swift").read_text()
assert (ROOT / "App/Protocols/CarPlay/Authentication/AirPlayCredentials.swift").is_file()
assert 'local.tds.carkit.airplay' in (ROOT / "App/Protocols/CarPlay/Authentication/AirPlayCredentials.swift").read_text()
assert 'enum FragmentedMP4' in mp4
print("PASS: external-display scenes declined; system mirroring remains OS-owned; standalone outgoing video service retired; native accessory and browser MP4 retained")

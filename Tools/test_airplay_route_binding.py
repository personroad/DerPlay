#!/usr/bin/env python3
"""Regression guard for optional in-app AirPlay video output and system mirroring coexistence."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
receiver = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
native = (root / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
video = (root / "App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift").read_text()
scene = (root / "App/DerPlay/Application/AppDelegate.swift").read_text()

menu = next(line for line in receiver.splitlines() if "static let menuOrder: [Self]" in line)
assert ".airPlay" in menu, "AirPlay video output must remain selectable"
assert receiver.count("row(HeadUnitOutput.airPlay.title") == 1, "AirPlay must appear exactly once in Interconnection Mode"
assert "![.browser, .airPlay, .carLinkDirect, .carLife, .automotiveEasyConn].contains(mode)" in receiver, "AirPlay row must not be duplicated by the vehicle list"
assert "config.airPlayStreamID = outputMode == .airPlay ? UUID() : nil" in receiver, "HLS must be session-scoped and only enabled for AirPlay mode"
assert "airPlayStreamID: configuration.airPlayStreamID" in native
assert "if let airPlayStreamID, let airPlayAddress" in video
assert "private func installAirPlayRoutePickerIfNeeded()" in receiver
assert "picker.prioritizesVideoDevices = true" in receiver
assert "airPlayActionsRow.insertArrangedSubview(picker, at: 0)" in receiver
assert ".control(CWL(\"AirPlay 视频设备\"), icon: (\"airplayvideo\", .systemBlue), airPlayActionsRow)" in receiver
assert "player.allowsExternalPlayback = true" in receiver
assert "player.usesExternalPlaybackWhileExternalScreenIsActive = false" in receiver, "don't auto-route AVPlayer when system screen mirroring is active"
assert "private var isAirPlayRoutePickerEnabled: Bool" in receiver
assert "return item.status == .readyToPlay" in receiver
assert "airPlayRoutePicker?.isUserInteractionEnabled = isAirPlayRoutePickerEnabled" in receiver
assert "airPlayRoutePicker?.isUserInteractionEnabled = false" in receiver
assert "AVRoutePickerView.player" not in receiver, "the macOS-only player property must not be used on iOS"
# The incoming CarPlay accessory publishes this service so iPhone can discover DerPlay.
# It is not the outgoing AVPlayer/HLS route and must not be removed as a side effect.
assert 'type: "_airplay._tcp"' in (root / "App/Protocols/CarPlay/Transport/CarPlayControlListener.swift").read_text()
# System mirroring must continue to use the primary iPhone window, not an app-owned external scene.
assert "connectingSceneSession.role == .windowApplication" in scene
assert "configuration.delegateClass = nil" in scene
print("PASS: optional app AirPlay HLS is on-demand and selectable; explicit AVRoutePickerView route; no automatic external-playback takeover; system mirror scene guard retained")

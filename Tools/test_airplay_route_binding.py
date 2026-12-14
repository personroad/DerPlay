#!/usr/bin/env python3
"""Static regression guard for the iOS AirPlay route-picker API surface."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
receiver = (root / "App/ReceiverViewController.swift").read_text()
server = (root / "App/VideoOutputServer.swift").read_text()

start = receiver.index("private func startAirPlayTransport()")
end = receiver.index("@objc private func airPlayAudioRouteChanged()", start)
route_block = receiver[start:end]
assert "private let airPlayRoutePicker = AVRoutePickerView()" in receiver
assert "airPlayRoutePicker.player" not in receiver,     "AVRoutePickerView.player is macOS-only and unavailable on iOS"
assert "player.allowsExternalPlayback = true" in route_block
assert "player.usesExternalPlaybackWhileExternalScreenIsActive = true" in route_block
assert "AirPlay 使用 iOS 系统媒体路由选择器" in route_block
assert "player.replaceCurrentItem(with: item)" not in route_block or "let item = AVPlayerItem(url: url)" in route_block
assert "AirPlay 播放器：item={1}" in receiver, "retain player-state diagnostics"
assert "AirPlay HTTP：" in server, "retain receiver HTTP request diagnostics"
assert "#if DEBUG\n    private func logAirPlayRequest" not in server,     "HTTP diagnostics must be available in Release"
print("PASS: iOS AVRoutePickerView API is valid; AVPlayer external playback and HLS diagnostics retained")

#!/usr/bin/env python3
from pathlib import Path

root = Path(__file__).resolve().parents[1]
receiver = (root / "App/ReceiverViewController.swift").read_text()
server = (root / "App/VideoOutputServer.swift").read_text()

start = receiver.index("private func startAirPlayTransport()")
end = receiver.index("@objc private func airPlayAudioRouteChanged()", start)
route_block = receiver[start:end]
assert "airPlayRoutePicker.player = player" in route_block, "route picker must target the active AVPlayer"
assert route_block.index("airPlayRoutePicker.player = player") < route_block.index("player.replaceCurrentItem(with: item)"),     "bind the picker before playback begins"
assert "airPlayRoutePicker.player = nil" in receiver, "clear the route-picker binding on teardown"
assert "AirPlay 播放器：item={1}" in receiver, "retain player-state diagnostics"
assert "AirPlay HTTP：" in server, "retain receiver HTTP request diagnostics"
assert "#if DEBUG\n    private func logAirPlayRequest" not in server, "HTTP diagnostics must be available in Release"
print("PASS: AirPlay route picker targets AVPlayer; teardown clears it; player and HLS request diagnostics are retained")

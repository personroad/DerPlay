#!/usr/bin/env python3
"""Regression guard: DerPlay must not start its own AirPlay video sender.

The product now relies on iOS Control Center's normal Screen Mirroring. This
check ensures the experimental AVPlayer/HLS sender cannot be selected or
advertised by the app. System audio routing remains available through iOS.
"""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
receiver = (root / "App/ReceiverViewController.swift").read_text()
info = (root / "App/Info.plist").read_text()
ui = (root / "App/DerPlay/Views/DerPlayGlassUI.swift").read_text()
actions = (root / "App/DerPlay/Adapters/DerPlayHomeActions.swift").read_text()

menu = next(line for line in receiver.splitlines() if "static let menuOrder: [Self]" in line)
assert ".airPlay" not in menu, "app-level AirPlay video output must not be selectable"
assert "row(HeadUnitOutput.airPlay.title" not in receiver
assert "airPlayRoutePicker" not in receiver
assert "airPlayPicker" not in ui and "AVRoutePickerView" not in ui
assert "airPlayPicker" not in actions
assert "config.airPlayStreamID = UUID()" not in receiver, "do not start the app-level HLS sender"
assert "_airplay._tcp" not in info, "do not advertise DerPlay as an AirPlay receiver/sender"
# Preserve normal browser and instrument outputs; the operating system owns
# Control Center screen mirroring independently of these app output modes.
assert ".browser" in menu and ".automotiveEasyConn" in menu
print("PASS: DerPlay app-level AirPlay video sender disabled; iPhone system Screen Mirroring remains OS-owned")

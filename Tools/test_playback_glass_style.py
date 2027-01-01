#!/usr/bin/env python3
"""Static regression for the primary action; native rendering requires iOS."""
from pathlib import Path
import plistlib
import re
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
controller = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
coordinator = (root / "App/DerPlay/Coordinators/DerPlayShellCoordinator.swift").read_text()
palette = (root / "App/DerPlay/Views/DerPlayGlassUI.swift").read_text()

assert 'startButton.configuration = .filled()' in controller  # initial/fallback configuration
assert 'let glass =' in controller and 'var configuration = glass ?? .filled()' in controller
assert 'nativeButtonConfiguration(prominent: true)' in controller
assert 'startButton.tintAdjustmentMode = .normal' in controller
assert 'startButton.backgroundColor = .clear' in controller
assert 'startButton.configuration?.cornerStyle = .capsule' in controller
assert not re.search(r'startButton\.configuration\?\.background\.backgroundColor\s*=', controller)
assert 'return prominent ? .prominentGlass() : .glass()' in palette
assert 'return !UIAccessibility.isReduceTransparencyEnabled' in palette
refresh = coordinator.split('func refreshPlayback(', 1)[1].split('func installConnectionLayer(', 1)[0]
assert 'refreshPending ? DerPlayGlassPalette.refreshYellow : (active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen)' in refresh
assert 'static let startGreen = UIColor.systemGreen' in palette
assert 'static let refreshYellow = UIColor.systemYellow' in palette
assert 'static let stopRed = UIColor.systemRed' in palette
assert 'button.configuration?.baseBackgroundColor = color' in refresh
assert 'button.tintColor = color' in refresh
assert 'button.backgroundColor =' not in refresh and 'button.configuration?.background.backgroundColor =' not in refresh
assert 'layer?.active = active' in refresh
assert "configuration.baseBackgroundColor != color" in palette
assert "button.backgroundColor = .clear" in palette.split("private func updatePlaybackBacking()", 1)[1].split("func updateButtonAppearance()", 1)[0]
assert "private let playbackTitle" not in palette and "playbackTitle" not in palette
assert "let iconSize: CGFloat = 30" in palette
assert "button.setNeedsUpdateConfiguration()" in palette
assert "playbackContent.alpha =" not in palette
app = plistlib.loads((root / 'App/Info.plist').read_bytes())
project = (root / 'DerPlay.xcodeproj/project.pbxproj').read_text()
assert re.findall(r'CURRENT_PROJECT_VERSION = "([^"]+)"', project) == [app['CFBundleVersion']] * 2
print("PASS: native prominent glass playback with filled fallback, icon-only playback, semantic colors, fallback and App/Widget build alignment (static only)")

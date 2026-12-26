#!/usr/bin/env python3
"""Verify retirement of audio readiness restarts and preserve performance restart budget."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
configuration = (ROOT / "App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift").read_text()
controller = (ROOT / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
for retired in ("BrowserAudioRestartBudget", "onBrowserAudioRenegotiationNeeded", "recheckBrowserAudioAdmission", "forBrowserAudioNegotiation"):
    assert retired not in configuration + controller + receiver
assert "projectionRestart.admitPerformanceRestart()" in controller
fixture = r'''import Foundation
let performance = ProjectionRestartCoordinator()
precondition(performance.admitPerformanceRestart())
precondition(performance.admitPerformanceRestart())
precondition(!performance.admitPerformanceRestart())
print("PASS: no readiness-triggered audio restart; existing performance budget retained")
'''
restart = (ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/ProjectionRestartCoordinator.swift").read_text()
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / "main.swift"
    source.write_text(restart + "\n" + fixture)
    binary = Path(tmp) / "test"
    subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

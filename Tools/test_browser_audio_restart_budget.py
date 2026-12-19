#!/usr/bin/env python3
"""Compile the production browser-audio renegotiation budget and verify isolation."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
configuration = (ROOT / "App/ReceiverConfiguration.swift").read_text()
controller = (ROOT / "App/ReceiverViewController.swift").read_text()
start = configuration.index("struct BrowserAudioRestartBudget {")
end = configuration.index("\nstruct ReceiverConfiguration", start)
policy = configuration[start:end]

assert "browserAudioRestartBudget.request(reason: reason, foreground: foreground)" in controller
assert "restartCarPlay(reason: reason, forBrowserAudioNegotiation: true)" in controller
assert "browserAudioRestartBudget.admitRestart()" in controller
assert "browserAudioRestartBudget.reset()" in controller
assert "browserAudioRestartBudget.takePendingReason()" in controller
callback = controller[controller.index("receiver.onBrowserAudioRenegotiationNeeded ="):
                      controller.index("receiver.onBrowserDisplay =", controller.index("receiver.onBrowserAudioRenegotiationNeeded ="))]
assert "requestRestart(" not in callback, "audio renegotiation must not consume performance restart budget"

fixture = r'''import Foundation
// POLICY
var audio = BrowserAudioRestartBudget()
precondition(audio.restartCount == 0)
precondition(audio.request(reason: "late browser", foreground: true) == .restart)
precondition(audio.admitRestart())
precondition(audio.restartCount == 1)
// A deferred background transition coalesces to the latest stable readiness.
precondition(audio.request(reason: "browser disconnected", foreground: false) == .deferred)
precondition(audio.request(reason: "browser reconnected", foreground: false) == .deferred)
precondition(audio.takePendingReason() == "browser reconnected")
precondition(audio.admitRestart())
precondition(audio.restartCount == 2)
precondition(audio.takePendingReason() == nil)
// Audio restarts have a dedicated bounded budget; four transitions are allowed
// independently of the existing two performance restarts.
precondition(audio.request(reason: "disconnect", foreground: true) == .restart)
precondition(audio.admitRestart())
precondition(audio.request(reason: "reconnect", foreground: true) == .restart)
precondition(audio.admitRestart())
precondition(audio.restartCount == 4)
precondition(audio.request(reason: "flapping", foreground: true) == .exhausted)
precondition(!audio.admitRestart())
precondition(audio.takePendingReason() == nil)
audio.reset()
precondition(audio.restartCount == 0)
precondition(audio.request(reason: "new manual projection", foreground: true) == .restart)
// Existing performance restarts remain an independent policy and do not share
// state with the browser audio budget.
let performance = ProjectionRestartCoordinator()
precondition(performance.admitPerformanceRestart())
precondition(performance.admitPerformanceRestart())
precondition(!performance.admitPerformanceRestart())
precondition(audio.restartCount == 0)
print("PASS: browser audio restart budget, background coalescing, manual reset, and independent performance budget")
'''.replace("// POLICY", policy)
restart = (ROOT / "Modules/DerPlayCore/Sources/DerPlayCore/ProjectionRestartCoordinator.swift").read_text()
with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp) / "main.swift"
    source.write_text(restart + "\n" + fixture)
    binary = Path(tmp) / "test"
    subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(source), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

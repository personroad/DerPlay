#!/usr/bin/env python3
"""Audio session ownership and interruption regression.

Default: fail-closed source checks plus actual portable Swift queue/lease/gate tests.
--static-only: run source checks without claiming Swift runtime coverage.
No mode proves physical AVAudioSession behavior.
"""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--static-only", action="store_true")
args = parser.parse_args()

owner_path = root / "App/ProjectionAudioSession.swift"
owner = owner_path.read_text()
# Independent product and engine modules import this shared owner. A source-level
# reference without a public declaration silently passed earlier static checks.
for declaration in (
    r"public\s+static\s+func\s+activateAuxiliaryPlayback\s*\(",
    r"public\s+static\s+func\s+prepareProjectionPlayback\s*\(",
    r"public\s+enum\s+ProjectionRoute\s*:",
):
    assert len(re.findall(declaration, owner)) == 1, declaration

for name in ("BackgroundKeepAlive", "CarPlayPictureInPicture"):
    s = (root / f"App/{name}.swift").read_text()
    marker = ("try ProjectionAudioSession.renderQueue.sync {" if name == "BackgroundKeepAlive"
              else "ProjectionAudioSession.renderQueue.async { [weak self] in")
    assert s.count(marker) == 1
    start = s.index(marker)
    if name == "CarPlayPictureInPicture":
        assert "renderQueue.sync" not in s
        assert "self.audioGeneration == generation" in s
        assert "self.audioTicket === ticket" in s
        assert "guard waitingForReadiness, audioReady" in s
    expected = "true" if name == "BackgroundKeepAlive" else "false"
    assert s.index(f"activateAuxiliaryPlayback(ensureMixing: {expected})", start) > start
    assert "session.setActive(" not in s and "session.setCategory(" not in s
assert "dispatchPrecondition(condition: .onQueue(renderQueue))" in owner
assert "ensureMixing && session.category == .playback" in owner
assert "session.category != .playback && session.category != .playAndRecord" in owner

s = (root / "App/BackgroundKeepAlive.swift").read_text()
assert s.count("queue: nil) { [weak self]") == 3
assert s.count("guard self?.observerGeneration == generation else { return }") == 3
assert "guard let self, self.observerGeneration == generation, self.isRunning" in s
assert s.index("observers = [") < s.index("guard play(reason: nil)")
assert "guard isRunning, player?.isPlaying != true, recoveryTicket == nil" in s
revive = s[s.index("    private func revive("):s.index("    private func play(")]
initial = s[s.index("    private func play("):s.index("    private func startPlayer(")]
assert s.count("ProjectionAudioSession.renderQueue.sync") == 1
assert "ProjectionAudioSession.renderQueue.sync" in initial
assert "renderQueue.sync" not in revive
assert s.index("audioLease.acquire()") < s.index("guard play(reason: nil)")
assert revive.index("guard ticket.claim()") < revive.index("activateAuxiliaryPlayback(")
assert revive.index("self.recoveryTicket === ticket") < revive.index("self.startPlayer(")
assert revive.index("self.observerGeneration == generation") < revive.index("self.startPlayer(")
assert "self.player?.stop()" in revive and "audioLease.release()" not in revive
began = s[s.index("if type == .began"):s.index("guard type == .ended")]
assert "self.cancelRecovery()" in began
ended = s[s.index("guard type == .ended"):s.index("center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification")]
assert 'self.revive(reason: CWL("音频中断结束"))' in ended
# Build017 records the resume hint without making it a playback recovery gate.
assert 'let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)' in ended
assert 'shouldResume=\\(options.contains(.shouldResume))' in ended
assert ended.count('options.contains(.shouldResume)') == 1
assert "audioLease.release()" not in ended
# Exact non-comment statements prevent the diagnostic from changing recovery policy.
assert [line.strip() for line in ended.splitlines() if line.strip() and not line.strip().startswith("//")][:4] == [
    'guard type == .ended else { return }',
    'let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)',
    'self.onLog?("Background audio interruption evidence: ended; shouldResume=\\(options.contains(.shouldResume)); playback recovery is not microphone permission")',
    'self.revive(reason: CWL("音频中断结束"))',
]
reset = s[s.index("center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification"):s.index("center.addObserver(forName: AVAudioSession.routeChangeNotification")]
assert reset.index("self?.cancelRecovery()") < reset.index("self?.player = nil") < reset.index("self?.revive(")
assert "ProjectionAudioSession.endMediaSession(" not in s
assert "ProjectionAudioSession.deactivateSessionIfIdle(holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld })" in s
assert "releaseSpeakerOverride: true" not in s
retire = s[s.index("    private func retireRequest()"):s.index("    private func revive(")]
assert retire.index("observerGeneration = UUID()") < retire.index("observers.forEach(")
assert retire.index("cancelRecovery()") < retire.index("audioLease.release()")
assert retire.index("player?.stop()") < retire.index("audioLease.release()")
assert "retireRequest()" in s[s.index("guard play(reason: nil)"):s.index("// Catches every other")]
print("PASS: shared public API, serialized initial start, async recovery, interruption, activation cancellation, generation, and release wiring (static)")

if args.static_only:
    print("NOT RUN: Swift queue/activation ticket tests and Apple cross-module compile")
    raise SystemExit(0)

# The portable activation ticket guards queued work across interruption and teardown.
ticket = s[s.index("final class AuxiliaryAudioActivationTicket"):s.index("/// PiP and the silent player")]
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp) / "main.swift"
    p.write_text("import Foundation\n" + ticket + """
let cancelled = AuxiliaryAudioActivationTicket()
cancelled.cancel(); cancelled.cancel()
precondition(!cancelled.claim())
let claimed = AuxiliaryAudioActivationTicket()
precondition(claimed.claim())
claimed.cancel()
precondition(!claimed.claim())
let contested = AuxiliaryAudioActivationTicket()
let claimLock = NSLock()
var claimCount = 0
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    if contested.claim() {
        claimLock.lock(); claimCount += 1; claimLock.unlock()
    }
}
precondition(claimCount == 1)
// Block the actual native queue and cancel pending work before it can claim
// activation. A new generation may subsequently activate; the old cannot.
let blocked = DispatchSemaphore(value: 0)
let permit = DispatchSemaphore(value: 0)
let queued = AuxiliaryAudioActivationTicket()
let fresh = AuxiliaryAudioActivationTicket()
let nativeQueue = ProjectionAudioSession.renderQueue
nativeQueue.async { blocked.signal(); permit.wait() }
blocked.wait()
nativeQueue.async {
    precondition(!queued.claim(), "retired request reached activation")
    precondition(fresh.claim())
}
queued.cancel()
permit.signal()
nativeQueue.sync {}
print("PASS: actual activation ticket skips canceled queued work, permits fresh work and grants only one claim")

let q = ProjectionAudioSession.renderQueue
var total = 0
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    q.sync { total += 1; ProjectionAudioSession.streamDidStart(); ProjectionAudioSession.streamDidStop() }
}
precondition(total == 1000)
print("PASS: 1000 serialized operations on actual shared queue")
""")
    binary = Path(tmp) / "test"
    subprocess.run(["swiftc", "-swift-version", "5", str(owner_path), str(p), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

#!/usr/bin/env python3
"""Audio session ownership and interruption regression.

Default: fail-closed source checks plus actual portable Swift queue/lease/gate tests.
--static-only: run source checks without claiming Swift runtime coverage.
--apple-cross-module: additionally type-check independent iPhoneOS consumers and
actual host lifecycle sources against the shared module (requires Xcode).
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
parser.add_argument("--apple-cross-module", action="store_true")
args = parser.parse_args()
if args.static_only and args.apple_cross_module:
    parser.error("Apple module test requires a compiler")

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
assert "AVAudioSessionInterruptionOptionKey" in s and "options.contains(.shouldResume)" in s
assert "guard isRunning, resumeGate.mayRevive, player?.isPlaying != true" in s
revive = s[s.index("    private func revive("):s.index("    private func play(")]
initial = s[s.index("    private func play("):s.index("    private func startPlayer(")]
assert s.count("ProjectionAudioSession.renderQueue.sync") == 1
assert "ProjectionAudioSession.renderQueue.sync" in initial
assert "recoveryTicket == nil" in revive
assert "renderQueue.sync" not in revive
assert revive.index("audioLease.acquire()") < revive.index("renderQueue.async")
assert revive.index("guard ticket.claim()") < revive.index("activateAuxiliaryPlayback(")
assert revive.index("self.recoveryTicket === ticket") < revive.index("self.startPlayer(")
assert revive.index("self.observerGeneration == generation") < revive.index("self.startPlayer(")
assert revive.index("self.resumeGate.mayRevive") < revive.index("self.startPlayer(")
failure = revive[revive.index("if !ok {"):]
assert failure.index("self.player?.stop()") < failure.index("self.audioLease.release()")
began = s[s.index("if type == .began"):s.index("guard type == .ended")]
assert "self.cancelRecovery()" in began
reset = s[s.index("center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification"):s.index("center.addObserver(forName: AVAudioSession.routeChangeNotification")]
assert reset.index("self?.cancelRecovery()") < reset.index("self?.player = nil") < reset.index("self?.revive(")
resume = s[s.index("case .resume:"):s.index("case .suspend:")]
suspend = s[s.index("case .suspend:"):s.index("center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification")]
assert resume.index("self.audioLease.acquire()") < resume.index("self.revive(")
assert suspend.index("self.player?.pause()") < suspend.index("self.audioLease.release()")
assert "self.revive(" not in suspend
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
    print("NOT RUN: Swift queue/resume/activation ticket tests and Apple cross-module compile")
    raise SystemExit(0)

# Extract exactly the portable activation ticket and resume gate. The shared
# lease is exercised independently by test_pip_audio_lease.py.
gate = s[s.index("private struct BackgroundAudioResumeGate"):s.index("/// Keeps CarWithin running")]
ticket = s[s.index("final class AuxiliaryAudioActivationTicket"):s.index("/// PiP and the silent player")]
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp) / "main.swift"
    p.write_text("import Foundation\n" + ticket + gate + """
func testResumeGate() {
    var gate = BackgroundAudioResumeGate()
    precondition(gate.mayRevive)
    precondition(gate.ended(shouldResume: true) == .ignore)
    gate.began(); gate.began()
    precondition(!gate.mayRevive)
    precondition(gate.ended(shouldResume: true) == .resume)
    precondition(gate.mayRevive)
    precondition(gate.ended(shouldResume: false) == .ignore)
    precondition(gate.mayRevive)
    gate.began()
    precondition(gate.ended(shouldResume: false) == .suspend)
    precondition(!gate.mayRevive)
    // Duplicate/orphan interruption ends cannot bypass the no-resume decision.
    precondition(gate.ended(shouldResume: true) == .ignore)
    precondition(!gate.mayRevive)
    // A genuine new interruption can be paired with later explicit system permission.
    gate.began()
    precondition(!gate.mayRevive)
    precondition(gate.ended(shouldResume: true) == .resume)
    precondition(gate.mayRevive)
    gate.began()
    precondition(gate.ended(shouldResume: false) == .suspend)
    gate = BackgroundAudioResumeGate()
    precondition(gate.mayRevive)
}
testResumeGate()
print("PASS: actual resume gate permits paired shouldResume, latches denial and ignores duplicate/orphan end")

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

if args.apple_cross_module:
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    compiler = ["xcrun", "--sdk", "iphoneos", "swiftc", "-swift-version", "5",
                "-target", "arm64-apple-ios16.0", "-sdk", sdk]
    with tempfile.TemporaryDirectory() as tmp:
        temp = Path(tmp)
        subprocess.run(compiler + ["-emit-module", "-enable-library-evolution",
                                    "-module-name", "DerPlayNativeBoundary",
                                    "-emit-module-path", str(temp / "DerPlayNativeBoundary.swiftmodule"),
                                    str(owner_path), str(root / "Sources/TDSCarKitCore/Localization.swift")], check=True)
        for module, body in {
            "AuxiliaryHostConsumer": """
                func activate() throws {
                    try ProjectionAudioSession.activateAuxiliaryPlayback(ensureMixing: true)
                }
            """,
            "ProjectionProviderConsumer": """
                func prepare() throws -> ProjectionAudioSession.ProjectionRoute {
                    let route = try ProjectionAudioSession.prepareProjectionPlayback(
                        needsMicrophone: false, holdsBackgroundAudioSession: false)
                    if route == .virtualCarPlayRedirectedToSpeaker { return .systemSelected }
                    return route
                }
            """,
        }.items():
            consumer = temp / (module + ".swift")
            consumer.write_text("import DerPlayNativeBoundary\n" + body)
            subprocess.run(compiler + ["-typecheck", "-I", tmp, "-module-name", module, str(consumer)], check=True)
        print("PASS: independent iPhoneOS App/provider consumers type-check the actual shared module")

        # The real app uses the module-wide import below. Keep AVFoundation/AVKit and the
        # lifecycle implementations real while substituting only the video surface boundary.
        surface = temp / "PiPSurface.swift"
        surface.write_text("""
import AVFoundation
final class H264Surface {
    var pictureInPictureLayer: AVSampleBufferDisplayLayer { AVSampleBufferDisplayLayer() }
    var existingPictureInPictureLayer: AVSampleBufferDisplayLayer? { nil }
    var isReadyForPictureInPicture: Bool { false }
    func replacePictureInPictureLayer() {}
}
""")
        subprocess.run(compiler + [
            "-typecheck", "-I", tmp, "-module-name", "AuxiliaryAudioLifecycleHost",
            str(root / "Native/CarWithinSharedImports.swift"),
            str(root / "App/BackgroundKeepAlive.swift"),
            str(root / "App/CarPlayPictureInPicture.swift"),
            str(surface),
        ], check=True)
        print("PASS: iPhoneOS host keep-alive and PiP sources type-check against the actual shared module")
else:
    print("NOT RUN: Apple cross-module compile (requires --apple-cross-module and Xcode)")

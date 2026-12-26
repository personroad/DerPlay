#!/usr/bin/env python3
"""Exercise the shared host lease bookkeeping, plus PiP callback wiring.
AVKit transitions and AVAudioSession effects require Apple device tests.
--static-only checks source wiring without claiming Swift runtime coverage.
"""
import argparse
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--static-only", action="store_true")
args = parser.parse_args()
s = (root/'App/CarPlayPictureInPicture.swift').read_text()
background = (root/'App/BackgroundKeepAlive.swift').read_text()
pip_lease = s[s.index('    private let audioLease'):s.index('    private let surface:')]
lease = background[background.index('final class AuxiliaryAudioLease'):background.index('/// Keeps the background audio task alive')]
ticket = background[background.index('final class AuxiliaryAudioActivationTicket'):background.index('/// PiP and the silent player')]
assert 'holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld }' in (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert background.count('private let audioLease = AuxiliaryAudioLease()') == 1
assert s.count('private let audioLease = AuxiliaryAudioLease()') == 1
assert lease.index('let becameIdle = Self.count == 0') < lease.index('guard becameIdle else { return }')
assert lease.index('guard becameIdle else { return }') < lease.index('ProjectionAudioSession.renderQueue.async')
assert 'deactivateSessionIfIdle(holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld })' in lease
assert 'if isActive || wasStarting { stopPending = true }\n        clearStartState()' in s
assert 'defer { releaseAudioLease() }' in s
release = s[s.index('    private func releaseAudioLease()'):s.index('    private let surface:')]
prepare = s[s.index('    private func prepareAudioSession()'):s.index('    private func setStartDeadline(')]
controller = s[s.index('    private func prepareController()'):s.index('    private func discardController()')]
assert release.index('audioTicket?.cancel()') < release.index('audioGeneration = UUID()') < release.index('audioLease.release()')
assert prepare.index('audioTicket = ticket') < prepare.index('ProjectionAudioSession.renderQueue.async')
assert prepare.index('guard ticket.claim()') < prepare.index('activateAuxiliaryPlayback(')
assert prepare.index('self.audioTicket === ticket') < prepare.index('self.audioReady = true') < prepare.index('self.prepareController()')
assert controller.index('guard audioReady else {') < controller.index('controller = makeController()')
assert s.count('controller = makeController()') == 1
assert 'self.controller === observedController' in s
print('PASS: single host lease snapshot, stop guard, activation before controller creation and stale callback guards (static)')
if args.static_only:
    print('NOT RUN: Swift lease and activation ticket tests')
    raise SystemExit(0)
# The runtime fixture uses the actual host lease and PiP retirement code. AVFoundation
# cleanup is iOS-only and remains subject to the device gate.
source = 'import Foundation\n'+ticket+lease+'\nfinal class PiP {\n'+pip_lease+'''
 func acquire() { audioLease.acquire() }
 func release() { releaseAudioLease() }
 func installTicket() -> AuxiliaryAudioActivationTicket {
    let ticket = AuxiliaryAudioActivationTicket()
    audioTicket = ticket
    return ticket
 }
 deinit { releaseAudioLease() }
}
let background = AuxiliaryAudioLease()
let pip = PiP()
precondition(!AuxiliaryAudioLease.isHeld)
background.acquire()
background.acquire()
pip.acquire()
precondition(AuxiliaryAudioLease.isHeld)
let pending = pip.installTicket()
pip.release()
pip.release()
precondition(!pending.claim())
precondition(AuxiliaryAudioLease.isHeld)
pip.acquire()
background.release()
precondition(AuxiliaryAudioLease.isHeld)
let stillOwned = pip.installTicket()
precondition(stillOwned.claim())
pip.release()
precondition(!AuxiliaryAudioLease.isHeld)
var retiringPiP: PiP? = PiP()
retiringPiP?.acquire()
let retiring = retiringPiP!.installTicket()
precondition(AuxiliaryAudioLease.isHeld)
retiringPiP = nil
precondition(!retiring.claim())
precondition(!AuxiliaryAudioLease.isHeld)
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    let first = AuxiliaryAudioLease()
    let next = AuxiliaryAudioLease()
    first.acquire()
    next.acquire()
    first.release()
    precondition(AuxiliaryAudioLease.isHeld)
    next.release()
}
precondition(!AuxiliaryAudioLease.isHeld)
print("PASS: overlapping auxiliary lease handoffs, duplicate release, concurrent bookkeeping and PiP activation cancellation")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift'; p.write_text(source)
    subprocess.run(['swift',str(p)],check=True)

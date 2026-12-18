#!/usr/bin/env python3
"""Exercise the actual host lease bookkeeping on Linux, plus callback wiring.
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
lease = s[s.index('    private static let audioLeaseLock'):s.index('    private let surface:')]
ticket = background[background.index('final class AuxiliaryAudioActivationTicket'):background.index('/// Silent playback')]
for f in ['NativeReceiver.swift','BackgroundKeepAlive.swift']:
    assert 'BackgroundKeepAlive.holdsAudioSession || CarPlayPictureInPicture.holdsAudioSession' in (root/'App'/f).read_text()
assert 'if isActive || wasStarting { stopPending = true }\n        clearStartState()' in s
assert 'defer { releaseAudioLease() }' in s
release = s[s.index('    private func releaseAudioLease()'):s.index('    private let surface:')]
prepare = s[s.index('    private func prepareAudioSession()'):s.index('    private func setStartDeadline(')]
assert release.index('audioTicket?.cancel()') < release.index('audioGeneration = UUID()') < release.index('ProjectionAudioSession.renderQueue.async')
assert prepare.index('audioTicket = ticket') < prepare.index('ProjectionAudioSession.renderQueue.async')
assert prepare.index('guard ticket.claim()') < prepare.index('activateAuxiliaryPlayback(')
assert prepare.index('self.audioTicket === ticket') < prepare.index('self.audioReady = true')
print('PASS: host callback wiring, stop guard and cancellation before queued activation (static)')
if args.static_only:
    print('NOT RUN: Swift lease and activation ticket tests')
    raise SystemExit(0)
# The iOS-only cleanup branch is excluded by the Linux compiler.
source = 'import Foundation\n'+ticket+'\nfinal class Lease {\n'+lease+'\n func acquire() { acquireAudioLease() }\n func release() { releaseAudioLease() }\n func installTicket() -> AuxiliaryAudioActivationTicket { let ticket = AuxiliaryAudioActivationTicket(); audioTicket = ticket; return ticket }\n deinit { releaseAudioLease() }\n}\n'+'''let a = Lease()
let b = Lease()
precondition(!Lease.holdsAudioSession)
a.acquire(); a.acquire(); b.acquire()
precondition(Lease.holdsAudioSession)
let pending = a.installTicket()
a.release(); a.release()
precondition(!pending.claim())
precondition(Lease.holdsAudioSession)
let stillOwned = b.installTicket()
precondition(stillOwned.claim())
b.release()
precondition(!Lease.holdsAudioSession)
var c: Lease? = Lease(); c?.acquire()
let retiring = c!.installTicket()
precondition(Lease.holdsAudioSession)
c = nil
precondition(!retiring.claim())
precondition(!Lease.holdsAudioSession)
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    let x = Lease(); x.acquire(); x.release()
}
precondition(!Lease.holdsAudioSession)
print("PASS: duplicate acquisition/release, multiple owners, deinit, concurrent bookkeeping and pending activation cancellation")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift'; p.write_text(source)
    subprocess.run(['swift',str(p)],check=True)

#!/usr/bin/env python3
"""Exercise the actual host lease bookkeeping on Linux, plus callback wiring.
AVKit transitions and AVAudioSession effects require Apple device tests.
"""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
s = (root/'App/CarPlayPictureInPicture.swift').read_text()
lease = s[s.index('    private static let audioLeaseLock'):s.index('    private let surface:')]
# The iOS-only cleanup branch is excluded by the Linux compiler.
source = 'import Foundation\nfinal class Lease {\n'+lease+'\n func acquire() { acquireAudioLease() }\n func release() { releaseAudioLease() }\n deinit { releaseAudioLease() }\n}\n'+'''let a = Lease()
let b = Lease()
precondition(!Lease.holdsAudioSession)
a.acquire(); a.acquire(); b.acquire()
precondition(Lease.holdsAudioSession)
a.release(); a.release()
precondition(Lease.holdsAudioSession)
b.release()
precondition(!Lease.holdsAudioSession)
var c: Lease? = Lease(); c?.acquire()
precondition(Lease.holdsAudioSession)
c = nil
precondition(!Lease.holdsAudioSession)
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    let x = Lease(); x.acquire(); x.release()
}
precondition(!Lease.holdsAudioSession)
print("PASS: duplicate acquisition/release, multiple owners, deinit and concurrent bookkeeping")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift'; p.write_text(source)
    subprocess.run(['swift',str(p)],check=True)
for f in ['NativeReceiver.swift','BackgroundKeepAlive.swift']:
    assert 'BackgroundKeepAlive.holdsAudioSession || CarPlayPictureInPicture.holdsAudioSession' in (root/'App'/f).read_text()
assert 'if isActive || wasStarting { stopPending = true }\n        clearStartState()' in s
assert 'defer { releaseAudioLease() }' in s
print('PASS: host callback wiring and stop guard (static)')

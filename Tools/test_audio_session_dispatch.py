#!/usr/bin/env python3
"""Host wiring guard and real portable shared queue stress test; not an AVAudioSession test."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
for name in ('BackgroundKeepAlive', 'CarPlayPictureInPicture'):
    s = (root / f'App/{name}.swift').read_text()
    marker = 'try ProjectionAudioSession.renderQueue.sync {' if name == 'BackgroundKeepAlive' else 'ProjectionAudioSession.renderQueue.async { [weak self] in'
    assert s.count(marker) == 1
    start = s.index(marker)
    if name == 'CarPlayPictureInPicture':
        assert 'renderQueue.sync' not in s
        assert 'self.audioGeneration == generation' in s
        assert 'guard waitingForReadiness, audioReady' in s
    expected = 'true' if name == 'BackgroundKeepAlive' else 'false'
    assert s.index(f'activateAuxiliaryPlayback(ensureMixing: {expected})', start) > start
    assert 'session.setActive(' not in s and 'session.setCategory(' not in s
owner = (root/'App/ProjectionAudioSession.swift').read_text()
assert 'dispatchPrecondition(condition: .onQueue(renderQueue))' in owner
assert 'ensureMixing && session.category == .playback' in owner
assert 'session.category != .playback && session.category != .playAndRecord' in owner
s = (root/'App/BackgroundKeepAlive.swift').read_text()
assert s.count('queue: nil) { [weak self]') == 3
assert s.count('guard self?.observerGeneration == generation else { return }') == 3
assert 'isRunning = false; interrupted = false\n        observerGeneration = UUID()' in s
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)/'main.swift'
    p.write_text('''import Foundation
let q = ProjectionAudioSession.renderQueue
var total = 0
DispatchQueue.concurrentPerform(iterations: 1000) { _ in
    q.sync { total += 1; ProjectionAudioSession.streamDidStart(); ProjectionAudioSession.streamDidStop() }
}
precondition(total == 1000)
print("PASS: 1000 serialized operations on actual shared queue")
''')
    binary = Path(tmp)/'test'
    subprocess.run(['swiftc','-swift-version','5',str(root/'App/ProjectionAudioSession.swift'),str(p),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
print('PASS: host activation and stale notification guards (static)')

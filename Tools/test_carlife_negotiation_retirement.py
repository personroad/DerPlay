#!/usr/bin/env python3
"""Check retirement wiring and execute the actual lock-backed identity methods in Swift."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
c = (root / 'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
n = (root / 'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
for line in c.splitlines():
    if 'session.close(reason:' in line or 'session?.close(reason:' in line:
        before = c[:c.index(line)].rstrip().splitlines()[-1]
        assert before.strip().endswith('setNegotiationSession(nil)'), line
assert 'session = makeSession(peer: peer)\n            setNegotiationSession(session?.id)' in c
assert 'self.session === session, session.active else' in c
assert 'self?.isNegotiationSessionCurrent(id) == true' in c
ended = c.split('private func ended(')[1].split('private func checkSession')[0]
assert ended.index('session.detachAudioLink') < ended.index('session.detachVideoLink') < ended.index('setNegotiationSession(nil)')
bridge = n.split('onVideoNegotiation: { [weak self] requested, selected, isCurrent in')[1].split('onProjectionReadiness:')[0]
assert bridge.index('DispatchQueue.main.async') < bridge.index('self.runtime.isCurrent(run), isCurrent()') < bridge.index('self.onCarLifeVideoNegotiation?')
methods = c[c.index('    private func setNegotiationSession('):c.index('    private var projectionReady')].replace('private func', 'func')
source = '''import Foundation
enum CarLifeCodecEvidence { static func systemAudioReport(micUnavailable: Bool?, bluetoothAudio: Bool?) -> Bool? { if micUnavailable == true || bluetoothAudio == true { return true }; return micUnavailable } }
final class Gate {
    private let readinessLock = NSLock()
    private var negotiationSessionID: UUID?
    private var negotiationAACCapability: Bool?
    private var negotiationVoiceInputUnavailable: Bool?
    private var negotiationBluetoothAudio: Bool?
    let readinessRun: UUID? = UUID()
''' + methods + '''}
let gate = Gate(), a = UUID(), b = UUID()
let owner = DispatchQueue(label: "owner")
let delivery = DispatchQueue(label: "delivery")
precondition(!gate.isNegotiationSessionCurrent(a))
owner.sync { gate.setNegotiationSession(a) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == nil)
owner.sync { gate.recordAACCapability(true, sessionID: a) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == true)
precondition(gate.currentAACCapability(run: UUID()) == nil)
let queuedA = { gate.isNegotiationSessionCurrent(a) }
precondition(delivery.sync(execute: queuedA))
owner.sync { gate.setNegotiationSession(nil) }
precondition(!delivery.sync(execute: queuedA))
owner.sync { gate.setNegotiationSession(b) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == nil)
owner.sync { gate.recordAACCapability(true, sessionID: a) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == nil)
owner.sync { gate.recordAACCapability(false, sessionID: b) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == false)
owner.sync { gate.recordAACCapability(nil, sessionID: b) }
precondition(gate.currentAACCapability(run: gate.readinessRun!) == nil)
precondition(!delivery.sync(execute: queuedA))
precondition(delivery.sync { gate.isNegotiationSessionCurrent(b) })
owner.sync { gate.setNegotiationSession(nil) }
precondition(!delivery.sync { gate.isNegotiationSessionCurrent(b) })
print("Swift identity gate: initial, active, retired, replacement, stopped passed")
'''
with tempfile.TemporaryDirectory() as d:
    path = Path(d) / 'gate.swift'
    path.write_text(source)
    subprocess.run(['swift', str(path)], check=True)
print('CarLife retirement wiring passed')

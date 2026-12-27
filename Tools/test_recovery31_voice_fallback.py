#!/usr/bin/env python3
"""Run actual R31 preferred-input ownership methods with portable recording AVAudioSession stubs.
No claim about Apple route availability, real device capture, or actual speech recognition.
"""
from pathlib import Path
import tempfile, subprocess
root = Path(__file__).resolve().parents[1]
audio = (root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
media = (root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
host = (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
method = audio[audio.index('    private func preferUsableSystemInput()'):audio.index('    private func waitForUsableCapture()')].replace('private func ', 'func ')
assert 'preferBuiltInVoiceFallback: privateVehicleVoice && (self.usesCallMicForSiri || self.prefersSystemVoiceFallback)' in media
assert 'if isSiri { browserCallRecipient = recipient }' in host
assert 'server.supportsCallMicrophone(recipient: recipient)' in host
assert 'session.inputNumberOfChannels > 0, inputs.contains(where: { $0.portType != .carAudio })' in audio
assert 'self.captureDeadline = .now() + .seconds(3)' in audio
assert 'guard let self, self.active, !self.captureTicket.isCancelled, self.interruptionGate.allowsActivation' in audio
assert 'if preferBuiltInVoiceFallback {\n            releaseInputPreference()' in audio
assert 'ProjectionAudioSession.beginSystemCapture(owner: self.inputPreferenceOwner)' in audio
assert 'ProjectionAudioSession.endSystemCapture(owner: owner)' in audio
fixture = r'''
import Foundation
struct Port: Equatable { enum Kind { case carAudio, builtInMic, bluetoothHFP }; let portType: Kind; let uid: String }
struct Route { var inputs: [Port] = [] }
final class AVAudioSession {
    static let instance = AVAudioSession()
    static func sharedInstance() -> AVAudioSession { instance }
    var currentRoute = Route()
    var preferredInput: Port?
    var availableInputs: [Port]?
    var fail = false
    var changes = 0
    func setPreferredInput(_ p: Port?) throws {
        if fail { throw NSError(domain: "fixture", code: 1) }
        preferredInput = p; changes += 1
    }
}
struct ProjectionAudioSession { static let renderQueue = DispatchQueue(label: "fixture") }
final class Mic {
    static var inputPreference: (owner: UUID, previousUID: String?, selectedUID: String)?
    let inputPreferenceOwner = UUID()
    var onLog: ((String) -> Void)?
'''+method+r'''
}
let s = AVAudioSession.sharedInstance()
let car = Port(portType: .carAudio, uid: "car"), builtIn = Port(portType: .builtInMic, uid: "built-in"), hfp = Port(portType: .bluetoothHFP, uid: "hfp")
func prepare(_ inputs: [Port], _ preferred: Port?, _ available: [Port]) {
    ProjectionAudioSession.renderQueue.sync { Mic.inputPreference = nil; s.currentRoute.inputs = inputs; s.preferredInput = preferred; s.availableInputs = available; s.changes = 0; s.fail = false }
}
func acquire(_ m: Mic) { ProjectionAudioSession.renderQueue.sync { m.preferUsableSystemInput() } }
func release(_ m: Mic) { m.releaseInputPreference(); ProjectionAudioSession.renderQueue.sync {} }
let m = Mic(), n = Mic()
prepare([car], nil, [car,builtIn]); acquire(m); precondition(s.preferredInput == builtIn && s.changes == 1)
acquire(m); precondition(s.changes == 1)
acquire(n); release(m); precondition(s.preferredInput == builtIn); release(n); precondition(s.preferredInput == nil)
prepare([car], car, [car,builtIn]); acquire(m); release(m); precondition(s.preferredInput == car)
prepare([hfp], hfp, [car,builtIn,hfp]); acquire(m); release(m); precondition(s.preferredInput == hfp && s.changes == 0)
prepare([car], hfp, [car,builtIn,hfp]); acquire(m); release(m); precondition(s.preferredInput == hfp && s.changes == 0)
prepare([], nil, [car]); acquire(m); precondition(s.changes == 0); s.availableInputs = [car,builtIn]; acquire(m); precondition(s.preferredInput == builtIn); release(m)
prepare([car], nil, [car,builtIn,hfp]); acquire(m); s.preferredInput = hfp; release(m); precondition(s.preferredInput == hfp)
prepare([car], nil, [car,builtIn]); s.fail = true; acquire(m); precondition(s.preferredInput == nil && Mic.inputPreference == nil); release(m)
prepare([builtIn], nil, [builtIn]); acquire(m); release(m); precondition(s.changes == 0)
print("PASS: actual input preference methods; lease transfer, retirement, late input, failure, and user route preservation (recording stubs)")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)

#!/usr/bin/env python3
"""Compile the actual Siri probe methods with strict concurrency; portable lifecycle fixture.
Audio routing and UIKit remain Apple/device tests, not simulated as passing.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'App/HandlebarBluetoothControl.swift').read_text()
start=source.index('    func siriRequested()')
end=source.index('    private func logSiriAudioState()',start)
methods=source[start:end]
fixture='''import Foundation
@MainActor final class Probe {
    var volumeObservation: Bool? = true
    var hasCurrentRoute = true
    var siriProbe: Timer?
    var siriProbeID = UUID()
    var siriProbeDeadline: TimeInterval = 0
    var lastVolumeSample: Float?
    var lastAudioState: String?
    var lastSiriVolumeContext: String?
    struct Audio { let outputVolume: Float = 0.5 }
    let audio = Audio()
    var samples=0
    var stops=0
    func logSiriAudioState() {}
    func invalidateVolumeIntents(preserveWriteEcho: Bool = false) {}
    func sampleSiriVolume(source: String) { samples += 1 }
    func resetVolumeTracking() { endSiriProbe(); stops += 1 }
'''+methods+'''
    func verify() {
        siriRequested()
        let original = siriProbe!
        let originalID = siriProbeID
        original.fire()
        precondition(samples == 1)
        siriRequested()
        precondition(siriProbe === original && siriProbeID == originalID)
        endSiriProbe()
        precondition(!original.isValid && siriProbe == nil && siriProbeID != originalID)
        siriRequested()
        original.fire()
        precondition(samples == 1 && siriProbe !== original)
        siriProbeDeadline = 0
        hasCurrentRoute = false
        siriProbe!.fire()
        precondition(siriProbe == nil && stops == 1 && samples == 1)
    }
}
@main struct Main {
    @MainActor static func main() {
        let owner = Probe()
        owner.verify()
        withExtendedLifetime(owner) {}
        var probe: Probe? = Probe()
        let ownerReleased = { [weak probe] in probe == nil }
        probe!.siriRequested()
        let timer = probe!.siriProbe!
        probe = nil
        precondition(ownerReleased())
        timer.fire()
        precondition(!timer.isValid)
        print("PASS: actual Siri timer methods, strict concurrency compile, renew, invalidate, expiry, owner release")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); (p/'Main.swift').write_text(fixture)
    subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-strict-concurrency=complete','-warnings-as-errors',str(p/'Main.swift'),'-o',str(p/'run')],check=True)
    subprocess.run([str(p/'run')],check=True)

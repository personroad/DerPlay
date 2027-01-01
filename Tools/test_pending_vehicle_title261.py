#!/usr/bin/env python3
"""Compile the actual pending title property with the real stored vehicle types.
UIKit-only host dependencies are represented by a minimal harness; not a full iOS build.
"""
from pathlib import Path
import shutil, subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
prop='private var pendingOutputTitle: String {'+source.split('private var pendingOutputTitle: String {',1)[1].split('    // Passwords for next-connection edits',1)[0]
choice='private struct PendingOutputChoice: Equatable {'+source.split('private struct PendingOutputChoice: Equatable {',1)[1].split('    private func outputChoice(',1)[0]
# Preserve the real property and data models verbatim; strip only the socket-owning class.
protocol=(root/'App/DeclaredJPEGProtocol.swift').read_text().split('/// All socket operations run on the session queue.',1)[0]
harness='''import Foundation
final class Host {
    enum HeadUnitOutput: Int { case browser, carLife; var title: String { self == .browser ? "Browser" : "CarLife" } }
    struct ChoiceMenu { var selectedTitle = "Current" }
    struct Switch { var isOn = false }
    var headUnitOutput = ChoiceMenu()
    var videoOutputSwitch = Switch()
    var outputMode: HeadUnitOutput = .carLife
    var vehiclePresets: [VehiclePresetStore.Entry] = []
    private var liveOutputChoice: PendingOutputChoice? = .init(rawMode: 1, presetID: nil, browser: false)
    private var pendingOutputChoice: PendingOutputChoice?
'''+choice+'\n'+prop+r'''
    func exercise() {
        precondition(pendingOutputTitle == "Current")
        let preset = VehiclePreset(schemaVersion: 1, id: "test.vehicle", revision: 1, name: "Test Vehicle", engine: .ninebotFiveV1, address: "192.168.1.2", controlPort: nil, videoPort: nil, updateRepository: nil, sourceCanvas: nil, experimental: true, protocolRules: nil)
        vehiclePresets = [.init(preset: preset, source: nil, packageID: nil, groupName: nil)]
        pendingOutputChoice = .init(rawMode: nil, presetID: preset.id, browser: false)
        precondition(pendingOutputTitle == preset.displayName + " · " + CWL("待生效"))
        precondition(pendingOutputTitle.contains(CWL("（实验）")))
        pendingOutputChoice = .init(rawMode: nil, presetID: "missing", browser: false)
        precondition(pendingOutputTitle == "Current · " + CWL("待生效"))
        pendingOutputChoice = .init(rawMode: 0, presetID: nil, browser: false)
        precondition(pendingOutputTitle == CWL("本机 CarPlay") + " · " + CWL("待生效"))
        pendingOutputChoice = .init(rawMode: 0, presetID: nil, browser: true)
        precondition(pendingOutputTitle == "Browser · " + CWL("待生效"))
        pendingOutputChoice = liveOutputChoice
        precondition(pendingOutputTitle == "Current")
    }
}
Host().exercise()
print("PASS: actual pending vehicle title property with real VehiclePresetStore.Entry, six paths")
'''
swiftc=shutil.which('swiftc'); assert swiftc
with tempfile.TemporaryDirectory() as temp:
    t=Path(temp); (t/'Protocol.swift').write_text(protocol); (t/'main.swift').write_text(harness)
    args=[swiftc,'-swift-version','5',str(root/'App/VehiclePreset.swift'),str(t/'Protocol.swift'),str(root/'Sources/DerPlayProtocolCore/Localization.swift'),str(t/'main.swift')]
    subprocess.run(args+['-o',str(t/'fixture')],check=True,timeout=45)
    subprocess.run([str(t/'fixture')],check=True,timeout=10)
    # Negative control: reintroduce the exact bad access from Build260.
    assert '?.preset.displayName' in harness
    (t/'main.swift').write_text(harness.replace('?.preset.displayName','?.displayName'))
    rejected=subprocess.run(args+['-typecheck'],capture_output=True,text=True,timeout=30)
    assert rejected.returncode != 0 and "has no member 'displayName'" in rejected.stderr,rejected.stderr
    print('PASS: negative control reproduces Build260 compiler error')

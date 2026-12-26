#!/usr/bin/env python3
"""Portable checks of actual migrated mode classifier and PCM snapshot (mock AVAudioFormat)."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
receiver=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
engine=(root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
adapter=(root/'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift').read_text()
profiles=(root/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
profile_cases=profiles[profiles.index('enum MotorcycleProfile:'):profiles.index('    private var derPlayDefinition:')]+'}\n'
mode_cases=host[host.index('    private enum HeadUnitOutput:'):host.index('        // Display order is independent')].replace('private enum HeadUnitOutput: Int','enum HeadUnitOutput: Int, CaseIterable',1)
menu_selection=host[host.index('        static let menuOrder:'):host.index('        var menuIndex:')]
mode_profiles=host[host.index('        var motorcycleProfile: MotorcycleProfile?'):host.index('        var cfmoto: Bool')]

mode=host[host.index('    private var genericAudioEvidenceMode:'):host.index('    private func carPlayAudioChannelSwitch()')].replace('private var','var',1)
snapshot=receiver[receiver.index('    struct NativePCMFormatSnapshot:'):receiver.index('    var onNativePCMFormat:')]
log=next(line.strip().replace('self.log','print',1) for line in host.splitlines() if 'self.log("Native mixer format:' in line)
fixture='''import Foundation
struct Description { var mFormatID: UInt32; var mFormatFlags: UInt32; var mBitsPerChannel: UInt32 }
enum Common: UInt { case int16=3, float32=1 }
final class AVAudioFormat {
    let ptr: UnsafeMutablePointer<Description>
    var reads=0
    var commonFormat: Common
    var isInterleaved: Bool
    init(_ bits:UInt32,_ common:Common,_ interleaved:Bool) {
        ptr = .allocate(capacity:1); ptr.initialize(to:.init(mFormatID:42,mFormatFlags:7,mBitsPerChannel:bits))
        commonFormat=common; isInterleaved=interleaved
    }
    deinit { ptr.deinitialize(count:1); ptr.deallocate() }
    var streamDescription: UnsafePointer<Description> { reads+=1; return UnsafePointer(ptr) }
}
struct NativeReceiver {
    enum AudioEvidenceMode { case browser, carLife, genericEasyConn }
'''+snapshot+'''}
'''+profile_cases+mode_cases+menu_selection+mode_profiles+'''}
struct Controller {
    var outputMode: HeadUnitOutput
'''+mode+'''}
for m in HeadUnitOutput.allCases {
    let expected: NativeReceiver.AudioEvidenceMode? = m == .browser ? .browser : m == .carLife ? .carLife : (m == .easyConnGeneric || m == .automotiveEasyConn) ? .genericEasyConn : nil
    precondition(Controller(outputMode:m).genericAudioEvidenceMode == expected)
}
// Exercise the real menu selection / persistence migration, not just enum identity.
precondition(HeadUnitOutput.menuOrder.contains(.automotiveEasyConn))
for old in [HeadUnitOutput.easyConnGeneric,.easyConnGenericLegacy,.easyConnGenericAuto] {
    precondition(!HeadUnitOutput.menuOrder.contains(old))
    let selected = old.selectableOutput
    precondition(selected == .automotiveEasyConn && selected.motorcycleProfile == .automotiveEasyConn)
    precondition(Controller(outputMode:selected).genericAudioEvidenceMode == .genericEasyConn)
}
for (bits,common) in [(UInt32(16),Common.int16),(32,.float32)] { for interleaved in [true,false] {
    let format=AVAudioFormat(bits,common,interleaved)
    let value=NativeReceiver.NativePCMFormatSnapshot(format)
    precondition(value.bitsPerChannel==bits && value.formatID==42 && value.formatFlags==7 && value.commonFormat==common.rawValue && value.isInterleaved==interleaved)
    '''+log+'''
    precondition(format.reads==1)
}}
print("PASS: \\(HeadUnitOutput.allCases.count) actual output modes, 4 format/bit-depth snapshots; one description read each")
'''
assert host.count('genericAudioEvidenceMode')==3
assert 'self.reportedLocalPCMFormat = value' in host and 'self.localStartupID == startupID, self.isLocalCarPlayOnly' in host
assert 'onNativePCMFormat?(mixer)' in engine and 'Native mixer format:' not in engine
assert adapter.count('info["audioFormats"]')==3
assert 'applyAudioDeclaration(config, profiles: &profiles)' in adapter
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)

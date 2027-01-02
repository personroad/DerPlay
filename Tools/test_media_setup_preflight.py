#!/usr/bin/env python3
"""Static guardrails only; run test_kove450rr_source.sh on macOS for media behavior.

B05/D01: validate mixed streams before allocation, then stage resources and
serialize the reply before installing them. Actual Swift/socket behavior is
covered separately by the macOS smoke.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()
preflight = source[source.index("    private func preflightStreams("):source.index("    func setup(")]
setup = source[source.index("    func setup("):source.index("    private func setupStreams(")]
stage = source[source.index("    private func setupStreams("):source.index("    private func makeMediaListener(")]
history = source[source.index("    final class VerifiedMediaStreams"):source.index("    private let queue:")]
stop = source[source.index("    func stop()"):source.index("    func feedback()")]

# The shape and full-batch validation gates precede any listener/sink creation.
assert "if let rawStreams = values[\"streams\"]" in setup
assert "guard let streams = rawStreams as? [[String: Any]]" in setup
assert "return try setupStreams(preflightStreams(streams))" in setup
commit = stage.index("for activate in install { activate() }")
assert stage.index("let reply = try PropertyListSerialization.data") < commit
for operation in ("audio.updateValue(", "output.start(", "setupMap(id, listener:", "setupScreen(id, listener:"):
    assert stage.rfind("install.append {", 0, stage.index(operation)) >= 0, operation
assert stage.index("try CarPlayAudio(") < commit
assert stage.index("try makeMediaListener()") < commit
assert setup.index("let reply = try PropertyListSerialization.data") < setup.index("self.timing = timing")
for mutation in ("rememberScreenID(", "makeMediaListener(", "CarPlayAudio(",
                 "audio.removeValue(", "setupScreen(", "setupMap(", "stopMap(",
                 "stopVideoSource(", "audioPolicy.makePlaybackFlow("):
    assert mutation not in preflight, mutation

# Keep audio-disabled rejection identical, including supported audio formats.
assert "if [100, 101, 102].contains(type.intValue), audioEnabled {" in preflight
assert 'ProtocolError.malformed(CWL("不支持的媒体流类型 {1}"' in preflight
for field in ('type', 'streamConnectionID', 'audioFormat'):
    assert f'integer(stream["{field}"])' in preflight, field
assert "CFGetTypeID(number) == CFNumberGetTypeID()" in source
assert 'case "c", "C", "s", "S", "i", "I", "l", "L", "q", "Q": return number' in source
assert 'guard let port = integer(rawTimingPort), (0...65535).contains(port.intValue)' in setup

# The history bound/reuse rule includes pending IDs without claiming them.
assert "!screenIDs.contains(id), !pending.contains(id)" in history
assert "screenIDs.count + pending.count < 4096" in history
assert "try verifiedStreams.checkScreenID(id, reserving: pendingIDs)" in preflight
assert "let currentID = type.intValue == 111 ? secondaryID : mainID" in preflight
assert preflight.index("if currentID != id") < preflight.index("pendingIDs.insert(id)")

# Legacy video-only stop cannot release a shared system audio owner; sessions
# that ever negotiated audio still clean up after stopping actual streams.
assert "hadAudio = true" in stage
assert "if hadAudio { hadAudio = false; ProjectionAudioSession.endMediaSession(" in stop
assert stop.index("audio.values.forEach") < stop.index("ProjectionAudioSession.endMediaSession(")
assert "verifiedStreams == nil || hadAudio" not in stop
print("PASS: SETUP validation and staged socket/codec installation ordering, numeric checks, screen reservations and video-only teardown (static only)")

# Execute the production comparison against actual binary plist data. No
# simulated peer playback or declaration-derived admission is claimed.
import subprocess
import tempfile
control = (ROOT / 'App/Protocols/CarPlay/Session/CarPlayControlSession.swift').read_text()
setup_branch = control[control.index('case ("SETUP", _):'):control.index('case ("RECORD", _):')]
assert setup_branch.index('let reply = try self.media!.setup(request.body)') < setup_branch.index('CarPlaySetupDeclarationEvidence.acceptedStreams(') < setup_branch.index('return RTSPResponse(body: reply')
assert 'private var setupDeclarationEvidence: CarPlaySetupDeclarationEvidence?' in control
assert 'setupDeclarationEvidence = CarPlaySetupDeclarationEvidence(body: body, authenticated: control.isEncrypted && authenticated)' in control
assert control.index('} else { body = baseline }') < control.index('setupDeclarationEvidence = CarPlaySetupDeclarationEvidence(body: body')
fixture = r'''
import Foundation
func wire(_ data: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: data, format: .binary, options: 0)
}
let info = CarPlayInfo.build(.init(width:1280,height:720,widthPhysicalMM:160,maxFPS:55,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:true,oemIconPNG:nil,oemIconLabel:"fixture",view:["widthPixels":1280,"heightPixels":720]))
let body = try wire(info)
let snapshot = CarPlaySetupDeclarationEvidence(body:body,authenticated:true)!
let before = CarPlaySetupDeclarationEvidence(body:body,authenticated:false)!
func audio(_ type:Int,_ role:String?,_ bit:Int) -> [String:Any] {
    var entry:[String:Any] = ["type":type,"audioFormat":bit,"streamConnectionID":123456789]
    if let role { entry["audioType"] = role }
    return entry
}
func compare(_ request:[String:Any],_ snapshot:CarPlaySetupDeclarationEvidence?) throws -> String {
    CarPlaySetupDeclarationEvidence.acceptedStreams(try wire(["streams":[request]]),declaration:snapshot).first ?? ""
}
let cases:[([String:Any],String)] = [
    (audio(102,"media",0x800000),"outputMask=declared"),
    (audio(102,"media",0x400000),"outputMask=declared"),
    (audio(102,"media",0x8000),"outputMask=bit-not-declared"),
    (audio(100,"media",0x8000),"outputMask=declared"),
    (audio(100,"speechRecognition",0x8000),"outputMask=bit-not-declared"),
    (audio(100,"SPEECHRECOGNITION",0x20000000),"outputMask=declared"),
    (audio(100,"navigation",0x8000),"outputMask=category-not-declared"),
    (audio(100,nil,0x8000),"outputMask=unknown"),
    (audio(100,"private-fixture-value",0x8000),"role=unknown"),
    (["type":110],"display=declared declaredCanvas=1280x720@55 hevcAdvertised=yes"),
    (["type":111],"display=not-declared declaredCanvas=unknown"),
]
for (request,expected) in cases {
    let line = try compare(request,snapshot)
    precondition(line.contains(expected),line)
    precondition(line.contains("scope=authenticated-info"))
    precondition(!line.contains("123456789") && !line.contains("private-fixture-value"))
}
let noInfo = try compare(audio(100,"media",0x8000),nil)
precondition(noInfo.contains("outputMask=unknown scope=no-info"))
let preauth = try compare(audio(100,"media",0x8000),before)
precondition(preauth.contains("scope=preauth-info"))
let suppressed = CarPlaySetupDeclarationEvidence(body:try NativeAccessoryInputPolicy.withoutInput(body),authenticated:true)!
let suppressedAudio = try compare(audio(100,"speechRecognition",0x20000000),suppressed)
precondition(suppressedAudio.contains("outputMask=declared"))
var changed=info
changed["audioFormats"]=[["type":102,"audioType":"media","audioOutputFormats":0x800000]]
changed.removeValue(forKey:"hevcInfo")
let narrowed=CarPlaySetupDeclarationEvidence(body:try wire(changed),authenticated:true)!
let old=try compare(audio(102,"media",0x400000),snapshot)
let new=try compare(audio(102,"media",0x400000),narrowed)
precondition(old.contains("outputMask=declared") && new.contains("outputMask=bit-not-declared"))
let noHEVC=try compare(["type":110],narrowed)
precondition(noHEVC.contains("hevcAdvertised=no"))
let initial=CarPlaySetupDeclarationEvidence.acceptedStreams(try wire(["timingPort":0]),declaration:snapshot)
precondition(initial.isEmpty)
precondition(CarPlaySetupDeclarationEvidence(body:Data([0,1,2]),authenticated:true)==nil)
let invalid=try compare(audio(100,"media",0x8800),snapshot)
precondition(invalid.isEmpty)
print("PASS: 19 binary-plist comparison cases; no source identifiers, no inferred missing roles, no playback claim")
let matched = CarPlaySetupDeclarationEvidence.observedVideo(type:110,codec:"h265",width:1280,height:720,declaration:snapshot)
precondition(matched.contains("codecStatus=hevc-advertised") && matched.contains("raster=match"))
let mismatch = CarPlaySetupDeclarationEvidence.observedVideo(type:110,codec:"h265",width:720,height:1280,declaration:narrowed)
precondition(mismatch.contains("codecStatus=hevc-not-advertised") && mismatch.contains("raster=different"))
let avcObserved = CarPlaySetupDeclarationEvidence.observedVideo(type:110,codec:"h264",width:1280,height:720,declaration:snapshot)
precondition(avcObserved.contains("codecStatus=avc-observed") && avcObserved.contains("raster=match"))
let unknownRaster = CarPlaySetupDeclarationEvidence.observedVideo(type:110,codec:"h264",width:nil,height:nil,declaration:snapshot)
precondition(unknownRaster.contains("raster=unknown"))
let secondary = CarPlaySetupDeclarationEvidence.observedVideo(type:111,codec:"h264",width:1280,height:720,declaration:snapshot)
precondition(secondary.contains("raster=unknown"))
let missing = CarPlaySetupDeclarationEvidence.observedVideo(type:110,codec:"h265",width:1280,height:720,declaration:nil)
precondition(missing.contains("codecStatus=unknown") && missing.contains("scope=no-info") && missing.contains("raster=unknown"))
print("PASS: six observed codec/presentation comparisons, including missing declaration, absent raster and secondary isolation")

'''
with tempfile.TemporaryDirectory() as tmp:
    temp = Path(tmp)
    (temp / 'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(ROOT/'Sources/DerPlayProtocolCore/Localization.swift'),str(ROOT/'App/ProjectionDisplayCompatibility.swift'),str(ROOT/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(temp/'main.swift'),'-o',str(temp/'test')],check=True,timeout=90)
    subprocess.run([str(temp/'test')],check=True,timeout=10)

# Production parser, configuration records only. The crypto placeholders trap
# if the encrypted-picture path is ever used. Real AEAD remains a CoreTests gate.
core = ROOT / 'Sources/DerPlayProtocolCore'
parser = (core / 'ScreenStream.swift').read_text().replace('import CryptoKit\n', '')
media = (ROOT / 'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
assert media.count('try screen.appendRecords(bytes)') == 3
assert 'try screen.append(bytes)' not in media
assert media.count('let declaration = setupDeclarationEvidence') == 3
assert 'self.media!.setupDeclarationEvidence = setupDeclarationEvidence' in control
fixture = r'''
import Foundation
public struct SymmetricKey {}
struct PairVerify {
    static func derive(_ secret: SymmetricKey, salt: String, info: String) -> SymmetricKey { secret }
}
enum ChaChaPoly {
    struct Nonce { init(data: Data) { fatalError("encrypted path not tested") } }
    struct SealedBox { init(nonce: Nonce, ciphertext: Data, tag: Data) throws { fatalError("encrypted path not tested") } }
    static func open(_ box: SealedBox, using: SymmetricKey, authenticating: Data) throws -> Data { fatalError("encrypted path not tested") }
}
func wire(_ body: Data) -> Data {
    var header = Data(count:128)
    for offset in 0..<4 { header[offset] = UInt8(truncatingIfNeeded: body.count >> (offset*8)) }
    header[4] = 1
    return header + body
}
let avc = Data([1,0x64,0,0x28,0xff,0xe1,0,2,0x67,1,1,0,2,0x68,2])
var hevc = Data([1,0x01,0x60,0,0,0,0xb0,0,0,0,0,0,0x5d,0xf0,0,0xfc,0xfd,0xf8,0xf8,0,0,0x0f,3])
for (type, unit) in [(UInt8(32),[UInt8(0x40),1,0x0c]),(33,[0x42,1,1]),(34,[0x44,1,0xc1])] {
    hevc += [0x80 | type,0,1,0,UInt8(unit.count)] + unit
}
let data = wire(avc) + wire(Data()) + wire(hevc) + wire(avc)
let expected: [VideoCodec] = [.h264,.h265,.h264]
var checked = 0
for size in [1,2,127,128,129,257,data.count] {
    let parser = ScreenStream(secret: SymmetricKey(), connectionID: 1)
    var records:[ScreenStream.Record] = []
    for offset in stride(from:0,to:data.count,by:size) {
        records += try parser.appendRecords(Data(data.dropFirst(offset).prefix(size)))
    }
    precondition(records.map(\.codec) == expected && records.allSatisfy(\.isConfiguration))
    precondition(records[0].data == records[2].data && records[0].data != records[1].data)
    precondition(parser.codec == .h264)
    checked += 1
}
print("PASS: \(checked) production configuration-parser batch/fragmentation cases; no encrypted picture path or Apple raster claim")
'''
with tempfile.TemporaryDirectory() as tmp:
    temp = Path(tmp)
    (temp / 'ScreenStream.swift').write_text(parser)
    (temp / 'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',*[str(core/f'{name}.swift') for name in ('Localization','Binary','AnnexB','VideoCodec')],str(temp/'ScreenStream.swift'),str(temp/'main.swift'),'-o',str(temp/'test')],check=True,timeout=90)
    subprocess.run([str(temp/'test')],check=True,timeout=10)

#!/usr/bin/env python3
from pathlib import Path
import subprocess, tempfile
s=(Path(__file__).resolve().parents[1]/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
part=s[s.index('struct CarLifeProto {'):s.index('// MARK: - Crypto')]
fixture='''import Foundation
enum CarLifeError: Error { case protocolViolation(String) }
func require(_ condition: Bool, _ reason: String) throws { if !condition { throw CarLifeError.protocolViolation(reason) } }
'''+part+'''
precondition(CarLifeCodecEvidence.standardVideoCodec(afterAcceptedStart: false) == nil)
precondition(CarLifeCodecEvidence.standardVideoCodec(afterAcceptedStart: true) == "h264")
let video = try CarLifeProto(parsing: CarLifeProtoWriter().number(1,1024).number(2,600).number(3,60).number(4,2).data)
precondition(CarLifeCodecEvidence.videoExtensions(video) == "4=2")
let empty = try CarLifeProto(parsing: CarLifeProtoWriter().number(1,1024).data)
precondition(CarLifeCodecEvidence.videoExtensions(empty).isEmpty)
let features = try CarLifeProto(parsing: CarLifeProtoWriter().bytes(2,CarLifeProtoWriter().text(1,"HEVC_SUPPORT").number(2,1).data).bytes(2,CarLifeProtoWriter().text(1,"AAC_SUPPORT").number(2,1).data).bytes(2,CarLifeProtoWriter().text(1,"H264_SUPPORT").data).data)
precondition(CarLifeCodecEvidence.featureEntries(features) == "HEVC_SUPPORT=1,H264_SUPPORT=missing")
precondition(CarLifeCodecEvidence.aacSupport(features) == true)
for value in [0, 1, 2] {
    let entry = CarLifeProtoWriter().text(1,"AAC_SUPPORT").number(2,Int64(value)).data
    let single = try CarLifeProto(parsing: CarLifeProtoWriter().bytes(2,entry).data)
    precondition(CarLifeCodecEvidence.aacSupport(single) == (value == 2 ? nil : value == 1))
    let duplicate = try CarLifeProto(parsing: CarLifeProtoWriter().bytes(2,entry).bytes(2,entry).data)
    precondition(CarLifeCodecEvidence.aacSupport(duplicate) == nil)
}
precondition(CarLifeCodecEvidence.aacSupport(empty) == nil)
print("CarLife raw codec evidence tests passed; no capability inference")
'''
assert 'CarLifeCodecEvidence.featureEntries(featurePayload)' in s
assert 'CarLifeCodecEvidence.videoExtensions(payload)' in s
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'; p.write_text(fixture); subprocess.run(['swift',str(p)],check=True)

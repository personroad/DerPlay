#!/usr/bin/env python3
"""Differential test of exact upstream and DerPlay Ninebot wire source.
Separate executables reset static sequence state. Local slice repair is covered
by the real NinebotWireTests; do not feed known-invalid slices to old upstream.
The only upstream companion is the no-argument localization adapter.
"""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile
from test_carwithin_reference_boundary import (ROOT, MANIFEST, BOUNDARY, sha,
    require, verify_reference, verify_protected)
from upstream_provenance import archive_files

FIXTURE = r'''import Foundation
func emit(_ data: Data) { print(data.base64EncodedString()) }
for size in [0,1,1379,1380,1381,2760,2761,4096] {
    let data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
    for key in [false,true] {
        for repeatKey in [false,true] {
            let packets = NinebotH264Packetizer().packets(for: data, timestampMilliseconds: 0x01020304, isKeyframe: key, repeatKeyframe: repeatKey)
            print(packets.count)
            packets.forEach(emit)
        }
    }
}
for size in [0,1,1399,1400,1401,2800] {
    let jpeg = Data([0xff,0xd8]) + Data(repeating: 0x20, count: size) + Data([0xff,0xd9])
    let p = NinebotJPEGPacketizer(ssrc: 42)
    let packets = try p.packets(for: jpeg, timestamp: 7)
    print(packets.count)
    packets.forEach(emit)
    emit(p.bye(timestamp: 7, unixMilliseconds: 0))
}
for counter: UInt32 in [0,1,0x12345678,UInt32.max] {
    var reply = NinebotH264Packetizer.heartbeat(counter: counter)
    emit(reply)
    reply[7] = 1
    print(NinebotH264Packetizer.heartbeatReplyCounter(reply) as Any)
    reply[3] = 5; reply.append(contentsOf: [0x34,0x12,0,0])
    print(NinebotH264Packetizer.sevenInchHeartbeatReply(reply)?.counter as Any)
    print(NinebotH264Packetizer.sevenInchHeartbeatReply(reply)?.conversation as Any)
    emit(NinebotJPEGPacketizer.heartbeat(counter: counter))
}
for n in [1,255,256,511,512,1024] {
    let length = UInt32(n)
    let prefix = Data([UInt8(truncatingIfNeeded: length >> 24),UInt8(truncatingIfNeeded: length >> 16),UInt8(truncatingIfNeeded: length >> 8),UInt8(truncatingIfNeeded: length)])
    let frame = try H264AnnexB.convertFromAVCC(prefix + Data([0x65]) + Data(repeating: 0x55, count: n-1))
    emit(frame)
    print(H264AnnexB.containsNAL(type: 5, in: frame))
}
for input in [Data(),Data([0,0,0]),Data([0,0,0,0]),Data([0,0,0,2,0x65])] {
    do { emit(try H264AnnexB.convertFromAVCC(input)) } catch { print("invalid AVCC") }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--archive', required=True, type=Path)
    archive = parser.parse_args().archive
    manifest = json.loads((ROOT/MANIFEST).read_text())
    boundary = json.loads((ROOT/BOUNDARY).read_text())
    verify_protected(ROOT, boundary['protectedFiles'])
    verify_reference(ROOT, manifest, boundary, archive)
    original = archive_files(archive)['App/NinebotProtocol.swift']
    path = ROOT/'Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift'
    outputs = []
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)
        (d/'main.swift').write_text(FIXTURE)
        (d/'Localization.swift').write_text('import Foundation\nfunc CWL(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }\n')
        for name, data in [('upstream', original), ('derplay', path.read_bytes())]:
            source = d/f'{name}.swift'; source.write_bytes(data)
            exe = d/name
            subprocess.run(['swiftc', '-swift-version','5',str(source),str(d/'Localization.swift'),str(d/'main.swift'),'-o',str(exe)], check=True, timeout=90)
            outputs.append(subprocess.check_output([str(exe)], timeout=15))
    require(outputs[0] == outputs[1], 'wire fixture differs from new upstream')
    print(f'PASS: 32 H264 cases, 6 JPEG cases, 4 heartbeat counters, 6 valid and 4 boundary AVCC cases; {len(outputs[0].splitlines())} identical output lines, SHA256 {sha(outputs[0])}')

if __name__ == '__main__':
    main()

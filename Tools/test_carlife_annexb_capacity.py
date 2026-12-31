"""Compile actual CarLife framing and compare final packets to Build264 assembly."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root / 'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
body = s[s.index('struct CarLifeMessage {'):s.index('// MARK: - Protobuf subset')]
code = 'import Foundation\n' + body + r'''
func reference(_ units: [Data], channel: Int = 2, timestamp: UInt32 = 0) -> Data {
    let payload = units.reduce(into: Data()) { $0.append(contentsOf: [0,0,0,1]); $0.append($1) }
    var wire = Data()
    if channel == 1 || channel == 6 { wire.appendBE(UInt16(payload.count)); wire.appendBE(UInt16(0)) }
    else { wire.appendBE(UInt32(payload.count)); wire.appendBE(timestamp) }
    wire.appendBE(UInt32(131073)); wire.append(payload)
    return wire
}
let inputs: [[Data]] = [[], [Data()], [Data([0x65, 1])], [Data([0x67]), Data([0x68]), Data(repeating: 0xab, count: 262144)], (0..<100).map { Data(repeating: UInt8($0), count: $0) }, [Data([8,9,0x65,7,6])[2..<4]]]
var count = 0
for units in inputs {
    for split in 0...units.count {
        let headers = Array(units.prefix(split)); let pictures = units[split...]
        let size = CarLifeFraming.videoPayloadBytes(headers: headers, pictures: pictures)
        let wire = try CarLifeFraming.encodeVideo(headers: headers, pictures: pictures, payloadBytes: size)
        precondition(wire == reference(units))
        var payload = Data(capacity:size)
        CarLifeFraming.appendVideoUnits(headers:headers,pictures:pictures,to:&payload)
        precondition(payload == wire.dropFirst(12))
        for ch in 1...7 where ch != 1 && ch != 6 || size <= 65535 {
            let packet = try CarLifeFraming.encode(.init(channel:ch,id:131073,payload:payload,timestamp:0xFEDCBA98))
            precondition(packet == reference(units,channel:ch,timestamp:0xFEDCBA98))
        }
        count += 1
    }
}
for size in [-1, 1, 67_108_864] {
    do { _ = try CarLifeFraming.encodeVideo(headers: [], pictures: [Data]()[...], payloadBytes: size); fatalError("accepted wrong size") }
    catch CarLifeError.protocolViolation(let code) { precondition(code == "invalid_payload_length") }
}
for size in [65535, 65536] {
    for ch in [1,6] {
        do { let wire = try CarLifeFraming.encode(.init(channel:ch,id:131073,payload:Data(count:size))); precondition(size==65535 && wire.count==size+8) }
        catch CarLifeError.protocolViolation(let code) { precondition(size==65536 && code=="invalid_payload_length") }
    }
}
print("PASS \(count) Annex-B header/picture splits, complete wire equality, encrypted-path payload equality, channels 1...7, and invalid lengths")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d) / 'main.swift'; p.write_text(code)
    subprocess.run(['swift', str(p)], check=True)

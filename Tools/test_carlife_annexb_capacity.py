"""Compile the actual CarLife Annex-B assembly on a host Swift toolchain."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root / 'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
start = s.index('        var payload = Data(capacity: pictureBytes)')
end = s.index('        let payloadBytes = payload.count', start)
body = s[start:end]
code = '''import Foundation
func assemble(_ units: [Data]) -> Data {
    let pictureBytes = units.reduce(0) { $0 + $1.count + 4 }
''' + body + '''
    precondition(payload.count == pictureBytes)
    return payload
}
for units in [[], [Data()], [Data([0x65, 1])], [Data([0x67]), Data([0x68]), Data(repeating: 0xab, count: 262144)], (0..<100).map { Data(repeating: UInt8($0), count: $0) }] as [[Data]] {
    let expected = units.reduce(into: Data()) { $0.append(contentsOf: [0, 0, 0, 1]); $0.append($1) }
    precondition(assemble(units) == expected)
}
print("CarLife Annex-B byte equivalence passed")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d) / 'main.swift'; p.write_text(code)
    subprocess.run(['swift', str(p)], check=True)

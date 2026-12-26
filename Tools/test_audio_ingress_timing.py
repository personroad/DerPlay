#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Execute the production aggregate timing helper without Apple audio frameworks."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
helper = source.split('struct AudioIngressTiming {', 1)[1].split('\ntypealias CarPlayCallMicSource', 1)[0]
assert 'streamType == 102 && !aacPassthrough' in source
assert 'streamType: streamType, microphonePort:' in (root / 'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / 'main.swift'
    path.write_text('struct AudioIngressTiming {' + helper + '''
var timing = AudioIngressTiming()
precondition(timing.observe(start: 0, end: 2_000_000, decrypted: 100_000, decode: 500_000) == nil)
precondition(timing.observe(start: 400_000_000, end: 401_000_000, decrypted: nil, decode: nil) == nil)
let report = timing.observe(start: 5_000_000_000, end: 5_003_000_000, decrypted: 200_000, decode: 700_000)!
for field in ["packets=3", "authenticated=2", "decodeCalls=2", "dequeueGapMaxUs=4600000", "betweenHandlersMaxUs=4599000", "decryptMaxUs=200", "decodeMaxUs=700", "handlerMaxUs=3000"] {
    precondition(report.contains(field), report)
}
let next = timing.observe(start: 10_003_000_000, end: 10_004_000_000, decrypted: nil, decode: nil)!
precondition(next.contains("packets=1 authenticated=0 decodeCalls=0"))
precondition(next.contains("decryptMaxUs=0 decodeMaxUs=0 handlerMaxUs=1000"))
var independent = AudioIngressTiming()
precondition(independent.observe(start: 10_003_000_000, end: 10_004_000_000, decrypted: nil, decode: nil) == nil)
print("B02 production timing helper: aggregate, reset, failure and independent stream passed")
''')
    subprocess.run(['swift', str(path)], check=True)

#!/usr/bin/env python3
"""Ensure unknown future SDK control commands never emit arbitrary HID input."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
source = (root / 'App/Protocols/CarPlay/Session/CarPlayControlSession.swift').read_text()
match = re.search(r'func sendControl\(_ command: ProjectionControlCommand\)\s*\{(?P<body>.*?)\n    \}\n    func sendPlayback', source, re.S)
assert match, 'sendControl implementation not found'
body = match.group('body')
assert '@unknown default:' in body, 'non-frozen SDK enum needs @unknown default'
unknown = body.split('@unknown default:', 1)[1]
assert re.search(r'\breturn\b', unknown), 'unknown command must be ignored'
assert 'pressHID' not in unknown and 'requestSiri' not in unknown, 'unknown command must never emit HID/Siri actions'
print('PASS: future ProjectionControlCommand values are ignored without arbitrary HID output')

app = (root / 'App/Protocols/CarPlay/Input/CarPlayControls.swift').read_text()
assert app.count('@unknown default:') == 2
receiver = (root / 'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert re.search(r'case \.jpeg: return[^\n]*\n\s*@unknown default: return', receiver)
surface = (root / 'App/H264Surface.swift').read_text()
assert re.search(r'@unknown default:\s*throw ProtocolError.malformed', surface)
print('PASS: unknown SDK and native codecs rejected; unknown control presentation does not map to a known action')

for relative, expected in (
    ('App/Protocols/EasyConn/EasyConnVideoOutput.swift', 'return (false, false, false, nil)'),
    ('App/MotorcycleOutput.swift', 'return (false, false, false, instrumentEpoch)'),
    ('App/DerPlay/Outputs/Browser/VideoOutputServer.swift', 'return'),
):
    swift = (root / relative).read_text()
    name = Path(relative).name
    admission = re.search(r'(?m)^( +)switch (?:inputFlow.admit|client.flow.admitVideo)\(isKeyFrame: keyframe\) \{(.*?)\n\1\}', swift, re.S)
    assert admission and admission[2].strip().endswith('@unknown default: ' + expected), name
print('PASS: unknown output admission drops the frame at all three app consumers')

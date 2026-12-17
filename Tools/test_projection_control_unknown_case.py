#!/usr/bin/env python3
"""Ensure unknown future SDK control commands never emit arbitrary HID input."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
source = (root / 'Engines/CarWithin/Source/CarWithinControlSession.swift').read_text()
match = re.search(r'func sendControl\(_ command: ProjectionControlCommand\)\s*\{(?P<body>.*?)\n    \}\n    func sendPlayback', source, re.S)
assert match, 'sendControl implementation not found'
body = match.group('body')
assert '@unknown default:' in body, 'non-frozen SDK enum needs @unknown default'
unknown = body.split('@unknown default:', 1)[1]
assert re.search(r'\breturn\b', unknown), 'unknown command must be ignored'
assert 'pressHID' not in unknown and 'requestSiri' not in unknown, 'unknown command must never emit HID/Siri actions'
print('PASS: future ProjectionControlCommand values are ignored without arbitrary HID output')

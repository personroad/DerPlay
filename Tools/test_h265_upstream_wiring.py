#!/usr/bin/env python3
"""Static local HEVC reporting checks; no Apple runtime required."""
from pathlib import Path
s = (Path(__file__).resolve().parents[1] / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'private var reportedH265: Bool?' in s
local = s.split('private func configureDisplay(', 1)[1].split('config.dockPosition', 1)[0]
assert 'if isLocalCarPlayOnly {' in local
assert 'let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)\n            reportedH265 = hevc' in local
assert 'reportedH264 = nil\n        reportedH265 = nil' in s
assert s.count('reportedH265 =') == 2
print('PASS local H265 upstream wiring (static; Apple runtime not tested)')

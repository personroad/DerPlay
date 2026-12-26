#!/usr/bin/env python3
"""Static wiring checks; protocol execution covered by LinkMediaHandlerTests."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name): return (root / 'App' / name).read_text()
c, n, u, e, p, b = map(read, ['Protocols/CarLife/CarLifeOutput.swift','Protocols/CarPlay/Receiver/NativeReceiver.swift','DerPlay/UI/ReceiverViewController.swift','Protocols/EasyConn/EasyConnVideoOutput.swift','Protocols/EasyConn/PxcConnection.swift','Protocols/EasyConn/EasyConnPxcBridge.swift'])
assert 'acceptedChannel && hasRequestedVideo' in c
assert 'self.callbacks.onH264Request?(true,' in c
assert 'self.onCarLifeH264Request?(value)' in n
assert 'self.onGenericH264Request?(value)' in n
assert 'onGenericH264Request: profile.usesGenericEasyConnMedia ?' in n
assert 'reportsH264Request: onGenericH264Request != nil' in e
assert 'onGenericH264Request?(conn.negotiatedH264Request,' in e
assert 'return openCfMoto?.negotiatedH264Request' in p
assert 'if reportsH264Request {' in b
assert 'self.requestedH264 = value' in b
assert 'reportedH264 = h264' in u
assert 'reportedH264 = display?.supportsH264' in u
assert u.count('self.reportedH264 = value') == 2
assert 'reportedH264 = nil' in u
assert 'receiver.onCarLifeH264Request = nil' in u
assert 'receiver.onGenericH264Request = nil' in u
print('H264 upstream wiring passed (static)')

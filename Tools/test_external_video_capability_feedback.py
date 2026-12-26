#!/usr/bin/env python3
"""Source wiring checks; not a live protocol or Apple runtime test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'App'
c, e, n, u = [(root / f).read_text() for f in ('Protocols/CarLife/CarLifeOutput.swift','Protocols/EasyConn/EasyConnVideoOutput.swift','Protocols/CarPlay/Receiver/NativeReceiver.swift','DerPlay/UI/ReceiverViewController.swift')]
assert 'self.session === session else { return }' in c
assert 'fps: requestedFPS)' in c and 'height: raster.height, fps: fps))' in c
assert 'if send(encoderChannel, 65544' in c
assert 'let negotiated = conn.negotiatedVideoFormat' in e
assert 'if let report = conn.peerVideoReport, isCurrentConnection(attempt)' in e
assert 'onGenericNegotiation?(report,' in e
assert 'self.easyConnCurrentRequest = format' in u and '!self.easyConnCorrectionAttempted' in u
assert 'remembersGenericCanvas: onNegotiatedCanvas == nil' in e
assert 'profile.usesGenericEasyConnMedia ? { [weak self] format, isCurrent in' in n
assert 'self.runtime.isCurrent(outputRun), isCurrent()' in n
assert 'self.runtime.isCurrent(run), isCurrent()' in n
assert 'self.onCarLifeVideoNegotiation?(requested, selected)' in n
assert 'self.localStartupID == startupID, self.outputMode == .carLife' in u
assert 'self.localStartupID == startupID, self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true' in u
assert 'receiver.onCarLifeVideoNegotiation = nil' in u
assert 'receiver.onGenericEasyConnVideoNegotiation = nil' in u
print('external video capability feedback wiring passed')

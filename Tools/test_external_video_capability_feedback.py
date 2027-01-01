#!/usr/bin/env python3
"""Source wiring checks; not a live protocol or Apple runtime test."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'App'
c, e, n, u = [(root / f).read_text() for f in ('Protocols/CarLife/CarLifeOutput.swift','Protocols/EasyConn/EasyConnVideoOutput.swift','Protocols/CarPlay/Receiver/NativeReceiver.swift','DerPlay/UI/ReceiverViewController.swift')]
assert 'self.session === session else { return }' in c
# Current authenticated preflight keeps requested and selected FPS separate,
# commits and publishes the result only after the real INIT reply is queued.
validator=c.split('    private func validatedVideoRequest(',1)[1].split('    private func handleVideoInit(',1)[0]
init=c.split('    private func handleVideoInit(',1)[1].split('    private func established(',1)[0]
assert 'fps: Int(rawFPS ?? -1)' in validator
assert 'try require(authenticated, "unexpected_phase")' in init
assert 'let requested = try validatedVideoRequest(payload)' in init
assert 'let selectedFPS = prepared?.fps ?? maxFPS' in init
reply=init.index('if send(channel, 65544,')
assert 'number(3, Int64(selectedFPS))' in init[:init.index('encoderChannel = channel; fps = selectedFPS')]
assert reply < init.index('encoderChannel = channel; fps = selectedFPS') < init.index('let selected = ProjectionVideoFormat(width: raster.width, height: raster.height, fps: fps)') < init.index('onVideoNegotiation?(requested, selected)')
assert reply < init.index('onInitialVideoCommitted?(requested, selected)')
assert 'let negotiated = conn.negotiatedVideoFormat' in e
assert 'if let report = conn.peerVideoReport, isCurrentConnection(attempt)' in e
assert 'onGenericNegotiation?(report,' in e
assert 'self.easyConnCurrentRequest = format' in u and 'correctEasyConnCanvasIfNeeded' not in u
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

#!/usr/bin/env python3
"""Verify actual startup progress callback chain; Core tests exercise its decision table."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
def text(name):return (root/name).read_text()
probe=text('App/SameDeviceProbe.swift'); host=text('App/ReceiverViewController.swift'); receiver=text('App/NativeReceiver.swift'); adapter=text('Engines/CarWithin/Source/CarWithinControlSession.swift'); media=text('Engines/CarWithin/Source/CarPlayMediaSession.swift')
for token in ('startupProgress.deadlineFailure(', 'startupProgress.note(next,', 'startupProgress.markVerified()', 'startupProgress.markVideo()', 'startupProgress.reset()'):
    assert token in probe,token
assert 'private var controlVerified = false' not in probe and 'private var receivedVideo = false' not in probe
assert 'receiver.onStartupMilestone = { [weak self] in self?.sameDevice.noteStartupMilestone($0) }' in host
assert 'if #unavailable(iOS 17.0) { config.tracksLocalOpeningPicture = true }' in host
assert 'configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture' in text('Engines/CarWithin/Adapter/CarWithinHostFactory.swift')
assert 'self.reportStartupMilestone(.controlTCP)' in receiver and 'state.onStartupMilestone?(milestone)' in receiver
assert 'self.sessionManager.isControlReceiving(ticket, connection: connection, session: state)' in receiver
assert 'state.media === media else { return }' in receiver
assert 'onStartupMilestone?(.record)' in adapter and 'tracksOpeningPicture: tracksOpeningPicture' in adapter
assert 'guard self.media != nil else' in adapter
assert 'onStartupMilestone?(.screenSetup)' in media and media.count('onStartupMilestone?(.videoTCP)')==2
assert 'self.tracksOpeningPicture = verifiedStreams != nil || tracksOpeningPicture' in media
assert 'self.videoPackets == 0 || (self.tracksOpeningPicture && self.screen?.hasOpeningPicture == false)' in media
assert 'import DerPlayCore' not in media and 'import DerPlayCore' not in adapter
print('PASS: actual host/RTSP/media SDK milestone wiring, Core startup state and original first-picture recovery; Apple sockets and actual video pending')

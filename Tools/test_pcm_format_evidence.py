from pathlib import Path
root=Path(__file__).resolve().parents[1]
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'reportedLocalPCM = decodeFormats?.contains(kAudioFormatLinearPCM)' in host
assert 'reportedBrowserDisplay = display' in host
assert 'display?.pcmFloat32.map' in host
assert 'reportedPCMTransport = genericAudioEvidenceMode != nil ? .signed16LittleEndian : nil' in host
assert 'if mode.motorcycleProfile?.usesGenericEasyConnMedia == true { return .genericEasyConn }' in host
for field in ['reportedLocalPCM','reportedBrowserDisplay','reportedPCMTransport']:
    assert f'{field} = nil' in host
engine=(root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
for field in ['mFormatID','mFormatFlags','mBitsPerChannel','format.commonFormat','format.isInterleaved']:
    assert field in (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert 'mixer.streamDescription' not in engine
assert 'Native mixer format:' not in engine
for field in ['formatID','formatFlags','commonFormat','bitsPerChannel','isInterleaved']:
    assert f'value.{field}' in host
assert '.number(3, 16)' in (root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
assert r'\"format\":3' in (root/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift').read_text()
print('PCM format evidence source wiring checks passed (static only)')

media=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
receiver=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert 'onNativePCMFormat?(mixer)' in engine
assert 'self.audio[streamType] === output' in media
assert 'self?.queue.async { [weak self, weak output] in' in media
assert 'ReceiverNativePCMFormatSession' in receiver
assert 'let snapshot = NativePCMFormatSnapshot(format)' in receiver
assert 'self?.onNativePCMFormat?(snapshot)' in receiver
assert 'self.reportedLocalPCMFormat = value' in host
assert 'reportedLocalPCMFormat = nil' in host
assert 'receiver.onNativePCMFormat = nil' in host
print('Native PCM structured callback wiring checks passed (static only)')

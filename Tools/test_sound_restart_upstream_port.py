#!/usr/bin/env python3
"""Pinned OpenCfMoto/media source port and active Core wiring, not Apple runtime acceptance."""
import json
from pathlib import Path
from upstream_provenance import archive_files, digest
ROOT=Path(__file__).resolve().parents[1]
m=json.loads((ROOT/'Upstream/manifest.json').read_text())
for key in ('baseline','latestReviewed'):
    assert digest((ROOT/m[key]['archive']).read_bytes())==m[key]['sha256']
base,candidate=[archive_files(ROOT/m[key]['archive']) for key in ('baseline','latestReviewed')]
paths={p for p in base.keys()|candidate.keys() if p.startswith('Vendor/OpenCfMotoKit/') and base.get(p)!=candidate.get(p)}
assert len(paths)==5
batch_key = ':'.join(m[key]['sha256'] for key in ('baseline', 'latestReviewed'))
reviewed = json.loads((ROOT/'Upstream/IntegrationLedger.json').read_text())['batches'][batch_key]['paths']
for p in paths:
    destination = p.replace("Vendor/OpenCfMotoKit/", "App/Protocols/EasyConn/Core/", 1)
    actual = (ROOT/destination).read_bytes()
    if actual != candidate[p]:
        review = reviewed[p]
        assert review['decision'] == 'adapted', p
        assert review['beforeSHA256'] == digest(base[p]) and review['afterSHA256'] == digest(candidate[p]), p
        assert review['destinationHashes'][destination] == digest(actual), p
app=(ROOT/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
for s in ('SoundSettingsStore()', 'soundSettings.carPlayAudioChannelEnabled', 'self.carPlayAudioChannelSwitch()', 'projectionRestart.lightenIfNeeded(', 'projectionRestart.admitPerformanceRestart()', 'projectionRestart.restorePerformance(', 'projectionRestart.beginBackgroundRecovery(', 'projectionRestart.receiveBrowserVideo()'):
    assert s in app,s
for s in ('private var selectedSoundOutput:', 'private var autoRestarts', 'private var pendingRestartReason', 'private var browserBackgroundRecovery', 'private var restartingAutomatically', 'soundPage(', 'soundSettings.availableOutputs('):
    assert s not in app,s
assert not (ROOT/'App/DerPlay/Adapters/DerPlayAudioCapability.swift').exists()
assert 'captureCanvas:' not in (ROOT/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
# Compare changed upstream media functions; comments differ, and the flow
# admission prefix of deliver is deliberately provided by the Core SDK.
def body(text,name):
    i=text.index(name); j=text.index('\n    }',i)
    return text[i:j+6]
def normalized(text):
    return '\n'.join(s.strip() for s in text.splitlines() if s.strip() and not s.strip().startswith('//'))
a=(ROOT/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text(); b=candidate['App/VideoOutputServer.swift'].decode()
# Retain the known local diagnostics explicitly and reverse only those seams
# for comparison with the immutable low-copy path. Missing or extra hooks fail.
def reverse_exact(text, old, new='', count=1):
    assert text.count(old) == count, old
    return text.replace(old, new)
append = body(a,'private func appendOnQueue(')
append = reverse_exact(append, ', adaptingAt: TimeInterval? = nil','')
append = reverse_exact(append, 'guard accessUnit.count <= 8 * 1024 * 1024 else {\n            if adaptingAt != nil { videoDiagnostics.drop(.invalidInput) }\n            return\n        }','guard accessUnit.count <= 8 * 1024 * 1024 else { return }')
append = reverse_exact(append, 'catch {\n            if adaptingAt != nil { videoDiagnostics.drop(.invalidInput) }\n            onLog?', 'catch { onLog?')
append = reverse_exact(append, '        if let adaptingAt { videoDiagnostics.record(.adaptation, seconds: ProcessInfo.processInfo.systemUptime - adaptingAt) }\n','')
upstream_append = body(b,'private func appendOnQueue(')
retired_hls = upstream_append[upstream_append.index('        if let hls, let format {'):upstream_append.index('        let annexB: Data')]
assert 'hls.append(' in retired_hls and 'onAirPlayReady?' in retired_hls
assert normalized(append)==normalized(reverse_exact(upstream_append, retired_hls))
assert normalized(body(a,'private func sendWebSocket(_ payload:'))==normalized(body(b,'private func sendWebSocket(_ payload:'))
header=reverse_exact(body(a,'private func sendWebSocket(_ header:'), ',\n                               videoPicture: Bool = false')
header=reverse_exact(header, ', videoPicture: videoPicture')
assert normalized(header)==normalized(body(b,'private func sendWebSocket(_ header:'))
assert 'if let hls, let format {' not in a
assert 'try AnnexB.annexB(picture, in: accessUnit)' in append
active_delivery = body(a,'private func deliver(').split('switch client.mode',1)[1]
upstream_delivery = body(b,'private func deliver(').split('switch client.mode',1)[1]
# F04's browser-audio subscription becomes eligible only after the viewer's
# first decodable keyframe starts its stream. This one host-owned notification
# is intentionally inserted into the pinned upstream delivery path; all other
# normalized packet formation must match after reversing the exact local
# video-observation seams, without deleting any functional branch.
assert active_delivery.count('refreshAudioDemand()') == 1
assert 'client.waitingForIDR = false; client.streamStarted = true\n                refreshAudioDemand()' in active_delivery
restored=reverse_exact(active_delivery,'                refreshAudioDemand()\n')
restored=reverse_exact(restored,'videoDiagnostics.drop(.waitingForKeyframe); ',count=2)
restored=reverse_exact(restored,', videoPicture: true',count=4)
assert normalized(restored) == normalized(upstream_delivery)
assert 'client.flow.' in body(a,'private func deliver(')
print('PASS: 5 hash-verified vendor source paths, pinned low-copy media methods and SDK flow, sound/restart live wiring; Apple/device acceptance pending')

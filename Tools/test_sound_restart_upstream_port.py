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
for p in paths: assert (ROOT/p).read_bytes()==candidate[p],p
app=(ROOT/'App/ReceiverViewController.swift').read_text()
for s in ('SoundSettingsStore(receivesOnPad:', 'soundSettings.effectiveOutput(', 'soundSettings.persistSelection()', 'soundSettings.availableOutputs(', 'projectionRestart.lightenIfNeeded(', 'projectionRestart.admitPerformanceRestart()', 'projectionRestart.restorePerformance(', 'projectionRestart.beginBackgroundRecovery(', 'projectionRestart.receiveBrowserVideo()'):
    assert s in app,s
for s in ('private var selectedSoundOutput:', 'private var autoRestarts', 'private var pendingRestartReason', 'private var browserBackgroundRecovery', 'private var restartingAutomatically'):
    assert s not in app,s
assert not (ROOT/'App/DerPlay/Adapters/DerPlayAudioCapability.swift').exists()
assert 'captureCanvas:' not in (ROOT/'App/OpenCfMotoPxcBridge.swift').read_text()
# Compare changed upstream media functions; comments differ, and the flow
# admission prefix of deliver is deliberately provided by the Core SDK.
def body(text,name):
    i=text.index(name); j=text.index('\n    }',i)
    return text[i:j+6]
def normalized(text):
    return '\n'.join(s.strip() for s in text.splitlines() if s.strip() and not s.strip().startswith('//'))
a=(ROOT/'App/VideoOutputServer.swift').read_text(); b=candidate['App/VideoOutputServer.swift'].decode()
for name in ('private func appendOnQueue(', 'private func sendWebSocket(_ payload:', 'private func sendWebSocket(_ header:'):
    assert normalized(body(a,name))==normalized(body(b,name)),name
for text in (a,b):
    assert text.index('if let hls, let format {',text.index('private func appendOnQueue(')) < text.index('try AnnexB.annexB(picture, in: accessUnit)')
active_delivery = body(a,'private func deliver(').split('switch client.mode',1)[1]
upstream_delivery = body(b,'private func deliver(').split('switch client.mode',1)[1]
# F04's browser-audio subscription becomes eligible only after the viewer's
# first decodable keyframe starts its stream. This one host-owned notification
# is intentionally inserted into the pinned upstream delivery path; all other
# normalized behavior must remain byte-for-byte equivalent.
assert active_delivery.count('refreshAudioDemand()') == 1
assert 'client.waitingForIDR = false; client.streamStarted = true\n                refreshAudioDemand()' in active_delivery
assert normalized(active_delivery.replace('                refreshAudioDemand()\n', '', 1)) == normalized(upstream_delivery)
assert 'client.flow.' in body(a,'private func deliver(')
print('PASS: 5 exact vendor source paths, pinned low-copy media methods and SDK flow, sound/restart live wiring; Apple/device acceptance pending')

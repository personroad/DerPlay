#!/usr/bin/env python3
"""Pinned upstream public supporter directory and optional display tier. UIKit acceptance is separate."""
from pathlib import Path
import json, tempfile, subprocess, sys
from upstream_provenance import archive_files, digest
ROOT = Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
for key in ('baseline','latestReviewed'):
    assert digest((ROOT/manifest[key]['archive']).read_bytes())==manifest[key]['sha256']
base,candidate=[archive_files(ROOT/manifest[k]['archive']) for k in ('baseline','latestReviewed')]
for path in ('App/SupporterDirectory.swift','App/SupportViews.swift','docs/zeeho-instrument-discovery.md'):
    assert candidate[path] != base.get(path),path
    actual=(ROOT/path).read_bytes()
    if path == 'App/SupportViews.swift':
        # Retained local feedback/contribution UI is a reviewed adaptation, not an exact upstream import.
        key=':'.join(manifest[k]['sha256'] for k in ('baseline','latestReviewed'))
        entry=json.loads((ROOT/'Upstream/IntegrationLedger.json').read_text())['batches'][key]['paths'][path]
        assert entry['decision']=='adapted'
        assert entry['beforeSHA256']==digest(base[path]) and entry['afterSHA256']==digest(candidate[path])
        assert entry['destinationHashes'][path]==digest(actual)
        assert 'ProjectAuthorContactViewController' in actual.decode() and 'UIAccessibility.isReduceMotionEnabled' in actual.decode()
    else:
        assert actual==candidate[path],path
pin=manifest['reviewCandidates'][0]
assert digest((ROOT/pin['archive']).read_bytes())==pin['sha256']
successor=archive_files(ROOT/pin['archive'])
for path in ('App/Support/supporters.json','Tools/ZeehoBMSOutputSmoke.swift'):
    assert successor[path]!=candidate[path] and (ROOT/path).read_bytes()==successor[path],path
with tempfile.TemporaryDirectory() as tmp:
    temp=Path(tmp)
    source=ROOT/'App/SupporterDirectory.swift'
    if sys.platform.startswith('linux'):
        # Linux's Foundation URLSession lives in FoundationNetworking. Only the
        # temporary source gains this import; exact pinned Apple source is retained.
        dest=temp/source.name
        dest.write_text('import FoundationNetworking\n'+source.read_text());source=dest
    binary=temp/'supporter-test'
    subprocess.run(['swiftc','-swift-version','5',str(source),str(ROOT/'Tools/SupporterDirectorySmoke.swift'),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],cwd=ROOT,check=True)
print('PASS: two exact pinned paths, hash-bound local supporter UI adaptation and two exact successor paths, updated count/revision supporter schema smoke; UIKit/cache-release device acceptance pending')

#!/usr/bin/env python3
"""Pinned upstream public supporter directory and optional display tier. UIKit acceptance is separate."""
from pathlib import Path
import json, tempfile, subprocess, sys
from upstream_provenance import archive_files
ROOT = Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
base,candidate=[archive_files(ROOT/manifest[k]['archive']) for k in ('baseline','latestReviewed')]
for path in ('App/SupporterDirectory.swift','App/SupportViews.swift','docs/zeeho-instrument-discovery.md'):
    assert candidate[path] != base.get(path) and (ROOT/path).read_bytes() == candidate[path],path
successor=archive_files(ROOT/'Upstream/snapshots/CarWithin-2b17cab.zip')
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
print('PASS: three exact pinned paths and two exact successor paths, updated count/revision supporter schema smoke; UIKit/cache-release device acceptance pending')

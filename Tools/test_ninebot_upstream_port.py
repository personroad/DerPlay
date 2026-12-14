#!/usr/bin/env python3
"""Verify exact upstream source import and its unchanged local defaults, not VideoToolbox behavior."""
from pathlib import Path
import json
from upstream_provenance import archive_files, digest
ROOT = Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
archives=[]
for key in ('baseline','latestReviewed'):
    pin=manifest[key];path=ROOT/pin['archive']
    assert digest(path.read_bytes())==pin['sha256']
    archives.append(archive_files(path))
base,candidate=archives
paths=['App/NinebotOutput.swift','App/NinebotH264Encoder.swift','App/InstrumentVideoCanvas.swift','Tools/Ninebot43Smoke.swift']
for path in paths:
    assert base[path]!=candidate[path],path
    assert (ROOT/path).read_bytes()==candidate[path],path
assert 'keyframeInterval: Int = 1' in (ROOT/paths[1]).read_text()
assert 'decoderRetry?.cancel()' in (ROOT/paths[0]).read_text()
assert 'Dashboard kept the old map after a valid recovery IDR' in (ROOT/paths[3]).read_text()
print('PASS: four exact pinned upstream source files; original defaults and recovery fixture retained (Apple execution pending)')

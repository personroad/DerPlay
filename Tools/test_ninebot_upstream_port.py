#!/usr/bin/env python3
"""Verify pinned upstream production files and the reviewed local media-test adaptation."""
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
new=ROOT/'Upstream/snapshots/CarWithin-2b17cab.zip'
assert digest(new.read_bytes())=='2434b9f75b984ea9eafe36660b5607a30c8e0aa8aac5cc0fae1e1ec0c99067d0'
new=archive_files(new)
# Recovery16: exact synchronous-drop protection from 46a2bb7. Everything else
# must match the immutable successor, not merely the current destination hash.
local_drop = b"""        // A synchronous drop may not deliver an output callback. Surface it to
        // the caller instead of treating an absent encoded frame as success.
        if flags.contains(.frameDropped) { throw H264EncoderError.frameDropped }
"""
for path in paths:
    assert base[path]!=candidate[path],path
    if path != paths[3]:
        actual=(ROOT/path).read_bytes()
        if path == paths[1]:
            assert actual.count(local_drop)==1 and actual.replace(local_drop,b'',1)==new[path],path
        else:
            assert actual==new[path],path
# Local test-only change: sender timestamps and frame-aligned JPEG draining with strict fragment validation.
assert digest(new[paths[3]])=='eae48f157c9e72c4ae0322583cce9c464f91e762c4d88bbae1ca2ca6dfba471b'
assert digest((ROOT/paths[3]).read_bytes())=='c3dfa35ba7ed6c34319615a4cb26adc84b287ccf230a80e06b55837b23df2088'
assert 'keyframeInterval: Int = 1' in (ROOT/paths[1]).read_text()
assert 'decoderRetry?.cancel()' in (ROOT/paths[0]).read_text()
assert 'Dashboard kept the old map after a valid recovery IDR' in (ROOT/paths[3]).read_text()
print('PASS: two exact pinned upstream production files and exact synchronous-drop adaptation; hash-bound adapted regression fixture and original defaults retained (Apple execution pending)')

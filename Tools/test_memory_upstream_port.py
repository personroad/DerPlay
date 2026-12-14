#!/usr/bin/env python3
"""Pinned memory/cache port and live host wiring; not an Apple memory-pressure test."""
from pathlib import Path
import json
from upstream_provenance import archive_files, digest
ROOT = Path(__file__).resolve().parents[1]
manifest=json.loads((ROOT/'Upstream/manifest.json').read_text())
archives=[]
for key in ('baseline','latestReviewed'):
    pin=manifest[key]; path=ROOT/pin['archive']
    assert digest(path.read_bytes())==pin['sha256']
    archives.append(archive_files(path))
base,candidate=archives
for rel in ('App/ProjectionMemory.swift','App/EylinkOutput.swift','App/ZeehoOutput.swift'):
    assert base.get(rel)!=candidate[rel]
    assert (ROOT/rel).read_bytes()==candidate[rel],rel
controller=(ROOT/'App/ReceiverViewController.swift').read_text()
receiver=(ROOT/'App/NativeReceiver.swift').read_text()
upstream=candidate['App/ReceiverViewController.swift'].decode()
methods=upstream[upstream.index('    private func logInstrumentFootprint()'):upstream.index('    @objc private func copyLog()')]
assert methods in controller
assert 'self?.logInstrumentFootprint()\n            self?.checkForUpdates(manual: false)' in controller
assert 'queue.async { [weak self] in self?.zeeho.discardRenderCaches() }' in receiver
assert 'zeeho62.discardRenderCaches' not in receiver
assert 'func discardRenderCaches()' in (ROOT/'App/InstrumentVideoCanvas.swift').read_text()
assert 'App/ProjectionMemory.swift' in (ROOT/'TDSCarKit.xcodeproj/project.pbxproj').read_text()
print('PASS: exact pinned memory diagnostic / EYLink / Zeeho files, host warning + timer wiring, non-legacy output only (Apple memory-pressure behavior pending)')

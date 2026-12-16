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
for rel in ('App/EylinkOutput.swift','App/ZeehoOutput.swift'):
    assert base.get(rel)!=candidate[rel]
    assert (ROOT/rel).read_bytes()==candidate[rel],rel
new=ROOT/'Upstream/snapshots/CarWithin-2b17cab.zip'
assert digest(new.read_bytes())=='2434b9f75b984ea9eafe36660b5607a30c8e0aa8aac5cc0fae1e1ec0c99067d0'
new=archive_files(new)
assert (ROOT/'App/ProjectionMemory.swift').read_bytes()==new['App/ProjectionMemory.swift']
controller=(ROOT/'App/ReceiverViewController.swift').read_text()
receiver=(ROOT/'App/NativeReceiver.swift').read_text()
upstream=candidate['App/ReceiverViewController.swift'].decode()
methods=upstream[upstream.index('    private func logInstrumentFootprint()'):upstream.index('    @objc private func copyLog()')]
assert methods.replace('        if isZeehoAutoStartOutput', '        if outputMode == .zeehoAE6 { ae6Pressure.recordTrim(at: ProcessInfo.processInfo.systemUptime) }\n        if isZeehoAutoStartOutput') in controller
assert 'startAE6MemoryMonitorIfNeeded()' in controller and 'ae6MemoryTimer?.invalidate(); ae6MemoryTimer = nil' in controller
assert 'self?.logInstrumentFootprint()\n            self?.checkForUpdates(manual: false)' in controller
assert 'queue.async { [weak self] in self?.zeeho.discardRenderCaches() }' in receiver
assert 'zeeho62.discardRenderCaches' not in receiver
assert 'func discardRenderCaches()' in (ROOT/'App/InstrumentVideoCanvas.swift').read_text()
assert 'App/ProjectionMemory.swift' in (ROOT/'TDSCarKit.xcodeproj/project.pbxproj').read_text()
print('PASS: exact pinned memory diagnostic / EYLink / Zeeho files, host warning + timer wiring, non-legacy output only (Apple memory-pressure behavior pending)')

#!/usr/bin/env python3
"""Research-only, compares actual policy source and C ABI declarations.
No CoreBluetooth, VideoToolbox, Rust or physical device claims.
"""
import argparse
import hashlib
import json
import re
import subprocess
import tempfile
from pathlib import Path
from upstream_provenance import archive_files

ROOT = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--archive', required=True, type=Path)
a = p.parse_args().archive
manifest = json.loads((ROOT/'Upstream/CarWithin-ca5f872-reference.json').read_text())
assert hashlib.sha256(a.read_bytes()).hexdigest() == manifest['archiveSHA256']
up = archive_files(a)
text = up['Sources/TDSCarKitCore/BMSExperience.swift'].decode()
watchdog = text[text.index('struct BMSLinkWatchdog {'):text.index('public struct BMSConnectionPresentation')]
local = ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/VehicleConnectionRecovery.swift'
fixture = r'''import Foundation
var local = VehicleConnectionRecovery()
let id = UUID()
local.markDisconnecting(id, now: 1)
precondition(local.shouldWaitForDisconnect(id, now: 101, allowsTimeout: false))
precondition(local.consumeDisconnect(id))
precondition(!local.shouldWaitForDisconnect(id, now: 101, allowsTimeout: false))
local.beginConnect(now: 1); local.beginChannel(now: 2); local.recordReading(now: 3, channelData: true)
precondition(local.timeout(now: 25, writeOutstanding: false, firstDataTimeout: 12) == .interruptedData)
precondition(local.lastReadingUptime == 3)
var upstream = BMSLinkWatchdog()
upstream.connected(now: 3)
precondition(upstream.tick(now: 25, lastValid: 3))
precondition(upstream.waitingForResponse(now: 28.99))
precondition(!upstream.waitingForResponse(now: 29))
precondition(!upstream.tick(now: 30, lastValid: 3))
upstream.connected(now: 31)
precondition(upstream.tick(now: 40, lastValid: 31))
upstream.beginConnect(background: true)
precondition(!upstream.connectionTimedOut(now: 1000, started: 1, connecting: true))
precondition(upstream.connectionTimedOut(now: 1000, started: 1, connecting: false))
upstream.foregrounded()
precondition(upstream.connectionTimedOut(now: 1000, started: 1, connecting: true))
print("PASS: disconnect timing primitive (without actual disconnected-state evidence) and interrupted-data timeout reproduced; upstream one-shot grace and background connecting exception reproduced; current client integration is separately covered by test_coarse_bms_provider.py")
'''
with tempfile.TemporaryDirectory() as td:
    d=Path(td); (d/'main.swift').write_text(fixture); (d/'Watchdog.swift').write_text('import Foundation\n'+watchdog)
    exe=d/'test'; subprocess.run(['swiftc','-swift-version','5',str(local),str(d/'Watchdog.swift'),str(d/'main.swift'),'-o',str(exe)],check=True,timeout=60)
    subprocess.run([str(exe)],check=True,timeout=10)
# Native surface comparison, not ABI compatibility proof.
def symbols(s): return set(re.findall(r'extern "C" fn (\w+)\(',s))
local_symbols=symbols((ROOT/'App/Protocols/CarLink/Native/src/lib.rs').read_text())
direct=symbols(up['Native/CarLinkDirect/src/lib.rs'].decode())
vehicle=symbols(up['Native/CarLinkVehicle/src/lib.rs'].decode())
assert direct <= local_symbols
assert {'cw_clink_aac','cw_clink_voice_packet','cw_clink_request_mic','cw_clink_picture_snapshot'} <= local_symbols-direct
assert {'cw_vehicle_begin_close','cw_vehicle_wait_closed','cw_vehicle_is_retiring'} <= vehicle
print('CarLink C declarations: local=', len(local_symbols),' upstream direct=',len(direct),' upstream vehicle=',len(vehicle))
print('Local-only direct declarations:', ', '.join(sorted(local_symbols-direct)))
print('Upstream vehicle declarations:', ', '.join(sorted(vehicle)))
print('PASS: declared surface differs; no claim of Rust build or drop-in compatibility')

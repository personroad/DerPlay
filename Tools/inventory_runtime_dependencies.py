#!/usr/bin/env python3
"""Read-only direct-import inventory for the DerPlay autonomous core / provider migration."""
from pathlib import Path
import argparse, re
ROOT = Path(__file__).resolve().parents[1]
SOURCES = {
    'NativeReceiver.swift': 'Network listener and transport callbacks remain here; Core owns session resource registry, ordered output actions, registered video routes, browser audio routing and touch arbitration.',
    'ANTBMSClient.swift': 'Bluetooth transport and existing selection/settings; full live samples and freshness now use the Core vehicle data hub.',
    'CarPlayControls.swift': 'Control identifiers and local raster boundary; shared slot allocator moved to Core.',
    'DerPlay/Adapters/CarWithinVideoSourceAdapter.swift': 'Actual CarWithin callback to SDK frame source; native session remains in the App target.',
    'DerPlay/Adapters/DerPlayVideoOutputAdapter.swift': 'Actual SDK video output provider; transport lifecycle still owned by host.',
    'PxcConnection.swift': 'Native PXC sockets, condition/timer ownership, identity provider, OpenCfMoto and DerPlay Ford adapter.',
    'CfmotoOutput.swift': 'PXC output worker, CoreMedia/VideoToolbox encoder, reconnect policy and input geometry.',
    'ReceiverViewController.swift': 'UIKit/SwiftUI, lifecycle, permissions, BLE, BMS, settings, host UI composition.',
    'CarPlayMediaSession.swift': 'Media listeners, screen/audio stream parsing, callbacks and timing.',
    'VideoOutputServer.swift': 'Browser/AirPlay output transport, local TLS, audio/video and input callbacks.',
    'ReceiverConfiguration.swift': 'Host Wi-Fi, preferences, profile and app configuration.',
    'OpenCfMotoPxcBridge.swift': 'Vendor PXC bridge and app-side integration adapters.',
}
def report():
    lines = ['# Autonomous runtime dependency inventory', '', 'Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.', '', '| App source | Direct imports | Remaining seam |', '|---|---|---|']
    for name, seam in SOURCES.items():
        text = (ROOT/'App'/name).read_text()
        imports = sorted(set(re.findall(r'^\s*(?:@\w+\s+)?import\s+(\w+)',text,re.M)))
        lines.append(f'| `{name}` | {", ".join(imports) or "None"} | {seam} |')
    lines += ['', '## Migration gates', '', '1. Keep existing `TDSCarKitCore` free from DerPlay or UI imports; no upstream pin changes.', '2. Move queue-owned receiver composition behind AppHost injection only after output adapters have device-backed tests.', '3. Separate PXC transport, named protocol variants and vendor routing without changing port ownership or authentication.', '4. Keep UI, permissions, signing, CoreGraphics overlays and app settings in host/adapters; validate Apple SDK build before moving files between targets.', '5. Negotiated geometry port and actual source PTS remain open; do not invent timestamps or silently replace the configured canvas.', '']
    return '\n'.join(lines)
if __name__ == '__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('--output', type=Path); parser.add_argument('--check',type=Path); args=parser.parse_args(); text=report()
    if args.check:
        if args.check.read_text()!=text: raise SystemExit('Runtime inventory drift; regenerate and review the seams')
        print('PASS: runtime dependency inventory matches current imports')
    elif args.output: args.output.write_text(text)
    else: print(text)

#!/usr/bin/env python3
"""Read-only direct-import inventory for the DerPlay autonomous core / provider migration."""
from pathlib import Path
import argparse, re
ROOT = Path(__file__).resolve().parents[1]
SOURCES = {
    'NativeReceiver.swift': 'Control listener and Bonjour are now a separate Apple transport package; protocol session admission and callbacks remain here. Core owns resource registry, preview flow, keyframe request accounting, touch pixels/attribution, ordered output actions and media routes.',
    'ANTBMSClient.swift': 'Bluetooth transport and family policy remain here; full live samples, freshness and persisted selection/profile storage use Core.',
    'CarPlayControls.swift': 'Control identifiers and local raster boundary; shared slot allocator moved to Core.',
    'DerPlay/Adapters/CarWithinVideoSourceAdapter.swift': 'Actual CarWithin callback to SDK frame source; native session remains in the App target.',
    'DerPlay/Adapters/DerPlayVideoOutputAdapter.swift': 'Actual SDK video output provider; transport lifecycle still owned by host.',
    'PxcConnection.swift': 'Native PXC sockets, condition/timer ownership, identity provider and engine selection remain here; actual negotiated video format now uses the SDK.',
    'CfmotoOutput.swift': 'PXC output worker consumes the SDK negotiated format; CoreMedia/VideoToolbox encoder, reconnect policy and input geometry remain here.',
    'ReceiverViewController.swift': 'UIKit/SwiftUI, lifecycle, permissions, BLE, BMS, settings, host UI composition.',
    'CarPlayMediaSession.swift': 'Media listeners, screen/audio stream parsing, callbacks and timing.',
    'VideoOutputServer.swift': 'Browser/AirPlay output transport, local TLS, audio/video and input callbacks.',
    'ReceiverConfiguration.swift': 'Host Wi-Fi, preferences, profile and app configuration.',
    'OpenCfMotoPxcBridge.swift': 'Vendor PXC bridge now exposes SDK geometry and media format directly, without a PxcConnection nested type dependency.',
}
def report():
    lines = ['# Autonomous runtime dependency inventory', '', 'Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.', '', '| App source | Direct imports | Remaining seam |', '|---|---|---|']
    for name, seam in SOURCES.items():
        text = (ROOT/'App'/name).read_text()
        imports = sorted(set(re.findall(r'^\s*(?:@\w+\s+)?import\s+(\w+)',text,re.M)))
        lines.append(f'| `{name}` | {", ".join(imports) or "None"} | {seam} |')
    lines += ['', 'The separate `Modules/DerPlayCarWithinTransport` package owns NWListener creation, port fallback and both Bonjour advertisements. It imports Foundation and Network only. It is not a complete CarWithin provider; authentication, RTSP, media and admission remain in App.', '', '## Migration gates', '', '1. Keep existing `TDSCarKitCore` free from DerPlay or UI imports; no upstream pin changes.', '2. Move queue-owned receiver composition behind AppHost injection only after output adapters have device-backed tests.', '3. Separate PXC transport, named protocol variants and vendor routing without changing port ownership or authentication.', '4. Keep UI, permissions, signing, CoreGraphics overlays and app settings in host/adapters; validate Apple SDK build before moving files between targets.', '5. PXC negotiated geometry now uses the SDK; CarPlay source geometry and actual source PTS remain open. Do not invent timestamps or silently replace the configured canvas.', '']
    return '\n'.join(lines)
if __name__ == '__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('--output', type=Path); parser.add_argument('--check',type=Path); args=parser.parse_args(); text=report()
    if args.check:
        if args.check.read_text()!=text: raise SystemExit('Runtime inventory drift; regenerate and review the seams')
        print('PASS: runtime dependency inventory matches current imports')
    elif args.output: args.output.write_text(text)
    else: print(text)

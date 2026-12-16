#!/usr/bin/env python3
"""Read-only direct-import inventory for the DerPlay autonomous core / provider migration."""
from pathlib import Path
import argparse, re
ROOT = Path(__file__).resolve().parents[1]
SOURCES = {
    'NativeReceiver.swift': 'Control listener, Bonjour and accepted connection I/O are in the separate Apple transport package; Core owns admission and retirement; Core retains concrete output resources and the persistent lifecycle plan; host keeps configuration-dependent startup wiring. Core owns resources, preview, keyframe and instrument recovery, input dispatch and routes. Concrete RTSP dispatch and HID encoding moved to the CarWithin adapter.',
    'DerPlay/Adapters/ReceiverProjectionSource.swift': 'One selected source and one admitted control-session reference handle; Apple host-facing ports eliminate concrete engine/media types from NativeReceiver while retaining SDK capability/input contracts and native owner queue. No new package or media copy.',
    'DerPlay/Adapters/ReceiverAppHost.swift': 'Optional bundled provider selection and explicit replacement injection even when the bundled source unit is excluded; provider factory and /info adaptation now in Engines/CarWithin/Adapter.',
    'DerPlay/Adapters/ReceiverBMSProvider.swift': 'Coarse vehicle-data port using existing full samples and selection operations; AppHost validates the bundled SDK descriptor and creates one client; independent of projection runs.',
    'AppDelegate.swift': 'Scene composition injects the selected receiver and one coarse BMS capability into product UI; no duplicate BMS store or global runtime; source-excluded test build has visible scene/no-source marker.',
    'DerPlay/Adapters/ReceiverOutputResources.swift': 'AppHost concrete output construction and typed ordered teardown; Core retains the resources and invokes shutdown on the existing owner queue. No independent provider package yet.',
    'ANTBMSClient.swift': 'BLE central and peripheral transport, advertisement extraction, GATT delegate, candidate completion/ordering, active endpoint ownership and write flow in independent package; family protocol remains here; original Keychain implementation is now in independent DerPlayBMSCredentials, reached via a host typealias. Core owns scan scope, discovery admission, samples, selection and recovery.',
    'DerPlay/Adapters/BMSAccessStoreAlias.swift': 'Host compatibility typealias of standalone BMS Keychain package; no duplicate credential store.',
    'DerPlay/Adapters/NinebotProtocolAliases.swift': 'Host aliases of standalone Ninebot H264/JPEG framing and heartbeat types; encoder/output and UDP/KCP remain App-hosted.',
    'CarPlayControls.swift': 'Localized app-facing control aliases; identifiers in SDK, slot allocator and original startup touch boundary in Core.',
    '../Engines/CarWithin/Source/CarWithinEngine.swift': 'Coarse source adapter owns original AirPlay identity, codec preflight, listener and control-session creation. Core holds selected provider and admission; original protocol internals intact.',
    '../Engines/CarWithin/Source/CarWithinControlSession.swift': 'Concrete pairing, authentication, RTSP dispatch, media-session ownership and HID input endpoint in the replaceable source unit. Still linked via App target; Core owns admission/retirement and host supplies media callbacks.',
    'DerPlay/Adapters/ReceiverVideoSourceAdapter.swift': 'Selected engine callback to SDK frame source; range-based NAL keyframe detection avoids copying each payload; native session supplied by the selected provider.',
    'DerPlay/Adapters/DerPlayVideoOutputAdapter.swift': 'Actual SDK video output provider; transport lifecycle still owned by host.',
    'DisplayViewArea.swift': 'Compatibility alias of the Core model; original UIKit controls remain here. Historical and R518 extended display records use Core storage.',
    'PxcConnection.swift': 'Native PXC sockets, condition/timer ownership, identity provider and engine selection remain here; actual negotiated video format now uses the SDK.',
    'CfmotoOutput.swift': 'PXC output worker consumes SDK negotiated format and injected Core output queue flow. Automotive-specific gate and concrete encoder remain here.',
    'Kove24Output.swift': 'App-owned encoder and original TailingError mapping; concrete KOVE TCP/BLE connection and wire parser moved intact into standalone packages.',
    'MotorcycleOutput.swift': 'Concrete motorcycle transport and encoder; shared output queue policy supplied through SDK; KOVE instrument epoch and codec handling stay in engine.',
    'ReceiverViewController.swift': 'UIKit/SwiftUI, system eligibility, permissions, BLE, BMS, settings and host composition; Core owns foreground auto-start tickets, suppression and startup address stability/restart allowance, historical display and sound settings, performance restart budget and background recovery state. Host receives memory warnings and invokes the original output cache API.',
    '../Engines/CarWithin/Source/CarPlayMediaSession.swift': 'Concrete media transport moved to independent CarWithin transport package; session owns screen/audio parsing; audio privacy, microphone eligibility and flow policy injected through SDK; SDK reports screen setup and video TCP milestones; legacy media listeners and sockets also reject retired callbacks by current identity.',
    '../Engines/CarWithin/Source/CarPlayAudio.swift': 'Concrete native audio engine and codec; audio receive sockets and encrypted microphone UDP uplink in independent transport. Per-stream playback flow and live background session lease through SDK, no Core or app keep-alive import.',
    'TailingDiscovery.swift': 'Darwin mask, Bonjour identity filtering and socket adapter; Core owns saved-address versus hint priority, bounded candidate policy and ordered concurrent probe selection.',
    'ZeehoDiscovery.swift': 'Exact pinned upstream Apple Bonjour browser; manual settings scan and provider-owned automatic hint use it.',
    'SameDeviceProbe.swift': 'Direct accessory/iAP2 transport remains host-bound; Core owns verification/video observation and startup deadline classification, SDK exposes diagnostic milestones.',
    'VideoOutputServer.swift': 'Browser/AirPlay output transport, local TLS, audio/video and input callbacks; per-viewer byte accounting, audio admission and GOP skip/recovery injected from Core through SDK; HLS returns before unnecessary Annex B reconstruction; callbacks install after old clients stop, old run input/status/audio and HLS timer rejected.',
    'ReceiverConfiguration.swift': 'Host interface/identity and protocol-specific validation; Core owns display choices, raster sizing, generic display and Wi-Fi credential validation.',
    'OpenCfMotoPxcBridge.swift': 'Vendor PXC bridge now exposes SDK geometry and media format directly, without a PxcConnection nested type dependency.',
}
def report():
    lines = ['# Autonomous runtime dependency inventory', '', 'Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.', '', '| App source | Direct imports | Remaining seam |', '|---|---|---|']
    for name, seam in SOURCES.items():
        text = (ROOT/'App'/name).read_text()
        imports = sorted(set(re.findall(r'^\s*(?:@\w+\s+)?import\s+(\w+)',text,re.M)))
        lines.append(f'| `{name}` | {", ".join(imports) or "None"} | {seam} |')
    lines += ['', 'The separate `Modules/DerPlayCarWithinTransport` package owns NWListener creation, port fallback and both Bonjour advertisements. It imports Foundation, Network and Darwin only. It also owns accepted connection start/read/write, the incremental control-message pump, event/video TCP listener/connection, UDP timing and audio receive sockets, and microphone UDP uplink. Concrete pairing, authentication, RTSP dispatch and HID encoding live in Engines/CarWithin/Source; the manifest includes the complete local provider and its two host adapters in the App target. Core owns admission and mode-bound retirement; media composition remains in host. The separate `DerPlayBLETransport` package owns the Apple central manager, advertisement translation, GATT peripheral delegate, channel plan and write flow; family-specific candidate definitions and battery protocol remain in the App client.', '', '## Migration gates', '', '1. Keep existing `TDSCarKitCore` free from DerPlay or UI imports; no upstream pin changes.', '2. Validate the actual AppHost source-selection and BMS injection on Apple; source-exclusion invocation omits the entire eight-file source/adapter unit and requests disposable simulator scene launch. Independent source typecheck and actual Apple build/launch remain pending.', '3. Separate PXC transport, named protocol variants and vendor routing without changing port ownership or authentication.', '4. Keep UI, permissions, signing, CoreGraphics overlays and app settings in host/adapters; validate Apple SDK build before moving files between targets.', '5. PXC negotiated geometry now uses the SDK; CarPlay source geometry and actual source PTS remain open. Do not invent timestamps or silently replace the configured canvas.', '']
    return '\n'.join(lines)
if __name__ == '__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('--output', type=Path); parser.add_argument('--check',type=Path); args=parser.parse_args(); text=report()
    if args.check:
        if args.check.read_text()!=text: raise SystemExit('Runtime inventory drift; regenerate and review the seams')
        print('PASS: runtime dependency inventory matches current imports')
    elif args.output: args.output.write_text(text)
    else: print(text)

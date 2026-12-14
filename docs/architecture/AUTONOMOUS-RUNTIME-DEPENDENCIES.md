# Autonomous runtime dependency inventory

Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.

| App source | Direct imports | Remaining seam |
|---|---|---|
| `NativeReceiver.swift` | AVFoundation, CoreGraphics, DerPlayAutomotiveEasyConn, DerPlayCarWithinTransport, DerPlayCore, DerPlayIntegrationContracts, DerPlayReceiverSupport, Foundation, Network | Control listener, Bonjour and accepted connection I/O are in the separate Apple transport package; Core owns admission and retirement; persistent output lifecycle plan now belongs to Core; concrete output composition remains here. Core owns resources, preview, keyframe and instrument recovery, input dispatch and routes. Concrete RTSP dispatch and HID encoding moved to the CarWithin adapter. |
| `ANTBMSClient.swift` | CoreBluetooth, DerPlayBLETransport, DerPlayCore, Foundation | BLE central and peripheral transport, advertisement extraction, GATT delegate, candidate completion/ordering, active endpoint ownership and write flow in independent package; family protocol remains here. Core owns scan scope, discovery admission, samples, selection and recovery. |
| `CarPlayControls.swift` | DerPlayCore, DerPlayIntegrationContracts, Foundation | Localized app-facing control aliases and raster boundary; identifiers in SDK and slot allocator in Core. |
| `DerPlay/Adapters/CarWithinControlSession.swift` | DerPlayCarWithinTransport, DerPlayIntegrationContracts, Foundation | Concrete pairing, authentication, RTSP dispatch, media-session ownership and HID input endpoint. Still compiled in App; Core owns admission/retirement and host supplies media callbacks. |
| `DerPlay/Adapters/CarWithinVideoSourceAdapter.swift` | DerPlayIntegrationContracts, Foundation | Actual CarWithin callback to SDK frame source; native session remains in the App target. |
| `DerPlay/Adapters/DerPlayVideoOutputAdapter.swift` | DerPlayIntegrationContracts | Actual SDK video output provider; transport lifecycle still owned by host. |
| `PxcConnection.swift` | DerPlayAutomotiveEasyConn, DerPlayIntegrationContracts, Foundation, OpenCfMotoCore | Native PXC sockets, condition/timer ownership, identity provider and engine selection remain here; actual negotiated video format now uses the SDK. |
| `CfmotoOutput.swift` | CoreImage, CoreMedia, DerPlayAutomotiveEasyConn, DerPlayIntegrationContracts, Foundation, OpenCfMotoCore, VideoToolbox | PXC output worker consumes SDK negotiated format and injected Core output queue flow. Automotive-specific gate and concrete encoder remain here. |
| `MotorcycleOutput.swift` | CoreImage, DerPlayIntegrationContracts, Foundation, ImageIO, VideoToolbox | Concrete motorcycle transport and encoder; shared output queue policy supplied through SDK; KOVE instrument epoch and codec handling stay in engine. |
| `ReceiverViewController.swift` | AVKit, ActivityKit, Combine, CoreLocation, DerPlayAutomotiveEasyConn, DerPlayCore, DerPlayVehicleProfiles, ImageIO, MediaPlayer, Network, NetworkExtension, PhotosUI, Security, SwiftUI, UIKit, UniformTypeIdentifiers, VisionKit | UIKit/SwiftUI, system eligibility, permissions, BLE, BMS, settings and host composition; Core owns foreground auto-start tickets, suppression and startup address stability/restart allowance. |
| `CarPlayMediaSession.swift` | AVFoundation, CryptoKit, DerPlayCarWithinTransport, DerPlayIntegrationContracts, Foundation | Concrete media transport moved to independent CarWithin transport package; session owns screen/audio parsing; audio privacy, microphone eligibility and flow policy injected through SDK. |
| `CarPlayAudio.swift` | AVFoundation, CryptoKit, DerPlayCarWithinTransport, DerPlayIntegrationContracts, Foundation | Concrete native audio engine and codec; audio receive sockets and encrypted microphone UDP uplink in independent transport. Per-stream playback flow and live background session lease through SDK, no Core or app keep-alive import. |
| `TailingDiscovery.swift` | Darwin, DerPlayCore, Foundation | Darwin mask and socket adapter; Core owns subnet/candidate policy and ordered concurrent probe selection. |
| `VideoOutputServer.swift` | AVFoundation, CryptoKit, DerPlayIntegrationContracts, Foundation, Network | Browser/AirPlay output transport, local TLS, audio/video and input callbacks; per-viewer byte accounting, audio admission and GOP skip/recovery injected from Core through SDK. |
| `ReceiverConfiguration.swift` | Darwin, Foundation, Security | Host Wi-Fi, preferences, profile and app configuration. |
| `OpenCfMotoPxcBridge.swift` | DerPlayAutomotiveEasyConn, DerPlayIntegrationContracts, DerPlayVehicleProfiles, Foundation, OpenCfMotoCore | Vendor PXC bridge now exposes SDK geometry and media format directly, without a PxcConnection nested type dependency. |

The separate `Modules/DerPlayCarWithinTransport` package owns NWListener creation, port fallback and both Bonjour advertisements. It imports Foundation, Network and Darwin only. It also owns accepted connection start/read/write, the incremental control-message pump, event/video TCP listener/connection, UDP timing and audio receive sockets, and microphone UDP uplink. Concrete pairing, authentication, RTSP dispatch and HID encoding live in the CarWithin control-session adapter, still in App. Core owns admission and mode-bound retirement; media composition remains in host. The separate `DerPlayBLETransport` package owns the Apple central manager, advertisement translation, GATT peripheral delegate, channel plan and write flow; family-specific candidate definitions and battery protocol remain in the App client.

## Migration gates

1. Keep existing `TDSCarKitCore` free from DerPlay or UI imports; no upstream pin changes.
2. Move queue-owned receiver composition behind AppHost injection only after output adapters have device-backed tests.
3. Separate PXC transport, named protocol variants and vendor routing without changing port ownership or authentication.
4. Keep UI, permissions, signing, CoreGraphics overlays and app settings in host/adapters; validate Apple SDK build before moving files between targets.
5. PXC negotiated geometry now uses the SDK; CarPlay source geometry and actual source PTS remain open. Do not invent timestamps or silently replace the configured canvas.

# Autonomous runtime dependency inventory

Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.

| App source | Direct imports | Remaining seam |
|---|---|---|
| `NativeReceiver.swift` | AVFoundation, CoreGraphics, DerPlayAutomotiveEasyConn, DerPlayCore, DerPlayIntegrationContracts, DerPlayReceiverSupport, Foundation, Network | Network listener and transport callbacks remain here; Core owns session resource registry, ordered output actions, registered video routes, browser audio routing and touch arbitration. |
| `ANTBMSClient.swift` | CoreBluetooth, DerPlayCore, Foundation, UIKit | Bluetooth transport and existing selection/settings; full live samples and freshness now use the Core vehicle data hub. |
| `CarPlayControls.swift` | DerPlayCore, Foundation | Control identifiers and local raster boundary; shared slot allocator moved to Core. |
| `DerPlay/Adapters/CarWithinVideoSourceAdapter.swift` | DerPlayIntegrationContracts, Foundation | Actual CarWithin callback to SDK frame source; native session remains in the App target. |
| `DerPlay/Adapters/DerPlayVideoOutputAdapter.swift` | DerPlayIntegrationContracts | Actual SDK video output provider; transport lifecycle still owned by host. |
| `PxcConnection.swift` | DerPlayAutomotiveEasyConn, Foundation, OpenCfMotoCore | Native PXC sockets, condition/timer ownership, identity provider, OpenCfMoto and DerPlay Ford adapter. |
| `CfmotoOutput.swift` | CoreImage, CoreMedia, DerPlayAutomotiveEasyConn, Foundation, OpenCfMotoCore, VideoToolbox | PXC output worker, CoreMedia/VideoToolbox encoder, reconnect policy and input geometry. |
| `ReceiverViewController.swift` | AVKit, ActivityKit, Combine, CoreLocation, DerPlayAutomotiveEasyConn, DerPlayVehicleProfiles, ImageIO, MediaPlayer, Network, NetworkExtension, PhotosUI, Security, SwiftUI, UIKit, UniformTypeIdentifiers, VisionKit | UIKit/SwiftUI, lifecycle, permissions, BLE, BMS, settings, host UI composition. |
| `CarPlayMediaSession.swift` | AVFoundation, CryptoKit, Foundation | Media listeners, screen/audio stream parsing, callbacks and timing. |
| `VideoOutputServer.swift` | AVFoundation, CryptoKit, Foundation, Network | Browser/AirPlay output transport, local TLS, audio/video and input callbacks. |
| `ReceiverConfiguration.swift` | Darwin, Foundation, Security | Host Wi-Fi, preferences, profile and app configuration. |
| `OpenCfMotoPxcBridge.swift` | DerPlayAutomotiveEasyConn, DerPlayVehicleProfiles, Foundation, OpenCfMotoCore | Vendor PXC bridge and app-side integration adapters. |

## Migration gates

1. Keep existing `TDSCarKitCore` free from DerPlay or UI imports; no upstream pin changes.
2. Move queue-owned receiver composition behind AppHost injection only after output adapters have device-backed tests.
3. Separate PXC transport, named protocol variants and vendor routing without changing port ownership or authentication.
4. Keep UI, permissions, signing, CoreGraphics overlays and app settings in host/adapters; validate Apple SDK build before moving files between targets.
5. Negotiated geometry port and actual source PTS remain open; do not invent timestamps or silently replace the configured canvas.

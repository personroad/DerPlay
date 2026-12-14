# Build65 runtime dependency inventory

Direct imports (including conditional imports) and manually identified seams. This is not a transitive type/dependency graph or proof of package buildability.

| App source | Direct imports | Remaining seam |
|---|---|---|
| `NativeReceiver.swift` | CoreGraphics, DerPlayAutomotiveEasyConn, DerPlayCore, DerPlayIntegrationContracts, DerPlayReceiverSupport, Foundation, Network | Network listener/session orchestration; queue and concrete outputs remain here; generation, ordered actions and browser frame routing now use DerPlayCore. |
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

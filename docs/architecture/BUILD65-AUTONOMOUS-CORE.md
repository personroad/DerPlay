# Build65: DerPlay-owned core, first migration slice

Decision: DerPlay owns the runtime, configuration, product UI and extension contracts. CarWithin becomes an input/capability provider, not the product root. Preserve Build64 protocol and product behaviors. Core and SDK must compile without CarWithin. This does **not** yet mean that the entire iOS App builds or runs without CarWithin.

AppHost (currently App/NativeReceiver for this slice) -> DerPlayCore -> DerPlayIntegrationContracts. Future providers -> DerPlayIntegrationContracts + pinned implementation. No dependency from core/SDK to concrete providers, CarWithin, UIKit or SwiftUI. Existing IntegrationContracts serves as SDK to avoid a breaking rename. ReceiverSupport supplies compatibility ordering, not execution. Compile-time local packages, no runtime code downloading.

| Line | Build65 source result | Remaining gate |
|---|---|---|
| A Core | Independent Swift package; generation and ordered output execution used by NativeReceiver | Whole-app session/device lifecycle |
| B SDK | Provider metadata, capabilities, version; video output/source, audio, geometry/vehicle sample contracts | Real adapters and version policy |
| C CarWithin | Dependency inversion for core and SDK | Actual provider wrapper and independent vendor build |
| D Runtime | Generation invalidation before listener cancellation; 13 start/19 stop actions | Listener/session ownership still in App |
| E Media | Browser frames use synchronous MediaRouter | Other outputs, actual audio/geometry, backpressure and touch ownership |
| F Outputs | Descriptor registry and generic ordered execution | Concrete instances still held by NativeReceiver |
| G PXC/EasyConn | Build64 route/lifecycle policies unchanged | Engine extraction and device tests |
| H BMS | Standalone VehicleDataHub with source/time/validation | Existing BLE/BMS manager and UI not connected |
| I UI/AppHost | Xcode generator links core; no UI moves | Split product target and launch without CarWithin |
| J Upgrade | Dependency check and CI; pins unchanged | Real provider replacement/rollback rehearsal |
| K Tests | Core tests and existing regression checks | Apple performance/device acceptance |
| L Packaging | Source candidate | Windows, Xcode, IPA, device acceptance |

Core types are queue-confined, not Sendable. Existing receiver queue remains owner. Lifecycle batches synchronous and validated before execution; asymmetric startup and teardown, unconditional cleanup including Kove lease. Browser router invokes existing output synchronously; no buffering, transcoding, PTS synthesis or independent nonblocking outputs. ProviderRegistry validates descriptors only. VehicleDataHub does not merge sources or manufacture values. Configured canvas and negotiated canvas distinct. Preserve touch/HID release ordering, Ford plain/auth separation, profile IDs, saved settings, iPhone screen mirroring isolation and R518 UI. No upstream/vendor changes. Do not claim no-CarWithin app startup until independent iOS configuration built and exercised.

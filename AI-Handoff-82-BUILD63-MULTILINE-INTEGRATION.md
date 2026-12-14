# AI Handoff — Build63 multi-line integration

## Exact baseline

- Product version: `0.0.1`
- Build: `63`
- Source branch: `develop`
- Integrated candidate: recorded in `Update/manifest.json` in the OneClick package.
- Previous candidate: Build62 `5cfba962ad0f36b9bcb6e7da66a4e477f13c9b4f`.
- CarWithin baseline: `ffc00a1409a19f1339804aefcafa33602ce229ad`.
- Reviewed CarWithin snapshot: `75d6b348406041adefd43aeea2d4b73543571dc9`.

## What was actually migrated in parallel

### A. DerPlay vehicle profile registry

- New package: `Modules/DerPlayVehicleProfiles`.
- Moved four DerPlay-owned EasyConn definitions and their metadata/PXC policy into a catalog.
- Moved generic EasyConn canvas choices and per-SSID learned canvas persistence.
- `MotorcycleProfile` remains a compatibility facade for stable raw IDs and existing call sites.
- CarWithin named vehicle profiles remain in the existing app profile enum; they were not copied into the DerPlay package.

### B. Receiver recovery support

- New package: `Modules/DerPlayReceiverSupport`.
- Moved `ReconnectingInstrument`, `InstrumentRecoveryProbe`, and stale-video decision policy out of `NativeReceiver`.
- `NativeReceiver` still owns dispatch queue scheduling, current Wi-Fi address, keyframe requests, stop/generation, logging and UI callbacks.

### C. Ford plain PXC protocol boundary

- New `FordPlainProtocol.swift` in `Modules/DerPlayAutomotiveEasyConn`.
- Moved Ford service matching, CLIENT_INFO response, ordinary capture validation, auxiliary business replies, button diagnostics/action mapping and fail-closed auth error.
- Updated `PxcConnection`, `EasyConnDiscovery`, and `CfmotoOutput` to use the explicit Ford protocol namespace.
- No automatic downgrade from secure/authenticated PXC to Ford plain mode was added.
- The stateful PXC session engine remains in `App/PxcConnection.swift`.

### D. Project and CI integration

- Generated Xcode project links all four DerPlay packages.
- Architecture CI tests all four packages and checks ownership of all `Modules/DerPlay*/Sources`.
- Source-level boundary tests cover the vehicle profile facade and receiver recovery wiring.

## Actual architecture

See `docs/architecture/BUILD63-MODULAR-EXTRACTION.md` for the current and target dependency graphs. Important limitation: the full CarWithin-derived runtime is not yet an independently replaceable `CarWithinCore` package. `NativeReceiver`, `PxcConnection`, `CfmotoOutput` and much of `ReceiverViewController` remain in the iOS App target.

## Validation in this environment

- `DerPlayIntegrationContracts`: 3 tests passed.
- `DerPlayAutomotiveEasyConn`: 11 tests passed (including six FordPlainProtocol tests).
- `DerPlayVehicleProfiles`: 4 tests passed.
- `DerPlayReceiverSupport`: 3 tests passed.
- Generic EasyConn/profile fixture: 353 pure policy/parser checks passed; 64 menu IDs/routing and named profile signatures unchanged.
- CarPlay TCP fixture: 16 reported scenarios passed on a separate full run.
- H.264 relay: 15 FFmpeg-decoded frames had identical decoded pixel hashes.
- Project wiring, architecture ownership, shared listener, screen mirroring, Bonjour privacy and upstream snapshot verification passed.
- Swift frontend parse of all touched App files passed.
- Build/version metadata test passed for `0.0.1 Build63`.

Some App-level smoke scripts cannot run on Linux because Apple `Darwin`/`CoreGraphics` modules are unavailable. No Apple Xcode/iOS SDK build, IPA, iPhone installation, physical instrument, UxPlay or CarPlay device acceptance has been performed.

## Next tasks

1. Extract `NativeReceiver` output provider selection and startup/stop composition while preserving serial queue ownership and generation semantics.
2. Split `PxcConnection` session lifecycle from named CarWithin PXC protocol variants; preserve port topology, authentication and reconnect behavior.
3. Wire the existing projection frame/touch/geometry contracts into actual runtime adapters.
4. Move CarWithin-derived runtime into a separate package only after an iOS dependency inventory (UIKit, Network, NetworkExtension, CoreMedia, Security) and AppHost seam are explicit.
5. Keep upstream synchronization three-way and review-based; do not wholesale merge upstream.
6. Run GitHub Actions Xcode build and real-device acceptance before treating Build63 as installable or release-ready.

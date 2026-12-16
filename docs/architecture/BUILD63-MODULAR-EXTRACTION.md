# DerPlay Build63 — Current modular architecture

## Current implemented dependency graph

```mermaid
flowchart TD
    APP[DerPlay iOS App / AppHost + current composition root]
    CORE[CarWithin-derived runtime code still in App target]
    CONTRACTS[DerPlayIntegrationContracts]
    AUTO[DerPlayAutomotiveEasyConn]
    FORD[FordPlainProtocol]
    VEHICLE[DerPlayVehicleProfiles]
    RECOVERY[DerPlayReceiverSupport]
    OPENCF[OpenCfMotoCore vendor package]

    APP --> CORE
    APP --> CONTRACTS
    APP --> AUTO
    APP --> VEHICLE
    APP --> RECOVERY
    VEHICLE --> AUTO
    AUTO --> FORD
    APP --> OPENCF
```

## Module ownership

| Module / area | Owns | Current boundary |
|---|---|---|
| `Modules/DerPlayIntegrationContracts` | UI-independent session, frame, touch, geometry and mode contracts | Contract package; runtime wiring is partial |
| `Modules/DerPlayAutomotiveEasyConn` | DerPlay automotive EasyConn adapter policy and Ford wire compatibility | Independent Swift Package |
| `Modules/DerPlayAutomotiveEasyConn/.../FordPlainProtocol.swift` | Ford plain handshake service matching, CLIENT_INFO, capture validation, business reply policy, button mapping and fail-closed auth error | Explicit wire-policy boundary used by PXC/discovery/output call sites |
| `Modules/DerPlayVehicleProfiles` | Four DerPlay-owned EasyConn profile definitions and generic EasyConn canvas preferences | Independent Swift Package; named CarWithin profiles remain upstream-derived |
| `Modules/DerPlayReceiverSupport` | Instrument reconnect identity, stale-video decision policy, and pure configured-output selection in historical startup order | Foundation-only Swift Package; scheduling and concrete callback composition remain in NativeReceiver |
| `Vendor/OpenCfMotoKit` | OpenCfMoto PXC discovery/session/media engine | Vendor package; DerPlay bridge remains app-side |
| `App/NativeReceiver.swift` | Incoming CarPlay receiver lifecycle, network listeners, session composition and concrete output callback construction | Pure output selection moved to `ReceiverOutputRegistry.Selection`; Core starts only selected actions while preserving full unconditional teardown. Concrete callbacks and resource composition remain in AppHost. |
| `App/PxcConnection.swift` | CarWithin-derived PXC session state machine and named-vehicle variants | Ford wire helpers plus pure first-failure/close-phase and explicit engine-route policies extracted; socket/condition state machine and named variants remain in App target. |
| `App/MotorcycleProfile.swift` | Stable profile IDs and compatibility facade to CarWithin named profiles / DerPlay catalog | Four DerPlay EasyConn definitions delegated; upstream named profiles still local |
| `App/ReceiverViewController.swift` | iOS UI, settings, lifecycle and composition | Still large AppHost; not yet split |

## Target architecture (not yet completed)

```mermaid
flowchart TD
    HOST[AppHost: iOS lifecycle, permissions, scenes, composition]
    UI[DerPlayApplication: UI, BMS, preferences, workflows]
    INTEGRATION[DerPlayIntegration: profiles, PXC adapters, media, touch, discovery]
    CORE[CarWithinCore: upstream receiver, protocol and media runtime]
    HOST --> UI
    HOST --> INTEGRATION
    UI --> INTEGRATION
    INTEGRATION --> CORE
```

The target graph is a roadmap, not the current code layout. In Build63, CarWithin-derived `NativeReceiver`, `PxcConnection`, `CfmotoOutput`, and much of `ReceiverViewController` still compile in the app target. The complete CarWithin core has **not** yet been moved into a separately replaceable package.

## Compatibility invariants

- Preserve persisted `MotorcycleProfile` raw values and menu order.
- Preserve per-SSID EasyConn canvas preference keys and dimensions.
- Keep named CarWithin vehicle profiles and their PXC configuration unchanged.
- Do not downgrade a secure/authenticated PXC session to Ford plain mode.
- Keep `NativeReceiver` queue ownership and stop/generation semantics while moving only pure policies first.
- Keep iOS permissions, `Info.plist`, scenes and application lifecycle in AppHost.
- Upstream synchronization remains three-way and review-based; no wholesale overwrite.

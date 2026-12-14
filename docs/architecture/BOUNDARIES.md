# DerPlay / CarWithin source ownership boundaries

## Objective

Make CarWithin the independently updateable upstream core and keep DerPlay product behavior in an app-owned integration and application layer. The current Build60 tree is a composed application, not yet a physically separated package. This document records the ownership boundary without claiming the migration is complete.

## Target dependency direction

```text
AppHost (Info.plist, entitlements, Xcode target, app lifecycle)
    ├── DerPlayApplication (UI, view models, BMS presentation, settings, branding)
    └── DerPlayIntegration (CarWithin adapters, vehicle extensions, media/output adapters)
             └── CarWithinCore (protocol/session/media/input APIs)
```

Allowed dependencies point down this graph only. CarWithinCore must never import `DerPlay`, app UI, BMS presentation, or product-specific configuration.

## Current reality

- `App/DerPlay/**` is already a mostly app-owned presentation area.
- `App/DerPlay/AutomotiveEasyConn/**` and `App/OpenCfMoto*` are integration-owned.
- `Sources/TDSCarKitCore/**` is the strongest existing reusable-core seam.
- `App/NativeReceiver.swift`, `PxcConnection.swift`, `CfmotoOutput.swift`, `MotorcycleProfile.swift`, `ReceiverConfiguration.swift`, `ReceiverViewController.swift`, `DisplayViewArea.swift`, `SameDeviceProbe.swift`, and `VideoOutputServer.swift` remain shared composition boundaries.
- `App/Info.plist` and `TDSCarKit.xcodeproj` are host-owned configuration, not upstream files to replace wholesale.

## Ownership rules

1. Do not add DerPlay UI or product policy to `Sources/TDSCarKitCore`.
2. Keep DerPlay-owned code under `App/DerPlay/**`, `App/OpenCfMoto*`, and future `Modules/DerPlayIntegration/**`.
3. Shared boundary files may temporarily contain composition glue, but new protocol-specific branches must be implemented behind an adapter where possible.
4. Never resolve a shared-file conflict by blindly choosing `ours` or `theirs`.
5. Keep `Info.plist`, entitlements, project settings and build scripts as host-owned overlays.
6. A CarWithin update is accepted only after upstream tests, DerPlay adapter tests and the iOS host build pass.

## File ownership map

See [`ownership.json`](../../Architecture/ownership.json) for machine-readable rules and the exact 21 overlapping paths identified by the supplied three-way analysis.

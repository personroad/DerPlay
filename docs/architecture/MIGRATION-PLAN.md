# DerPlay modularization plan

## Guardrails

- Preserve Build60 runtime behavior during the first structural phases.
- Do not rename stable profile IDs, PXC message values, Bonjour service types, bundle identifiers, or persisted preference keys as part of module extraction.
- No new vehicle protocol is enabled by architecture work alone.
- Each extraction is reversible and has a focused regression test.

## Parallel workstreams

### A. Upstream source and update pipeline

- Pin the exact CarWithin base and reviewed snapshot.
- Store immutable source snapshots and upstream patch evidence separately from the active application tree.
- Generate a three-way ownership report: base vs upstream candidate vs DerPlay active source.
- Treat overlap as a manual review gate, never an automatic overwrite.

### B. Integration contracts

- Introduce UI-neutral mode descriptors, geometry, video-frame and touch value types.
- Add app-owned adapters that translate current CarWithin types to the contracts.
- Migrate one seam at a time; do not move `NativeReceiver` or `PxcConnection` wholesale in the first pass.

### C. Application boundary

- Keep R518/DerPlay UI, BMS presentation, product settings, branding and dashboard layout in app-owned modules.
- Move DerPlay-only settings out of `ReceiverConfiguration` gradually, with a translation layer preserving old defaults and preference keys.
- Keep `ReceiverViewController` as a temporary composition root until session and media ports are implemented.

### D. Protocol stability

- Freeze protocol behavior while source ownership changes.
- Run Bonjour/local-network permission, iAP2, MFi, RTSP, PXC, CarLife, CarLink, OpenCfMoto and vehicle-profile tests after each integration change.
- Keep real-device acceptance separate from static/host tests.

### E. CI and release

- Add architecture boundary checks and integration-contract package tests.
- Add upstream-diff report generation to pull requests.
- Require explicit review for the 21 known shared paths.
- Build the iOS app on macOS Xcode; Linux tests are supplementary only.

## Migration phases

1. **Phase 0 — Baseline and ownership audit:** complete in this candidate. No protocol runtime changes.
2. **Phase 1 — Contract package and adapter seam:** start with mode descriptors and pure geometry/media/input value types. Keep current implementation behind adapters.
3. **Phase 2 — Vehicle/profile registry:** replace direct DerPlay additions to `MotorcycleProfile` with app-owned descriptors while preserving IDs and menu ordering.
4. **Phase 3 — Receiver extension registry:** extract optional output providers from `NativeReceiver` without changing lifecycle ownership.
5. **Phase 4 — PXC/automotive adapter:** move Ford/plain automotive and generic EasyConn decisions out of `PxcConnection` behind a transport adapter.
6. **Phase 5 — Media/input ports:** separate video frame source, output sink, geometry and HID touch ports.
7. **Phase 6 — Host configuration:** isolate `Info.plist`, entitlements, project generation and widget composition.
8. **Phase 7 — Upstream rebase:** re-evaluate all shared files against the current CarWithin commit; shrink the overlap set before changing the upstream pin.

## Exit criteria

- The CarWithin core can be updated without editing DerPlay UI files.
- DerPlay can be removed from the core tree without deleting upstream functionality.
- The 21 shared paths are either eliminated from the overlap set or have a documented, minimal adapter-only patch.
- The app builds with Xcode and passes the full protocol suite.
- Real devices confirm each supported vehicle mode after the migration.

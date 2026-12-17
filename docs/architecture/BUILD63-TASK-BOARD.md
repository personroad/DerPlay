# Build63 modularization task board

| Workstream | Scope | Status | Evidence / remaining boundary |
|---|---|---|---|
| A. Vehicle profile registry | Extract four DerPlay EasyConn profile definitions and generic canvas persistence | **Completed — first slice** | `DerPlayVehicleProfiles`; 4 package tests; stable raw IDs and existing profile signature regression passed. Named CarWithin profiles remain in `MotorcycleProfile`. |
| B. Receiver recovery policy | Extract reconnect instrument model and stale-video decision policy | **Completed — first slice** | `DerPlayReceiverSupport`; 3 package tests; `NativeReceiver` still owns scheduling and full output lifecycle. |
| C. Ford PXC wire policy | Separate Ford plain handshake helpers from generic automotive adapter | **Completed — first slice** | `FordPlainProtocol`; 6 package tests; PXC TCP fixture passes 16 scenarios. Stateful `PxcConnection` remains in App. |
| D. Project / CI / ownership | Link all packages, generate Xcode project, package tests, source ownership and regression checks | **Completed for Build63 candidate** | Four package test suites and architecture workflow are wired. Apple Xcode build remains pending. |
| E. NativeReceiver output registry | Extract CarLife/CarLink/instrument output provider selection and lifecycle composition | **Partial — selection and input callback slices implemented** | `ReceiverOutputRegistry.Selection` owns pure activation policy; Core starts only selected actions in compatibility order. Full shutdown remains unconditional. Generation-bound input bindings now reject stale CarLife/CarLink input; remaining resource/status composition stays in AppHost; see `BUILD135-OUTPUT-SELECTION-MAINTENANCE.md`. |
| F. PXC session engine boundary | Separate generic OpenCfMoto path, Ford compatibility, and named CarWithin PXC variants | **Partial — lifecycle, route and pull state slices implemented** | Pure first-failure/close-phase and explicit engine-route policies moved to `DerPlayAutomotiveEasyConn`; socket/condition ownership and wire/session behavior remain in AppHost. See `BUILD135-PXC-POLICY-EXTRACTION.md`. Pull accounting now lives in `PxcPullState`; six native TCP loopback invocations including Voge restart pass. Remaining stateful session/protocol variant extraction remains open. |
| G. Media / touch runtime ports | Wire `ProjectionVideoFrameSourcePort`, `ProjectionTouchSinkPort`, geometry contracts into real outputs | **Next** | Contracts exist; runtime adapters and integration tests are incomplete. |
| H. CarWithin core package | Move upstream-derived receiver/protocol/media sources behind a stable package boundary | **Not started** | Requires AppHost boundary and iOS-specific dependency inventory; do not force UIKit/NetworkExtension into a pure package. |
| I. Upstream sync automation | Refresh upstream snapshot, classify changes, apply reviewed commits, run adapter compatibility tests | **Foundation exists; automation incomplete** | Three-way audit and pinned snapshots exist; auto-applying upstream commits is not yet enabled. |
| J. Device acceptance | Xcode build, IPA, iPhone, CarPlay head unit, UxPlay and real dashboard tests | **Pending** | Linux environment lacks Apple SDK; CI and owner hardware required. |

## Merge / release gate

A workstream is complete only when it has (1) a real source migration or behavior change, (2) deterministic tests, (3) a project/CI integration change where needed, and (4) explicit remaining-risk notes. A green source test does not imply iOS compilation or hardware acceptance.

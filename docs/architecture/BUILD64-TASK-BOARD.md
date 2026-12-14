# Build64 continuation task board

Baseline: Build63 `86c705220c4aed7f0c1a2f97621e7128fc015e2f`. Build64 is a source candidate, not a device-accepted release.

| Workstream | Build64 result | Remaining gate |
|---|---|---|
| A–D | Build63 packages and prior ownership preserved | Device acceptance still pending |
| E | Ordered 13 startup groups and 19 unconditional stop actions extracted to ReceiverSupport; App owns provider closures, generation and queue | Extract provider-specific dependencies and video/audio fan-out; real hardware |
| F | Native PXC lifecycle transitions and explicit engine-route policy extracted within the App source | Move native/vendor engine behind a stable transport/session API; validate named protocols on device |
| G | Browser output uses frame relay; automotive and OpenCfMoto input use snapshot-to-phase bridge; configured HID canvas uses pixel contract | Real negotiated geometry port, actual source PTS, other output paths, device touch validation |
| H | Direct-import inventory and AppHost migration gates generated and checked in CI | Transitive dependency/type graph; Apple SDK build; full replaceable runtime package not created |
| I | Read-only three-way audit rerun on the same immutable pins; generated cache paths excluded | Review 21 overlaps; fetch a new snapshot only with evidence and separate approval; no auto-application |
| J | Linux unit, policy, TCP, relay, source and metadata tests | macOS Xcode build, IPA, parked-device regression, UxPlay and sign-off |

## Safety and validation

- Queue ownership, generation, cleanup order, identity/authentication behavior and named vehicle IDs remain as in Build63. No changes to upstream snapshots or remote refs.
- The frame contract now expresses an unknown PTS with `nil`; the upstream parser does not expose source PTS. The configured receiver canvas is not represented as negotiated vehicle geometry.
- Touch bridge preserves ordered full snapshots; invalid or duplicate contract inputs fall back to the old snapshot path. Each bridge is scoped to one source/run; its callbacks are serialized with a lock because teardown may originate from a transport worker. HID slot management remains unchanged.
- Four module suites: 27 tests passed. PXC lifecycle/route fixture and 16 TCP fixture scenarios passed; 353 policy/parser checks and 64 mode identities/routing checked; H.264 relay passed 90 decoded frame hashes. The TCP fixture covers native Ford, not real OpenCfMoto or physical devices.
- Project regeneration, package wiring, metadata, architecture, source parse, mirror/Bonjour guards passed. Xcode/iOS SDK, IPA and device acceptance not executed.

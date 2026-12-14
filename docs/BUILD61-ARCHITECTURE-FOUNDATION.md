# DerPlay 0.0.1 Build61 — architecture foundation candidate

## Purpose

Build61 is the first structural delivery for the CarWithin / DerPlay decoupling effort. It introduces pinned upstream evidence, a three-way sync audit, machine-readable source ownership, a narrow integration-contract package, and CI guards. It deliberately does not rewrite the receiver, PXC protocol, vehicle profiles, audio, video, or touch runtime paths.

## Parallel workstreams integrated

1. **Upstream sync:** pinned CarWithin baseline `ffc00a1409a19f1339804aefcafa33602ce229ad` and reviewed snapshot `75d6b348406041adefd43aeea2d4b73543571dc9`; immutable archives and patch evidence are stored under `Upstream/`.
2. **Ownership boundaries:** `Architecture/ownership.json` classifies upstream core, DerPlay application, integration adapters, shared seams and host configuration. The 21 overlapping paths remain explicit review gates.
3. **Integration contracts:** `Modules/DerPlayIntegrationContracts` defines UI-neutral mode descriptors, geometry, video-frame and touch contracts. `MotorcycleProfile` is translated through an app-owned adapter.
4. **Protocol stability:** shared listener and Bonjour/local-network invariants are covered by static regression checks. No runtime protocol behavior is changed in this candidate.
5. **CI:** `.github/workflows/architecture-boundaries.yml` verifies snapshots, ownership, contract tests, upstream diff and local Xcode package wiring.

## Three-way audit

Compared baseline, reviewed upstream snapshot and active Build60 source:

- 51 upstream-only modified files.
- 42 DerPlay-only modified files.
- 21 files modified by both sides and requiring semantic review.
- 4 files whose modified content has converged.
- 164 DerPlay-added files.
- 27 upstream-added files.

The detailed path inventory is `docs/architecture/UPSTREAM-DIFF-75D6B348.md` and machine-readable JSON is next to it. The audit is read-only and never applies a patch.

## Contract package scope

The package is linked into the iOS app target and its unit tests run independently. Only the mode catalog is currently adapted from `MotorcycleProfile`. Session/media/touch ports are contracts for future incremental extraction; they do not yet replace `NativeReceiver`, `PxcConnection`, `ReceiverViewController` or the existing HID path.

## Compatibility and test boundary

- App marketing version remains `0.0.1`; build number is `61`.
- Existing mode IDs, saved preferences, PXC messages, Bonjour service names, bundle identifiers and runtime protocol paths are unchanged.
- The package's three unit tests pass on Linux Swift 6.2.
- Ownership, snapshot hashes, listener declaration and project-wiring static checks pass locally.
- Apple Xcode/iOS SDK compilation, IPA creation, installation and physical CarPlay acceptance have not been performed here.

## Next migration steps

1. Extract DerPlay-specific profile registration from `MotorcycleProfile` into the new catalog while preserving stable IDs and order.
2. Add an extension registry to the receiver composition root, without changing its lifecycle.
3. Move Ford/plain automotive branches out of `PxcConnection` behind a dedicated transport adapter.
4. Split media source/output and touch sink from the receiver controller.
5. Reduce the 21 shared paths before advancing the CarWithin upstream pin.

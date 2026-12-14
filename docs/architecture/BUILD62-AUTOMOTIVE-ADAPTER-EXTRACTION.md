# Build62 — Automotive EasyConn adapter extraction

## What actually moved

`App/DerPlay/AutomotiveEasyConn/AutomotiveEasyConnAdapter.swift` was moved, not copied, into the standalone local Swift package:

`Modules/DerPlayAutomotiveEasyConn`

The extracted module owns DerPlay-specific automotive EasyConn compatibility policy: conservative Ford service-name matching and plain-mode validation, touch parsing and coordinate normalization, input admission/congestion helpers, output canvas validation, and persisted per-network sent-profile bindings.

The old App source file was removed from the Xcode source glob. The app now links the package product and imports it from the eight source files that consume its public API. Existing command values, profile IDs, preference keys, Bonjour names, session lifecycle, OpenCfMoto PXC discovery/handshake, H.264 relay, and HID ownership are unchanged.

## What did not move

This extraction does not claim that `NativeReceiver.swift`, `PxcConnection.swift`, `MotorcycleProfile.swift`, `CfmotoOutput.swift`, or `ReceiverViewController.swift` are fully decoupled. They still orchestrate the current runtime and remain in the shared-boundary review list. This is one real, bounded migration slice, not completion of the overall architecture program.

## Build integration

- `Tools/generate_project.py` adds the local package reference and product dependency to the iOS app target.
- Source consumers use `#if canImport(DerPlayAutomotiveEasyConn)` so existing standalone protocol smoke harnesses can compile the extracted source in their fixture module while the Xcode app imports the package product.
- Legacy smoke-test paths now point to the package source.
- CI runs `swift test --package-path Modules/DerPlayAutomotiveEasyConn`.
- `Tools/verify_architecture_ownership.py` checks the package source is explicitly DerPlay-owned and has no CarWithin core / UIKit / SwiftUI dependency.

## Validation performed in this environment

- New package tests: 6 passed.
- Existing Integration Contracts package tests: 3 passed.
- Automotive generic EasyConn profile/routing smoke: passed.
- OpenCfMoto PXC routing source contract: passed.
- Automotive H.264 relay test with FFmpeg decoded pixel hashes: passed (15 frames, identical decoded pixels).
- Automotive TCP compatibility suite: all 16 reported scenarios passed on the full rerun.
- Project generation and local package wiring check: passed.
- Bonjour/local-network, screen-mirroring, shared-listener, ownership, and upstream snapshot checks: passed.

Apple Xcode/iOS SDK build, IPA generation, iPhone installation, and real dashboard acceptance have not been performed in this environment.

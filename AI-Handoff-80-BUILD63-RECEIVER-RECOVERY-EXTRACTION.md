# AI Handoff — Build63 receiver recovery policy extraction

## Baseline

Build62 candidate: `5cfba96` (`refactor: extract automotive EasyConn adapter package`).

## Actual migration

Created `Modules/DerPlayReceiverSupport` as a Foundation-only Swift Package.

Moved the DerPlay-specific recovery model out of `NativeReceiver`:

- `ReconnectingInstrument` stable cases and display names.
- `InstrumentRecoveryProbe` immutable attempt token (UUID, instrument, target address, receiver generation, reconnect start uptime).
- `InstrumentRecoveryPolicy.shouldReportStale` decision policy.
- Three-second stale-video delay constant.

`NativeReceiver` remains the queue/lifecycle composition root and still owns scheduling, network address lookup, keyframe requests, logging, and UI callbacks. It now delegates the stale-video decision to the package. Stopping the receiver invalidates the active probe.

`ReceiverViewController` continues using the nested compatibility typealias `NativeReceiver.ReconnectingInstrument`, so existing callback signatures remain stable.

## Build integration

- Linked `DerPlayReceiverSupport` as a local Swift Package in the generated Xcode project.
- Updated project generation, package wiring tests, ownership rules, architecture CI, and added `Tools/test_receiver_recovery_boundary.py`.

## Tests run

- `swift test --package-path Modules/DerPlayReceiverSupport` — 3 passed.
- `python3 Tools/test_receiver_recovery_boundary.py` — passed.
- `python3 Tools/test_project_contract_wiring.py` — passed.
- `python3 Tools/verify_architecture_ownership.py` — passed.
- `python3 Tools/test_shared_listener_contract.py` — passed.
- `swiftc -frontend -parse App/NativeReceiver.swift App/ReceiverViewController.swift` — passed.
- `git diff --check` — passed.

## Not completed

No Apple Xcode/iOS SDK build, IPA, installation, or real dashboard reconnection test. This extracts recovery policy only; it does not yet extract the full NativeReceiver output composition or network lifecycle.

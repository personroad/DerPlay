# Build025 cumulative handover

## Baseline and scope

- Baseline: Build024 Hotfix1, `4f0dc5eb500af7d12b4278b7d919f244406a8c90` (`build024`).
- Release identity: `0.9.9`, build number `25`.
- This source tree cumulatively contains the Build025 BMS display policy, output-picture telemetry, CarLink final-write telemetry bridge, CarLife discovery diagnostics, and generic EasyConn first-canvas preflight.
- The original 38 formal tasks are preserved; this note does not add to that task set.

## Key behavior

1. Generic projection modes suppress the local BMS overlay without disabling BMS acquisition, records, or Live Activities.
2. Output-picture telemetry is observed at the actual output/write completion boundary. Unknown dimensions, codec, or rate remain unknown. A successful local write is not proof of vehicle ACK or physical display.
3. CarLink picture telemetry is attached only to real live VCL access units and counted only after all non-empty RTP packets for a frame have completed the existing write path. The local C ABI is not a vehicle protocol extension.
4. CarLife first-discovery diagnostics report interface/route context, UDP send outcomes and errno, and socket retirement. Discovery targets, ports, and cadence are unchanged. Root cause remains subject to a fresh vehicle log.
5. Generic EasyConn preflights the actual acknowledged REQ16 canvas before native CarPlay startup when available, with a bounded wait, manual-canvas protection, and compatibility fallback. A fresh head-unit log is still required to prove first-run behavior.

## Portable validation

- `DerPlayCore`: 88/88 Release tests passed.
- `DerPlayIntegrationContracts`: 9/9 Release tests passed.
- `DerPlayAutomotiveEasyConn`: 22/22 Release tests passed.
- Focused Build025 tests: BMS mode display, CarLife discovery diagnostics, CarLink picture bridge, generic EasyConn canvas preflight, Ninebot picture bridge, output-picture telemetry, and Build025 version metadata all passed in the Linux container.
- Modified Swift syntax parsing and the source-level/portable regression evidence are recorded in `Evidence/Build025-tests/`.

## Not yet validated

- No iPhoneOS Xcode/Apple SDK build or installable IPA was produced in the Linux environment.
- Cargo/Rust compilation for CarLink was not run in this environment.
- No new real CarLife first-start/stop/restart diagnostic log has been captured.
- No new real EasyConn head-unit log has yet proved that REQ16 precedes the first native `/info` without a corrective restart.
- Physical vehicle acceptance and full output-path device validation remain pending.

This is a complete source and Git handover for compilation/testing, not a release-ready IPA.

## BalancedArtworkCorners deployment-state packaging hotfix

The runtime file `Windows/deployment-state.json` is written by dispatch and Run ID matching; it must not be shipped or listed in the immutable delivery `SHA256SUMS.txt`. The verifier now explicitly rejects incorrectly generated manifests that include this file. The exact request/SHA/runner/profile matching and non-force-push deployment remain unchanged. Regression coverage includes repeated verification and offline restore after runtime state creation, update and deletion, plus rejection of modified immutable files. No iOS code or protocol behavior changed.

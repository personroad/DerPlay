# Build61 handoff — modularization foundation

## Baseline

- Build60 candidate: `a1fbaf0a1dc5e553252af581808f7d82cb44b0c0`.
- Build61 is the current `develop` candidate; exact commit/tree are in `Update/manifest.json`.
- CarWithin base: `ffc00a1409a19f1339804aefcafa33602ce229ad`.
- Reviewed CarWithin snapshot: `75d6b348406041adefd43aeea2d4b73543571dc9`.

## What changed

- Added immutable CarWithin base/latest source ZIPs and upstream patch evidence under `Upstream/`.
- Added `Tools/audit_upstream_sync.py` for a three-way file ownership comparison.
- Added `Architecture/ownership.json` and `Tools/verify_architecture_ownership.py`.
- Added `Modules/DerPlayIntegrationContracts` and app-owned `DerPlayProjectionModeAdapter.swift`.
- Linked the local contract package from `Tools/generate_project.py` into the iOS app target.
- Added shared listener regression checks and architecture CI.
- Incremented app/widget build metadata to 61.

## What did not change

No runtime changes to `NativeReceiver`, `PxcConnection`, iAP2, MFi, RTSP, PXC, CarLife, CarLink, OpenCfMoto, H.264, audio, HID, AirPlay HLS or browser output. The contract ports for session/media/touch are not yet wired to runtime code.

## Validation performed

- `swift test --package-path Modules/DerPlayIntegrationContracts`: 3 tests passed.
- `python3 Tools/verify_upstream_snapshots.py`: all snapshot and patch hashes passed.
- `python3 Tools/verify_architecture_ownership.py`: passed.
- `python3 Tools/test_shared_listener_contract.py`: passed.
- `python3 Tools/test_project_contract_wiring.py`: passed.
- `python3 Tools/audit_upstream_sync.py`: generated current three-way report.
- `python3 Tools/generate_project.py`: regenerated Xcode project with local contract package.

Not performed: `xcodebuild`, IPA, iPhone install, CarPlay real-device tests. Do not claim Build61 fixes the previously reported all-modes startup failure; this candidate preserves runtime behavior and adds architecture/test foundations only.

## Next action

Run the exact Build61 candidate through GitHub Actions on macOS. If compilation passes, install and verify startup separately. Then begin phase 2 by moving DerPlay-only mode registration out of `MotorcycleProfile` without changing stable raw IDs or UI order.

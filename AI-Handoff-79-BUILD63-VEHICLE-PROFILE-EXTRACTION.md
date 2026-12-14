# AI Handoff — Build63 DerPlay vehicle profile extraction

## Baseline

Build62 candidate: `5cfba96` (`refactor: extract automotive EasyConn adapter package`).

## Actual migration

Created `Modules/DerPlayVehicleProfiles` as a local Swift Package depending on `DerPlayAutomotiveEasyConn`.

Moved the four DerPlay-owned EasyConn profile definitions out of the shared `App/MotorcycleProfile.swift` metadata switches and into `DerPlayVehicleProfileCatalog`:

- `easyConnGeneric`
- `easyConnGenericLegacy`
- `easyConnGenericAuto`
- `automotiveEasyConn`

The app enum remains as a compatibility facade because existing configuration, menu routing, and saved raw IDs depend on it. It delegates DerPlay-owned title/detail/instructions, experimental status, canvas dimensions, FPS, and PXC policy to the package. The app translates the package's neutral PXC policy to the existing `CfmotoProfile`/`PxcConnection.Variant` at the AppHost boundary.

Moved `EasyConnGenericCanvas` and `EasyConnGenericCanvasMemory` into the package without changing raw values, dimensions, SSID preference key prefix, or validation bounds.

CarWithin named motorcycle profiles remain in the shared upstream-derived profile enum and were not copied into the DerPlay package.

## Build integration

- Linked `DerPlayVehicleProfiles` as a local Swift Package product in the generated Xcode project.
- Updated `Tools/generate_project.py`, project wiring tests, architecture ownership, and GitHub Actions.
- Added imports to `ReceiverViewController` and `OpenCfMotoPxcBridge` for the moved canvas types.

## Tests run

- `swift test --package-path Modules/DerPlayVehicleProfiles` — 4 passed.
- `python3 Tools/test_derplay_easyconn_generic.py` — passed; checks 64 unchanged menu identities/routing and existing named profile signature against the approved baseline.
- `python3 Tools/test_derplay_open_cfmoto_route.py` — passed.
- `python3 Tools/test_project_contract_wiring.py` — passed.
- `python3 Tools/verify_architecture_ownership.py` — passed.
- `python3 Tools/verify_upstream_snapshots.py` — passed.
- `git diff --check` — passed.

## Not completed

No Apple Xcode/iOS SDK build, IPA, installation, or physical instrument test. The `MotorcycleProfile` enum still contains the upstream-derived named profile definitions and app-specific `CfmotoProfile` translation; those are future migration work, not claimed as extracted here.

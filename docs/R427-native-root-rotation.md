# R427 — Native root rotation repair

Status: development candidate; not an IPA or device-accepted build.

## Baseline finding

The R426 phone path already requests native scene geometry through `UIWindowScene.requestGeometryUpdate` and uses `UIViewController.viewWillTransition`. The defect was not absence of Apple's rotation API. The native transition was combined with additional per-view layout work: the home column and connection button were reconciled while the root scene was changing size, and the fullscreen video host was unmounted during the exit animation.

## R427 production changes

- `App/AppDelegate.swift`
  - Add a window-level gradient backing below the root navigation controller.
  - Keep navigation backing transparent so rotation cannot expose a flat controller color around the root view.
- `App/DerPlayGlassUI.swift`
  - Add `DerPlayWindowBackdropView`, matching the home light/dark linear and radial gradient.
  - Add a layout-reconciliation suspension to `ConnectionControlLayer`; while suspended, its manually framed playback button is not independently remeasured or rendered to a new frame.
- `App/ReceiverViewController.swift`
  - Retain the home backdrop controller and hide its local copy during UIKit size transitions, revealing the window-level matching gradient underneath.
  - Freeze home-column and toolbar reconciliation while a root fullscreen transition owns geometry.
  - Keep the persistent fullscreen video host mounted and in front throughout native fullscreen exit rotation; unmount only after the transition settles.
  - Permit fullscreen surface geometry to track the UIKit-supplied destination size during both entry and exit.
  - Keep the connection toolbar frozen until the root fullscreen state or portrait recovery has settled.

## Regression coverage added/updated

- `Tools/derplay/test_r427_native_root_rotation.py`
- `Tools/derplay/test_r413_rotation_backing.py`
- `Tools/derplay/r299_method_migration.py`

The R427 tests protect source wiring and ordering. They do not execute UIKit animations and are not device acceptance.

## Current verification

- All 229 `Tools/derplay/test_*.py` modules executed independently: 229/229 passed. The 228 unittest modules contain 846 test cases; the executable identity DER smoke also passed.
- R397/R410/R413/R426/R427 focused integration tests: 76/76 passed.
- Additional focused integration run: 68/68 passed.
- R426 production sizing policy: 914 assertions passed.
- R411 persistent-host geometry: 523 assertions passed.
- R409 preview reconciliation: 266 assertions passed.
- R349 pane-layer geometry: 31,238 assertions passed.
- Browser initial geometry: 17/17 passed.
- `Tools/derplay/preflight.py`: passed.
- Current source inventory: passed.
- Swift frontend syntax parse for `App/AppDelegate.swift`, `App/ReceiverViewController.swift`, and `App/DerPlayGlassUI.swift`: passed.
- Fresh project generation and project-consistency comparison: passed.
- R427 patch dry-run against pristine R426: all nine files matched and applied cleanly.
- The modules were executed independently in batches, not as one monolithic `unittest discover` invocation. The Apple Security/CryptoKit identity-import smoke is macOS-only and was not run here; the cross-platform identity DER smoke passed.
- `swift test --filter PairSetupTests` is blocked on Linux by the missing Apple `CommonCrypto/CommonCryptor.h` header. This is an environment limitation, not an iOS build result.
- Xcode/iOS SDK and `xcodebuild` are unavailable in this Linux environment. No IPA compilation or iPhone animation test has been performed.

## Required device acceptance

1. Enter fullscreen from portrait; check that the whole root interface follows the system rotation without the toolbar independently moving or deforming.
2. Inspect all four edges during intermediate frames in both light and dark appearance.
3. Exit fullscreen; verify the video host remains full-screen through the native rotation and the original home layout returns only after settling.
4. Interrupt/cancel entry and exit; verify portrait recovery and toolbar layout.
5. Verify video continuity, fullscreen touch mapping, PiP, and the previously accepted home UI.

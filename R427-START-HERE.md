# DerPlay R427 / Build18 — native root rotation repair

## Candidate status

R427 is a source candidate based on the pristine R426 delivery. It is **not** an Xcode-built IPA and has **not** passed iPhone visual acceptance.

## User-visible defects addressed

The target is the portrait-home ↔ landscape-fullscreen transition on the local iPhone path:

- A different flat/black colour appearing around the screen edges during rotation.
- The start/stop control being independently repositioned or resized while the root view rotates.
- The video card/renderer being split from the rest of the interface, causing visibly separate movement or misalignment.

## Production changes

- `App/AppDelegate.swift`: install a window-level gradient backing before the window becomes visible; keep the navigation backing transparent.
- `App/DerPlayGlassUI.swift`: add the window backdrop gradient and suspend `ConnectionControlLayer` frame reconciliation while the root scene is rotating.
- `App/ReceiverViewController.swift`: freeze home-column and toolbar reflow during root geometry ownership; keep the persistent fullscreen video host mounted through native exit rotation; only unmount after UIKit's transition completion; use UIKit's destination geometry for the fullscreen video surface.

The implementation continues to use `UIWindowScene.requestGeometryUpdate` and `UIViewController.viewWillTransition`. It does not replace the system rotation with independent per-control transforms.

## Verification completed in this environment

- All 229 `Tools/derplay/test_*.py` modules executed independently: 229/229 passed.
- Those modules contain 846 Python `unittest` cases; the executable identity DER smoke also passed.
- Rotation/home-preview focused regression: 76/76 passed.
- A further focused integration run: 68/68 passed.
- R426 home-preview production sizing policy: 914 assertions passed.
- R411 persistent host geometry: 523 assertions passed.
- R409 preview reconciliation: 266 assertions passed.
- R349 pane-layer geometry: 31,238 assertions passed.
- Browser initial geometry: 17/17 passed.
- `Tools/derplay/preflight.py`: passed.
- `current_source_integrity.py verify DerPlay/R337-current-source.json`: passed.
- Swift frontend syntax parse for `AppDelegate.swift`, `ReceiverViewController.swift`, and `DerPlayGlassUI.swift`: passed.
- Fresh project generation and project-consistency comparison: passed.
- R427 patch dry-run against pristine R426: all 9 files matched and applied cleanly.

The test modules were run independently in batches rather than as one monolithic `unittest discover` process. The platform-specific Apple Security/CryptoKit identity-import smoke was not run because this environment is Linux; the cross-platform identity DER smoke passed.

## Build and device limitations

- This environment is Linux and has no `xcodebuild` or iOS SDK.
- `swift test --filter PairSetupTests` cannot build the package here because the Linux toolchain lacks Apple's `CommonCrypto/CommonCryptor.h` header. This is an environment limitation; it is not evidence of an iOS build result.
- No IPA build, install, or iPhone visual animation test is claimed.

## Required next validation on macOS / iPhone

1. Run the existing strict `Build DerPlay unsigned IPA` GitHub Actions workflow on the R427 source.
2. Confirm the iOS 26+ SDK build and IPA verification pass.
3. On iPhone, record portrait-home → landscape-fullscreen and exit, checking all four edges in light and dark appearance.
4. Repeat with interrupted/cancelled entry and exit.
5. Confirm start/stop control position/size, video continuity, fullscreen touch mapping, PiP, and previously accepted home UI.

Do not promote the candidate or call it delivered until those checks are complete.

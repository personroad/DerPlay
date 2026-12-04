# DerPlay R425 / Build18 — home layout width fix candidate

## Why R424 did not fix the screenshot

The user compared the R424 iPhone screen with the earlier accepted home layout and reported no improvement. Inspection of the exact R424 source showed that the dashboard column still relied on a priority-999 minimum-width inequality while its SwiftUI `UIHostingController` published intrinsic content size. A short status state could therefore continue to produce a narrower home column. The previous R423/R424 source-level checks only confirmed the presence of a flexible SwiftUI frame and the lower-bound constraint; they did not prove a stable viewport-sized column.

The current screenshot also shows the dashboard state `本机 CarPlay`, while the accepted reference screenshot shows `浏览器`. In this code, `本机 CarPlay` means browser output is selected but browser video output is disabled. The old reference was a running browser-video session. Preview geometry must continue to come from the active display plan; this candidate deliberately does not hardcode a portrait or landscape ratio to make two different output states look alike.

## R425 production change

- Replace the priority-999 lower-bound width with a required concrete width constraint.
- Recompute the home column width from the scroll viewport on every settled layout: `min(max(0, viewportWidth - 32), 720)` points. This preserves the established 16pt side gutters and 720pt iPad cap.
- Keep the SwiftUI dashboard host and fixed footer slot tied to the same column width.
- Add bounded diagnostics when the width or selected preview raster ratio changes. Logs include viewport/column width, selected raster, output mode, browser-video toggle and ratio; they do not include credentials.
- Keep preview ratio sourced from the selected display plan/crop. No forced 1:1, 16:9 or portrait ratio is introduced.
- Do not change CarPlay protocol, video renderer, audio routing, touch mapping, fullscreen or PiP behavior.

## Verification performed

- Focused home/dashboard/glass/preview regression group: 92/92 passed.
- `Tools/derplay/preflight.py`: passed.
- `Tools/derplay/current_source_integrity.py verify DerPlay/R337-current-source.json`: passed.
- Swift frontend parse for `App/ReceiverViewController.swift` and `App/DerPlayGlassUI.swift`: passed.
- Full `unittest discover` was attempted twice but exceeded the local 300-second execution limit before completion. No full-suite pass is claimed.

## Not yet verified

- No Xcode/iOS SDK build or IPA is claimed.
- No iPhone visual acceptance has been performed for R425.
- The screenshot's current `本机 CarPlay` state must be compared with the reference using the same browser-video setting if the goal is to validate the live browser preview ratio. The app now logs the exact planned raster and ratio for diagnosis.

## Build

Candidate branch: `build/0.0.1-build18-r425`. Use the existing strict GitHub Actions workflow `Build DerPlay unsigned IPA`; download an IPA only after strict CI and the actual Xcode build succeed.

## Safety

No private accessory identity, certificate, signing key or Apple signing material is included. The deployment helper targets the public `personroad/DerPlay` repository and creates only the R425 candidate branch; it does not modify `main` or overwrite an existing branch. Review the helper and confirm public-source publication is intended before running it.

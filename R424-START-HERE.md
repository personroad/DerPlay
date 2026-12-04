# DerPlay R424 / Build18 — R423 CI test-alignment candidate

## Scope

R424 is based on the R423 home-layout candidate. It preserves all R423 production Swift changes and fixes the two preflight failures reported by the user's GitHub Actions artifact.

## CI failure diagnosis

The uploaded R423 `preflight.log` completed 834 Python unit tests with exactly two failures in `Tools/derplay/test_r88_glass_hierarchy.py`:

- `test_dashboard_native_glass_has_no_extra_shadow` expected `rows.glassEffect(...)`.
- `test_dashboard_keeps_accessible_solid_and_legacy_material` expected the solid and legacy material modifiers directly on `rows`.

The current production SwiftUI source intentionally introduces `expandedRows`, defined as `rows.frame(maxWidth: .infinity, alignment: .leading)`, then applies the native glass, reduced-transparency solid background and legacy material to that width-expanded wrapper. The old tests were coupled to the previous local variable name and did not reflect this wrapper.

R424 updates those assertions to verify `expandedRows` and explicitly verify that it expands the original `rows`. The production Swift files, runtime behavior, CarPlay protocol, renderer, touch routing, and layout implementation are unchanged from R423. The two tests are not disabled or skipped.

## Verification performed

- Exact R423 CI failure tests: 2/2 passed after the assertion update.
- Focused UI regression group (`test_r88_glass_hierarchy`, `test_glass_ui`, `test_dashboard`, `test_r423_home_layout`): 46/46 passed.
- Build workflow tests: 7/7 passed.
- Frozen baseline tests: 2/2 passed.
- CarLife startup tests: 5/5 passed.
- Branding tests: 3/3 passed.
- Browser resize tests: 3/3 passed.
- `Tools/derplay/preflight.py`: passed.
- `Tools/derplay/current_source_integrity.py verify DerPlay/R337-current-source.json`: passed.

A fresh full `unittest discover` attempt exceeded the local 300-second execution limit and was terminated before completion; no full-suite pass is claimed. The user's R423 CI log is the evidence for the previous 834-test run and its two failures.

## Not yet verified

- GitHub Actions has not yet been rerun on R424.
- No Xcode/iOS SDK build or IPA is claimed by this local environment.
- No iPhone visual acceptance has been performed for the R423 layout changes.

## Build

Use the existing strict GitHub Actions workflow `Build DerPlay unsigned IPA`, selecting candidate branch `build/0.0.1-build18-r424`. Keep Build18 unchanged. Download the IPA only after strict CI and the actual Xcode build succeed.

## Safety

No private accessory identity, certificate, signing key or Apple signing material is included. The deployment helper targets the public `personroad/DerPlay` repository and creates only the R424 candidate branch; it does not modify `main` or overwrite an existing branch. Review the helper and confirm public-source publication is intended before running it.

# Build141 CI Runner and Quick-Delivery Correction

## Findings

- Build140 quick delivery still ran Core, IntegrationContracts, and AutomotiveEasyConn Release tests on the macOS runner before the actual iPhoneOS application build.
- The same run then built the bundled app. Those portable Swift package tests do not require Xcode and were previously exercised on Linux in local verification.
- The supplied Build #31 screenshot shows `macos-26` waiting for a hosted runner; it is the Apple Silicon standard runner, not the Intel runner used by the successful Build139 CI delivery.
- GitHub's published standard runner reference lists macOS 26 ARM64 as 3 CPU / 7 GB and macOS 26 Intel as 4 CPU / 14 GB. Build139 run 50003217057 records `macos-26-intel` / `x86_64`; its final candidate IPA build/package/upload job took about 7m14s.

## Build141 changes

1. Make `macos-26-intel` the only supported macOS CI runner across iOS dispatch, architecture checks, and Swift PR checks; the Windows launcher also exposes only Intel. The old ARM64 menu choices remain visible but are explicitly disabled to prevent accidental selection.
2. Move quick Core, SDK, PXC and BMS regression tests into `candidate-quick-regressions` on `ubuntu-24.04`. This job runs in parallel with candidate source review and does not consume a macOS runner.
3. Make the macOS quick job depend on source review and portable regressions, then compile the bundled iPhoneOS app once and package that same output.
4. Serialize all workflow runs on the same branch, independent of runner/profile, to prevent duplicate runs from competing for macOS capacity.
5. Before dispatch, the Windows launcher checks active `workflow_dispatch` runs on the same candidate branch and cancels runs from superseded commits. It refuses to dispatch a duplicate run for the exact same commit.

## Safety

- No app/product source behavior, CarWithin runtime code, IPA packaging validation, or full validation gates are weakened.
- Full architecture/product acceptance remains selectable and continues to run on Intel.
- Quick remains a development-only IPA profile, not a replacement for full acceptance.
- No DerivedData cache is introduced in this correction. First verify the Intel baseline and actual Build141 duration; then consider caching only if measured logs show it is beneficial. Large DerivedData archive/restore can itself make a build slower.
- The old Build140 #31 run cannot be cancelled by the new workflow concurrency group because its group was defined by the old YAML. The launcher will cancel it when Build141 is triggered; the user can also cancel it manually before using the new package.

## Validation required

Local static routing tests, Linux Swift package tests, PowerShell syntax/runtime checks where available, and YAML parsing are required before delivery. Real Apple CI and Windows launcher execution remain user-side validation; Build141 is not considered Apple-CI-passed until the workflow completes and uploads a new IPA.

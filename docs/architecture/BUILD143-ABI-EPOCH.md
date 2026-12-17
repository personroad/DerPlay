# Build143 · ABI epoch 1 migration

## Input and scope

The exact accepted input is Build142 Fix2, `588bd1ee3b4a0effeff49613f34d0f4c15dc2079`, tree `ec20b685b365b0e75271fb7e1c731366411da893`. User-provided Run 50070175650 reports success for Apple Silicon full CI, including all four native modes, source review, provider replacement, product protection and unsigned IPA delivery. The log ZIP SHA256 is `5c3c6f2aa7e5456f7d0035a53b0048f4e053c721ce441dc3d79a9de9d4d51be3`. The actual old IPA is not included. No old product archive or external binary is admitted into this build.

## Reviewed source differences

- `Architecture/NativeABIEpoch.json` defines the first new resilient lineage and explicitly excludes legacy binary admission. `IntegrationABIEpoch.current` is a separate, additive SDK API, not a change to provider `sdkMajor`, protocol identifiers or wire values.
- The SDK Apple-platform SwiftPM target emits resilient interfaces; `DerPlayNativeBoundary` Xcode generation (including Absent) and the separately staged Apple provider boundary use library evolution. CarWithin already used it. Linux package builds retain their existing non-resilient settings because Linux Foundation is not resilient; the explicit host SDK compatibility experiment still compiles both revisions with evolution.
- The old iPhoneOS trial now builds the committed production settings, without patching an isolated manifest. Direct warnings-as-errors SDK compilation and three API/ABI descriptor generation remain. Final full/quick delivery audits the actual production compiler invocations, verified public interfaces (including SwiftPM intermediates), ABI descriptors, evolution warnings and imported enum forward-compatibility warnings before IPA packaging.
- `App/CarPlayControls.swift` adds unknown-case presentation fallbacks only. `App/NativeReceiver.swift` drops unsupported future SDK codec values instead of assuming H.264/HEVC. `App/H264Surface.swift` rejects a future native codec with the existing malformed-protocol error. Known control mappings, JPEG rejection, H.264 and HEVC format creation are unchanged. No new product behavior or protocol is introduced.
- `App/Info.plist` and the regenerated source-linked project change only App/Widget build numbering from 142 to 143; version, signing identity and Release optimization are unchanged. Candidate generator ownership is unchanged. Review references retain the original upstream decisions and declarations; only the exact affected downstream bytes/line anchors are rebound. CarWithin provider/host-adapter bytes and source-unit locks are unchanged.
- Windows candidate tool is scoped to Build143 and retains existing protected fast-forward / exact-SHA behavior.

## Compatibility and gates

The host SDK compatibility experiment now requires **distinct source and binary hashes**, tests two independently compiled common-API clients against both resilient SDK builds, and separately exercises the new epoch accessor only with the new SDK. This is not proof that a client using a new API can run with the previous library. API/ABI digester and runtime must both pass.

The existing historical/current/rollback test now rebuilds the exact historical provider source in the new shared ABI context. Only the explicitly reviewed epoch policy, the two build entry points, SDK manifest and additive epoch API changes may differ; all other shared inputs must match. Old provider staging is redirected to the current SDK and boundary manifest. Current consumer, SDK and native owner remain unchanged during replacement. Legacy provider artifacts remain rejected by exact shared-context admission; the epoch policy and both native build entry points are bound into that identity; historical pre-epoch binaries must not be used with epoch 1. The actual Apple provider revision cycle has not been executed locally.

The four original native mode gates, product protections, source review, independent provider lifecycle, full dependency routing, and IPA binary/identity checks remain mandatory. The production ABI audit is an additional gate, not a bypass. Apple full CI on both runners, real iOS linkage/runtime, cross-toolchain compatibility, hardware and performance are still pending. No claim of zero production ABI warnings is made until the new build log proves it.

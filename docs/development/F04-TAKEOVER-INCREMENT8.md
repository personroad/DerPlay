# F04 Build146 Increment8 — Bluetooth route admission and diagnostics

## Baseline

- Parent project commit: Build146 Increment7 `c718cb131eb866bf9de3ffa644bac1b90e637b6c`.
- CarWithin integration revision: `derplay-f04-audio-route-checkpoint8`.
- Provider source-unit SHA256: `4c58cbea9d433fe9a482ffe213be4ce327c8d1e1fc9d1effe165d109a5196837`.
- Host adapter source-unit SHA256: `c7743ed3d224dfa47f68a1b5927d7388a71e9cac5d83207f27be5d795688dd5f`.

## Changes

1. In a compatible `playAndRecord` session, preserve the existing mode/options and add `allowBluetoothA2DP` so paired A2DP outputs remain eligible while duplex input is active.
2. Add HFP input admission only when the current projection activation actually requires microphone input. Use `allowBluetoothHFP` with Swift compiler 6.2+ and the legacy `allowBluetooth` spelling on older compilers (same option bit).
3. Reapply the category only when category, mode, or effective options differ. Do not add `defaultToSpeaker`, do not call `overrideOutputAudioPort`, and do not change the public NativeBoundary API.
4. Install route-change diagnostics for both native and browser-forwarding streams. Record the route-change reason, category, mode, option raw value, current input/output port types and channel counts, available input port types, and sample rate. Device names and UIDs are intentionally omitted.
5. Update the provider byte lock, integration revision, takeover guide, task ledger, and device acceptance checklist.

## Verification performed in this environment

- `Tools/verify_projection_audio_policy.py`: PASS, including new A2DP/HFP admission and route diagnostics assertions.
- `Tools/test_audio_session_dispatch.py`: PASS, including actual Swift interruption/resume/activation-ticket and 1,000 serialized shared-queue operations. Apple cross-module compile NOT RUN.
- `Tools/test_audio_capability_admission.py`: PASS, 64 combinations.
- `Tools/test_audio_policy_privacy.py`: PASS, 2,304 actual Swift decisions.
- `Tools/test_pip_audio_lease.py`: PASS.
- `Tools/test_browser_audio_receive.py`: PASS, exhaustive PCM16 samples across 12 rate/channel combinations and browser stream lifecycle checks.
- `Tools/test_handlebar_volume_context.py`: PASS.
- `Tools/test_projection_control_unknown_case.py`: PASS.
- `Tools/test_projection_configuration_wiring.py`: PASS.
- `Tools/test_carwithin_engine_revisions.py`: PASS.
- `Tools/test_native_link_portable.sh`: PASS on Linux; its Foundation/portable-boundary warnings are not Apple ABI evidence.
- `swiftc -parse` for the modified Swift sources: PASS.
- `Tools/carwithin_source_unit.py --verify-lock`: PASS.
- `Tools/test_audio.sh`: NOT RUN; requires macOS `afconvert`, `xcrun`, and Apple frameworks. `xcodebuild`/`xcrun` are unavailable in this Linux environment.

## Unresolved blockers

- iOS reports a `.carAudio` port type but does not provide a public property that reliably identifies whether it is this app's virtual CarPlay route or a physical CarPlay endpoint. Do not infer physical/virtual identity from the port type alone.
- The existing UFR150 VVL device record documents that forcing `.playAndRecord` plus speaker override causes media stream type 102 to be immediately torn down by iOS. This workaround must not be reintroduced as a claimed fix.
- The current conservative policy suppresses local replay while `.carAudio` is selected to prevent feedback. In the documented virtual route scenario this can leave the iPhone speaker silent. This system/route conflict remains unresolved and requires device evidence or a different supported audio transport.
- Apple Full, iPhone, Bluetooth A2DP/HFP, physical CarPlay, AirPlay, and motorcycle head-unit acceptance were not run here.

## Acceptance

Increment8 is a source-level candidate checkpoint, not a release candidate. Close C05 only after the user can select supported routes without the system reverting, and close C06 only after a controlled test proves audible output without a feedback loop on the target physical/virtual route matrix.

## T11 API review

`MPVolumeView.showsRouteButton` is deprecated; Apple directs route-button presentation to `AVRoutePickerView`. DerPlay already has a dedicated `AVRoutePickerView` for explicit route selection. The handlebar settings `MPVolumeView` is retained for the supported system-volume slider; removing it would remove the volume control, and replacing it with `AVRoutePickerView` is not equivalent. There is no supported API identified to hide only the MPVolumeView route button while retaining its volume slider. Do not inspect/manipulate private MPVolumeView subviews to silence the warning. T11 therefore remains partially open rather than claiming a false replacement.

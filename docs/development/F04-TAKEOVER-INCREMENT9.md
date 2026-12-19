# F04 Build146 Increment9 — HFP admission ownership cleanup

## Baseline

- Parent: Build146 Increment8 `c456b96d` (current source branch).
- Scope: shared iOS audio-session owner only; no public NativeBoundary/API or provider source-unit change.

## Change

Increment8 correctly added HFP input admission only when a projection activation requested microphone input. However, compatible `.playAndRecord` sessions retain their existing `categoryOptions`; an HFP option introduced by a prior microphone-enabled activation could therefore survive into a later microphone-free activation.

Increment9 tracks whether the projection audio-session owner itself introduced the HFP option. On a later microphone-free duplex activation it removes only that owned HFP bit, while preserving A2DP output admission, the existing category/mode, unrelated options, and any HFP option that was already present before this owner added one. The ownership state machine proposes changes separately from committing them; ownership is committed only after a successful category reconfiguration, so a failed `setCategory` cannot cause a later cleanup to remove an option added by another host feature. The SDK spelling remains `allowBluetoothHFP` on Swift 6.2+ and `allowBluetooth` on older compilers.

## Verification

- `python3 Tools/verify_projection_audio_policy.py`: PASS; compiles and exercises the actual Swift HFP ownership state machine, including failed-apply and pre-existing host-option cases, plus source assertions for A2DP preservation.
- `swiftc -parse App/ProjectionAudioSession.swift Engines/CarWithin/Source/CarPlayAudio.swift`: PASS.
- `python3 Tools/test_audio_session_dispatch.py`: PASS; actual Swift interruption/resume gate, activation-ticket cancellation, and 1,000 serialized shared-queue operations. Apple cross-module compile NOT RUN.
- `python3 Tools/test_audio_capability_admission.py`: PASS, 64 combinations.
- `python3 Tools/test_audio_policy_privacy.py`: PASS, 2,304 actual Swift decisions.
- `python3 Tools/test_pip_audio_lease.py`: PASS.
- `python3 Tools/test_browser_audio_receive.py`: PASS, exhaustive PCM16 samples over 12 rate/channel combinations plus stream lifecycle.
- `python3 Tools/test_handlebar_volume_context.py`: PASS.
- `python3 Tools/test_projection_control_unknown_case.py`: PASS.
- `python3 Tools/test_projection_configuration_wiring.py`: PASS.
- `python3 Tools/test_carwithin_engine_revisions.py`: PASS.
- `bash Tools/test_native_link_portable.sh`: PASS; Linux Foundation/library-evolution warnings are not Apple ABI evidence.
- `python3 Tools/carwithin_source_unit.py --verify-lock`: PASS; Provider and host-adapter source-unit hashes unchanged.

## Remaining blockers

- No Apple/Xcode build in this Linux environment; no iPhone, Bluetooth A2DP/HFP, physical CarPlay, AirPlay, or motorcycle head-unit run.
- `.carAudio` still cannot be reliably classified as virtual versus physical from the public port type alone. Local replay remains conservatively suppressed for `.carAudio` to prevent feedback; the documented virtual-route silence remains unresolved.
- This increment is a source-level fix and regression improvement, not proof of audible CarPlay output or a release candidate.

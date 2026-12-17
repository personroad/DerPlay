# Build138 candidate delivery

Baseline Build137 `8a5beb30a9211d5ff270e5b656baf2ce7c4b1de9`, CI 49960595764, completed success (owner supplied results.json and run.json). All candidate gates passed within their existing scope. No IPA was present in that archive. Stable local tracking ref remains Build132 `271a009c3b1828c60d187fb2a59f4ef8b19c8090`.

The new delivery job waits for all four existing candidate jobs, rebuilds the exact bundled Release iPhoneOS product using the existing binary gates, checks arm64 and iOS platform for App, Widget and embedded frameworks, and uses the existing unsigned IPA packager. Artifact includes checksum and exact run/commit/build identity. Windows menu 2 requires this artifact on successful runs and checks identity and checksum. No signing, installation or release is performed. Rebuild is deliberate to avoid transporting intermediate products across runners.

## Physical acceptance checklist (not executed)

Record device model, iOS, Build, commit, signing method, connection type, vehicle/instrument/BMS models and timestamps. Test stationary where possible; do not operate a phone while driving.

- Install using authorized signing; verify App/Widget identity, cold launch, foreground/background and restart.
- Connect CarPlay; verify video, audio, touch, orientation, resolution, disconnect/reconnect and error recovery.
- Verify actual instrument output, vehicle protocol data and BLE/BMS discovery, authentication, readouts and reconnect. Compare against known device readings.
- Repeat identical scenarios on Build132 and Build137 (or Build138 delivery candidate); record startup, connection, first frame, FPS, latency, CPU, memory, thermal state and battery usage, with device/OS and measurement method held constant. Record a sustained session and failures; do not infer improvement from source tests.
- Preserve logs, crash reports and measurements, redact credentials and personal data. Mark each case pass/fail/blocked with evidence. No physical test or performance result is claimed here.

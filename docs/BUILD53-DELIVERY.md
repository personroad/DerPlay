# DerPlay 0.0.1 Build53 — EasyConn portrait canvas fix

## Evidence and root cause

The user's Build52 log shows the PXC session itself succeeds: the dashboard is discovered at `192.168.1.245:10930`, the probe is accepted, control and data channels connect, `CLIENT_INFO` is received, and OpenCfMoto selects `CFDL16 / MotoPlay Landscape (modelId 66660742)`. The dashboard then sends `REQ_CONFIG_CAPTURE` for `1080×2340`; OpenCfMoto replies with the negotiated canvas `1072×2336`.

The DerPlay bridge immediately rejects that canvas with `亿连仪表协商尺寸超出 3840×2160 安全范围` and closes the session. The bug is the bridge's independent `height <= 2160` check: it incorrectly treats the landscape 4K height as a universal portrait limit. The negotiated canvas has about 2.5 million pixels and is within the existing total-pixel budget.

## Build53 change

- `OpenCfMotoPxcBridge.prepare(canvas:)` now delegates validation to `AutomotiveEasyConnAdapter.allowsOutput(width:height:)`, the same validator already used by the automotive EasyConn media path.
- Validation remains bounded: each edge must be 240–4096, dimensions must be even, and total pixels must not exceed `3840×2160`.
- The exact logged `1072×2336` canvas is now accepted. This removes the false rejection; it does not claim that the subsequent video frames or physical display have already been verified.
- No discovery, PXC handshake, profile selection, video encoder, touch, existing named vehicle profile, CarWithin core, R518, BMS or other output mode was changed.

## Validation performed

- `python3 Tools/test_derplay_easyconn_generic.py`: passed; includes the exact `1072×2336` canvas and a near-budget `4096×2024` canvas, while invalid edge/pixel-budget cases remain rejected.
- `python3 Tools/test_derplay_open_cfmoto_route.py`: passed; asserts the bridge uses the shared orientation-independent validator and no longer has the `240...2160` height guard.
- `swift test --package-path Vendor/OpenCfMotoKit --filter LinkEndToEndTests`: passed, 23 tests including the new `1080×2340` → `1072×2336` PXC rounding vector.
- `bash Tools/test_derplay_settings_fusion.sh`: passed, including the full settings/profile/media regression suite and version metadata test.
- `git diff --check`: passed.
- Apple Xcode/iOS build, IPA signing, iPhone installation and physical dashboard retest are not available in this environment and are not claimed.

## User retest

Deploy Build53, connect to the same dashboard Wi-Fi, leave the device IP blank for automatic discovery, and start the single `亿连` mode. The next expected log should progress past `prepare(canvas: 1072×2336)` without the previous size-limit failure. If it still fails, the next log should expose the next actual stage (media start/frame pull/encoding/touch) rather than repeating the same dimension rejection.

# DerPlay 0.0.1 Build50 candidate

## Base and scope

- Base: the supplied DerPlay 0.0.1 Build49 `develop` candidate.
- Build number: 49 → 50. Marketing version remains 0.0.1.
- Scope: integrate the vendored OpenCfMotoCore as the session engine for generic PXC, automatic-profile and explicit Legacy EasyConn presets, plus existing presets already routed through the Legacy variant.
- No broad architecture rewrite, no new UI mode, and no changes to CarWithin audio, the R518 shell, BMS, settings, or unrelated vehicle transports.

## Functional changes

1. Generic PXC, Auto and Legacy presets select `OpenCfMotoPxcBridge`; existing model-specific CarWithin protocols remain on their existing path.
2. Add Bonjour `_EasyConn._tcp` discovery with TXT `ip`/`port` handling and IPv4 endpoint resolution.
3. Use the selected Wi-Fi interface and current gateway where supported; retain same-subnet fallback and nearby-port probing. An explicitly entered target IP narrows discovery/probing to that host.
4. Delegate PXC session lifecycle, handshake, identity/RSA/HUID handling, health/retry, negotiated canvas, pull pacing, and H.264 delivery to OpenCfMotoCore.
5. Keep CarWithin `CfmotoOutput` as the CarPlay encoded-frame source/encoder owner; OpenCfMotoCore requests frames through `VideoFrameSource`.
6. Bridge dashboard touch contacts into the existing CarPlay HID path with stable pointer IDs, normalized canvas coordinates, stale-connection generation checks, and release on disconnect/stop.
7. Remove the duplicate `EasyConnLegacyBridge.swift` implementation now superseded by the OpenCfMoto bridge.

## Deliberately unchanged

- CarWithin remains the CarPlay receiver/session/audio/HID business core.
- Model-specific PXC variants continue using their existing CarWithin implementation unless already explicitly marked Legacy.
- Ford plain-text and Headlink automotive adapters are not routed through the PXC engine; there is no automatic authentication downgrade.
- No video encoder redesign, universal transcoding change, new audio route, or additional vehicle protocol family is included.

## Validation status

- OpenCfMoto Link-focused tests: 115 passed, 0 failed.
- EasyConn compatibility smoke: 11 assertions passed.
- Bridge type-check using the provided platform stubs: passed.
- Changed Swift files parser check: passed.
- Xcode project and app Info.plist syntax checks: passed.
- Full unfiltered OpenCfMoto test suite: did not finish within the 300-second execution window; no full-suite pass is claimed.
- Not run: Apple Xcode/iOS build, code signing, IPA generation, iPhone installation, real motorcycle dashboard discovery/handshake/video/touch acceptance. The macOS-only socket smoke also remains to be run on macOS.

**Status: source candidate, not a signed IPA and not a physically accepted release.**

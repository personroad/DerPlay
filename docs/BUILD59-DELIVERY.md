# DerPlay 0.0.1 Build59 — Bonjour authorization fix

## Diagnosis from the user's Build58 device log

Every attempted mode reached the shared native receiver startup path and then failed with:

```text
监听器失败：未能完成操作。（Network.NWError错误-65555 - NoAuth）
```

The Build58 source sets `NWListener.Service(type: "_airplay._tcp", ...)` in `App/NativeReceiver.swift`, but `App/Info.plist` declared only `_tds-carkit._tcp`, `_carplay-ctrl._tcp`, and `_EasyConn._tcp` under `NSBonjourServices`. The app already had `NSLocalNetworkUsageDescription`.

Apple's local-network privacy guidance requires apps that register or browse specific Bonjour service types to declare those service types in `NSBonjourServices`. The missing `_airplay._tcp` declaration is the concrete source/config mismatch corresponding to the observed `NoAuth` failure. The user must also allow DerPlay in iOS Settings → Privacy & Security → Local Network; a denied user permission can independently cause Bonjour authorization failures.

## Changes

- Add `_airplay._tcp` to `NSBonjourServices`.
- Keep all previously declared service types and `NSLocalNetworkUsageDescription`.
- Improve the shared listener failure message for `NoAuth`, directing the user to both the service declaration and Local Network permission.
- Add `Tools/test_bonjour_privacy_configuration.py`, which scans app Swift sources and verifies every explicit Bonjour service type appears in `NSBonjourServices`.
- Run the new check in both the iOS build workflow and Swift checks; make it a required regression outcome in iOS CI.
- Increment app and widget build metadata to Build59.

## Scope preserved

No CarPlay iAP2/MFi, RTSP, H.264, CarLife, EasyConn/PXC/OpenCfMoto, HID/touch, AirPlay HLS, browser streaming, vehicle profile, or screen-mirroring code is intentionally changed by this fix.

## Validation boundary

Source/plist regression checks and Swift syntax parsing are performed locally. This environment does not provide Apple's Xcode/iOS SDK or the user's iPhone, so it cannot prove a successful Xcode build, IPA installation, Local Network permission prompt, or live CarPlay session. Those must be checked on GitHub Actions and the device.

## Device verification

1. Install the exact Build59 IPA.
2. On iPhone, open Settings → Privacy & Security → Local Network and ensure DerPlay is enabled. If iOS shows the permission prompt on first use, choose Allow.
3. Start each mode and verify the `NoAuth` listener failure is gone.
4. Confirm the RTSP listener stays ready, iAP2 is connected, and the phone proceeds beyond the accessory endpoint stage.
5. Test browser, generic CarPlay, CarLife, and each configured vehicle protocol separately.

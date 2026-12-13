# DerPlay OpenCfMoto PXC integration (0.0.1 Build50 candidate)

## Scope

Build50 makes the vendored OpenCfMotoCore the shared PXC session engine for the generic
PXC, automatic-profile and explicit Legacy presets, plus existing presets already routed through
`OpenCfMotoPxcBridge`. CarWithin's model-specific instrument protocols remain separate; Ford
plain-text and Headlink automotive adapters are not treated as PXC handshakes.

## Runtime path

1. `MotorcycleProfile.pxcProfile` selects `usesOpenCfMotoCore` for generic PXC presets.
2. `PxcConnection` constructs `OpenCfMotoPxcBridge` and delegates start, health, media size,
   pull pacing, H.264 delivery and close to OpenCfMotoCore.
3. `OpenCfMotoPxcBridge` provides a selected-interface `POSIXNetworkProvider`, same-subnet
   peer policy, optional explicit-host restriction, OpenCfMoto Bonjour discovery, and the
   current Wi-Fi gateway where `NWPath.gateways` is available (iOS 17+).
4. `CfmotoOutput` remains the CarPlay encoder/frame source. OpenCfMoto's `VideoFrameSource`
   pulls those encoded frames according to the instrument's media requests.
5. OpenCfMoto `DashTouch` contacts are tracked by pointer ID, normalized against the negotiated
   canvas, and passed to the existing CarPlay HID touch slots. Disconnect and media stop emit an
   empty contact snapshot to release all held touches.

## Discovery and safety boundary

- Bonjour service: `_EasyConn._tcp`, using TXT `ip`/`port` when valid and IPv4 service resolution
  otherwise. TXT `packagename`, `packageName` and `package` are accepted for diagnostics.
- Discovery and outbound probes are restricted to the selected Wi-Fi subnet. If the user supplies
  an explicit target IP, the policy narrows to that IP only.
- The OpenCfMoto engine retains its gateway, subnet fallback, known-dash candidates and
  `10915...10935` nearby-port scan. DerPlay no longer rewrites every requested port to one fixed
  port or suppresses the Bonjour discovery object.
- No automatic downgrade to Ford plain-text mode is performed. PXC identity / RSA / HUID and
  serial-check behavior remain owned by OpenCfMotoCore and the selected bike profile.
- Automatic profile selection is allowed to advertise the selected profile's touch capability;
  the old unconditional `forceNonTouch` setting is removed because touch now has a CarPlay HID path.

## Preset policy

| Preset | OpenCfMoto profile selection | Output policy |
|---|---|---|
| Generic PXC | CLIENT_INFO automatic selection | Negotiated canvas, adaptive generic bitrate/FPS |
| Generic Legacy | Explicit `.legacy` profile | 30 FPS / 6 Mbps, first-frame gate |
| Generic Auto | CLIENT_INFO automatic selection | 30 FPS / 6 Mbps, first-frame gate |
| Existing 552X Legacy | Explicit `.legacy` profile | Existing 30 FPS / 6 Mbps behavior |
| Model-specific CarWithin presets | Existing model-specific engine | Unchanged by this integration |

## Validation

Run:

```bash
swift test --package-path Vendor/OpenCfMotoKit --filter 'Link.*Tests'
```

The work branch also adds `Tools/EasyConnCompatibilitySmoke.swift` for the same-subnet/manual-host
policy and normalized single-/multi-touch state. `Tools/test_easyconn_bridge.sh` is a macOS-only
end-to-end socket smoke for the bridge and must be run on a Mac with Xcode/Swift and Security.

Checks run for this Build50 package on Linux:

- OpenCfMoto Link-focused test suite: 115 passed, 0 failed.
- EasyConn compatibility smoke: 11 assertions passed.
- OpenCfMoto bridge type-check against the supplied platform stubs: passed.
- Swift parser pass for all changed app Swift files: passed.
- Xcode project and app Info.plist syntax checks: passed.
- A full unfiltered package test run did not finish within the 300-second execution window; no full-suite pass is claimed.

Not validated in this environment: Apple Xcode/iOS SDK build, Network.framework runtime behavior on iOS, code signing,
physical iPhone installation, Bonjour discovery on the actual bike Wi-Fi, real dashboard PXC handshake,
H.264 display and touch return. The macOS-only socket end-to-end smoke was not run on Linux. These remain release blockers.

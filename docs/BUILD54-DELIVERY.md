# DerPlay 0.0.1 Build54 — OpenCfMoto display geometry and touch alignment

## User's real-device result on Build53

The user compiled and tested Build53 on an iPhone and the dashboard now receives video. The remaining problems are display orientation/aspect and touch coordinates. The user separately confirmed that OpenCfMoto works on the same dashboard with normal output and touch.

The PXC discovery, probe, control handshake, CLIENT_INFO, profile selection, media channel, frame pull and H.264 output are therefore not the current repair target. Keep the existing vendored OpenCfMoto PXC engine; do not create another EasyConn implementation.

## Build54 changes

- Follow OpenCfMoto's `DashMemory` design: store the actual negotiated PXC canvas per Wi-Fi SSID. The generic EasyConn source-canvas setting now defaults to **Auto-match last dashboard canvas**; after the first successful Build54 PXC session, stop and start projection once so the next CarPlay session begins with the learned width, height and orientation.
- The first session without a saved canvas still falls back to 800×480. A manually selected fixed canvas remains respected; select Auto-match if a previous manual choice is stored.
- Follow the upstream centered aspect-fit geometry for touch: map each normalized PXC contact back through the actual video source viewport before forwarding it to the existing CarPlay HID route. Touches in letterbox/pillarbox bars are discarded.
- Preserve OpenCfMoto PXC discovery, handshake, identity/HUID, SN validation, heartbeat, touch-frame parser and `GhostTouchFilter`. No change to the PXC wire protocol or H.264 media negotiation.
- Keep all named CarWithin vehicle profiles and other output modes unchanged.

## Why this is not a direct copy of `MirrorFrameSource`

OpenCfMoto's `MirrorFrameSource` handles ReplayKit screen-capture orientation metadata. DerPlay's source is the CarPlay H.264 display stream, which has a separately configured virtual display size and does not carry the same ReplayKit orientation metadata. Therefore Build54 uses the upstream learned-canvas approach to make CarPlay itself render at the dashboard's learned orientation, and uses the same centered-fit geometry for inverse touch mapping. It does not blindly apply ReplayKit's image-orientation transform to CarPlay frames.

## Validation

- `Tools/test_derplay_automotive_media.py`: passed; H.264 relay/fallback and pixel-hash checks.
- `Tools/test_derplay_automotive_tcp.py`: passed; 16 local TCP protocol scenarios.
- `Tools/test_derplay_build_version.py`: passed for 0.0.1 Build54.
- `Tools/test_derplay_easyconn_generic.py`: passed; 353 pure media/parser checks, seven canvas choices, learned 1072×2336 canvas memory, and portrait touch viewport mapping/black-bar rejection.
- `Tools/test_derplay_interconnect_brands.py`: passed; 65 built-in modes and 60 grouped choices.
- `Tools/test_derplay_open_cfmoto_route.py`: passed; single generic EasyConn route remains on OpenCfMoto PXC.
- `swift test --package-path Vendor/OpenCfMotoKit --skip-build`: 145 tests passed.
- `swiftc -frontend -parse` on all six modified Swift files: passed.
- `plutil -lint` on the Xcode project and app Info.plist: passed.
- `git diff --check`: passed.

## Not verified

This environment does not have Apple's iOS SDK/Xcode, so no Xcode device build, signing, IPA, or Build54 installation is claimed. The user must test the Build54 package on the same dashboard. Because the canvas is learned at connection time, the first Build54 session learns it and the next start uses it; test after a stop/start cycle.

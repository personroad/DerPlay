#!/usr/bin/env python3
"""Source-contract test for the active unified EasyConn route.
This verifies routing and configuration only; it does not claim a physical dash connection.
"""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App"
profile = (APP / "MotorcycleProfile.swift").read_text()
receiver = (APP / "NativeReceiver.swift").read_text()
output = (APP / "CfmotoOutput.swift").read_text()
controller = (APP / "ReceiverViewController.swift").read_text()
bridge = (APP / "OpenCfMotoPxcBridge.swift").read_text()
discovery = (APP / "OpenCfMotoDashDiscovery.swift").read_text()
plist = (APP / "Info.plist").read_text()

pxc_start = profile.index("var pxcProfile: CfmotoProfile")
pxc_facade = profile[pxc_start:]
assert "if let definition = derPlayDefinition" in pxc_facade
assert "policy.automaticBikeProfile" in pxc_facade
assert "policy.usesOpenCfMotoCore" in pxc_facade
catalog = (ROOT / "Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/DerPlayVehicleProfileCatalog.swift").read_text()
assert "id: .automotiveEasyConn" in catalog
assert "negotiatedFPSLimit: 30, automaticBikeProfile: true" in catalog
assert "bitrate: 3_000_000" in catalog and "bitrate: 6_000_000" in catalog
assert "automotiveAdapter" not in pxc_facade[:1200]

assert "profile == .easyConnGeneric || profile.isAutomotiveEasyConn" in receiver
assert "profile.automotiveAdapter =" not in receiver
assert "usesOpenCfMotoCore: profile.usesOpenCfMotoCore" in output
assert "if profile.usesOpenCfMotoCore { publishAutomotiveState(.negotiated) }" in output
assert "publishAutomotiveState(.transmitting)" in output
assert "profile.usesOpenCfMotoCore && profile.automotiveAdapter == nil" in output

search_start = controller.index("private func discoverGenericEasyConn()")
search_end = controller.index("private func scanInstrumentQR", search_start)
search = controller[search_start:search_end]
assert "OpenCfMotoDashDiscovery.findEndpoint" in search
assert "findFordCandidates" not in search
assert "Ford 参考配置" not in controller
assert "automotiveHandshakeMenu" not in controller
assert "automotiveFord" not in controller
assert "FordInvitation" not in (APP / "EasyConnDiscovery.swift").read_text()

assert "LinkConfiguration(profileOverride: Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile)" in bridge
assert "automatic ? nil : (advanced ? .nkAdvanced : .legacy)" in bridge
assert "OpenCfMotoDashDiscovery(localIP: localIP, expectedHost: targetIP)" in bridge
assert "Bonjour + 网关探测 + 同网段备用端口扫描" in bridge
assert "AutomotiveEasyConnAdapter.allowsOutput(width: next.width, height: next.height)" in bridge
assert "240...2160" not in bridge
assert "case .touch(let touch)" in bridge and "touchState.update(touch, canvas: canvas)" in bridge
assert "EasyConnGenericCanvasMemory.save" in bridge and "learnedCanvas.width" in bridge
assert "ssid: configuration.ssid" in receiver
assert "handleOpenCfMotoTouches" in output and "onEasyConnTouches" in output
assert "AutomotiveEasyConnAdapter.normalizedTouch" in output
assert "sourceWidth: source.width" in output and "sourceHeight: source.height" in output
assert "resolvedDimensions(ssid: ssidField.text)" in controller
assert "return .autoMatch" in controller
canvas_source = (ROOT / "Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift").read_text()
assert "return (requested.0 & ~15, requested.1 & ~15)" in canvas_source
assert "PXC 对齐" in canvas_source
generic_canvas_source = (ROOT / "Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift").read_text()
assert "public enum EasyConnGenericCanvas" in generic_canvas_source
assert "public enum EasyConnGenericCanvasMemory" in generic_canvas_source
assert "_EasyConn._tcp" in discovery
assert "_EasyConn._tcp" in plist

# Existing named models remain on their prior CarWithin PXC profiles.
for model in ["benelli552X2024Test2", "benelli552X2025", "benelli552X2026"]:
    assert f".{model}" in profile
print("PASS: single EasyConn entry routes through OpenCfMoto auto-profile PXC; named vehicle profiles remain untouched")

# The four named MotoPlay modes reuse the original bridge without introducing
# another engine or enabling unverified dashboard touch. Only real negotiated
# geometry (not the initial fallback) can update model/SSID-specific settings.
assert "profile.motoplayInitialCanvas != nil ?" in receiver
assert "guard let self, self.generation == generation else { return }" in receiver[receiver.index("let onNegotiatedCanvas:"):receiver.index("self.motorcyclePXC.start", receiver.index("let onNegotiatedCanvas:"))]
assert "profile.rememberMotoplayCanvas(width: size.width, height: size.height, ssid: configuration.ssid)" in receiver
assert "onEasyConnTouches: profile.motoplayInitialCanvas == nil ? easyConnTouchBridge : nil" in receiver
assert "if let negotiated { onNegotiatedCanvas?(negotiated) }" in output
assert "remembersGenericCanvas: onNegotiatedCanvas == nil" in output
assert "usesAdvancedEasyConnProfile: profile.usesAdvancedEasyConnProfile" in output
assert "if let learnedCanvas, remembersGenericCanvas" in bridge
assert "let learned = profile.motoplaySourceCanvas(ssid: ssidField.text ?? \"\")" in controller
assert "instrument: motoplaySettingsKey" in controller
coordinator = (APP / "DerPlay/Coordinators/DerPlaySettingsCoordinator.swift").read_text()
assert ".save(output: scope)" not in coordinator
assert "save(output: snapshot.output, instrument: snapshot.instrument)" in coordinator
assert "conn.hasWrittenLegacyVideo" in output and "reportVideoSubmitted()" in output
print("PASS: MotoPlay named bridge, scoped settings, current-generation canvas memory, and actual TCP write status wiring (source only)")

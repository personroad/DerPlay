#!/usr/bin/env python3
"""Source-contract test for the active unified EasyConn route.
This verifies routing and configuration only; it does not claim a physical dash connection.
"""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App"
profile = (APP / "VehicleProfiles/MotorcycleProfile.swift").read_text()
receiver = (APP / "Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
output = (APP / "Protocols/EasyConn/EasyConnVideoOutput.swift").read_text()
controller = (APP / "DerPlay/UI/ReceiverViewController.swift").read_text()
bridge = (APP / "Protocols/EasyConn/EasyConnPxcBridge.swift").read_text()
discovery = (APP / "Protocols/EasyConn/EasyConnDiscoveryTransport.swift").read_text()
plist = (APP / "Info.plist").read_text()

pxc_start = profile.index("var pxcProfile: CfmotoProfile")
pxc_facade = profile[pxc_start:]
assert "if let definition = derPlayDefinition" in pxc_facade
assert "policy.automaticBikeProfile" in pxc_facade
assert "policy.usesEasyConnCore" in pxc_facade
catalog = (ROOT / "Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/DerPlayVehicleProfileCatalog.swift").read_text()
assert "id: .automotiveEasyConn" in catalog
assert "negotiatedFPSLimit: 30, automaticBikeProfile: true" in catalog
assert "bitrate: 3_000_000" in catalog and "bitrate: 6_000_000" in catalog
assert "automotiveAdapter" not in pxc_facade[:1200]

assert "profile.usesGenericEasyConnMedia" in receiver
assert "profile.automotiveAdapter =" not in receiver
assert "usesEasyConnCore: profile.usesEasyConnCore" in output
assert "if profile.usesEasyConnCore { publishAutomotiveState(.negotiated) }" in output
assert "publishAutomotiveState(.transmitting)" in output
assert "profile.usesEasyConnCore && profile.automotiveAdapter == nil" in output

search_start = controller.index("private func discoverGenericEasyConn()")
search_end = controller.index("private func scanInstrumentQR", search_start)
search = controller[search_start:search_end]
assert "EasyConnDashDiscovery(localIP: local" in search
assert "await discovery.discover(timeout: 9)" in search
assert "endpoints.map" in search
assert "findFordCandidates" not in search
assert "Ford 参考配置" not in controller
assert "automotiveHandshakeMenu" not in controller
assert "automotiveFord" not in controller
assert "FordInvitation" not in (APP / "Protocols/EasyConn/EasyConnDiscovery.swift").read_text()

assert "LinkConfiguration(profileOverride: Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile)" in bridge
assert "automatic ? nil : (advanced ? .nkAdvanced : .legacy)" in bridge
assert "EasyConnBonjourDiscovery(localIP: localIP, expectedHost: targetIP)" in bridge
auto_discovery = discovery[discovery.index("final class EasyConnDashDiscovery:"):discovery.index("private final class BonjourBrowseSession:")]
assert "EasyConnDashDiscovery(localIP: localIP, expectedHost: targetIP.isEmpty ? nil : targetIP)" in bridge
assert "collectionGrace: 0.25" in auto_discovery
assert auto_discovery.index("await browser.discover") < auto_discovery.index("await discoverWithNetService")
assert "EasyConnDiscovery.findAll" in auto_discovery
assert "policy.allows($0.address)" in auto_discovery
assert "found.contains(where: { $0.host == endpoint.host && $0.port == endpoint.port })" in discovery
assert "resolving.isEmpty" in discovery and "endCollectionWindow()" in discovery
assert "Bonjour + 网关探测 + 同网段备用端口扫描" in bridge
assert "AutomotiveEasyConnAdapter.allowsOutput(width: next.width, height: next.height)" in bridge
assert "240...2160" not in bridge
assert "case .touch(let touch)" in bridge and "touchState.update(touch, canvas: canvas, strictBounds: rawGenericCanvas)" in bridge
assert "EasyConnGenericCanvasMemory.save" in bridge and "learnedCanvas.width" in bridge
assert "ssid: configuration.ssid" in receiver
assert "handleOpenCfMotoTouches" in output and "onEasyConnTouches" in output
assert "CIContext(mtlDevice: device" in output
touch = output[output.index("private func enqueueOpenCfMotoTouches("):output.index("// Runs on the output queue, sharing")]
assert "easyConnInputQueue.async" in touch and "self.isCurrentConnection(attempt)" in touch
assert "latest" not in touch and "genericPxcRelay" not in touch
pxc_session = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift").read_text()
assert "for endpoint in found" in pxc_session
assert 'identifier == "tocfree" || identifier.hasPrefix("tocfree.")' in pxc_session
assert "touchFilter.handle(touch, stitchRelease: !consumerTouch)" in pxc_session
assert "options.preferDiscoveredEndpoint = true" in bridge
assert "lastAcceptedEndpoint" in pxc_session and "? 0.75 : 0" in pxc_session
assert "firstUnansweredPullAt = now" in pxc_session
assert "mediaRevision == revision" in bridge and "requests.removeAll { $0 == pull }" in bridge
assert "startupPictureDeadline = ProcessInfo.processInfo.systemUptime + 15" in bridge
assert "return (startupPicture, first)" in bridge and "servedLivePicture = true" in bridge
assert "if automaticProfile { condition.wait() }" in bridge
assert "if testPattern && profile.usesEasyConnCore" in output
assert "CTLineDraw(line, context)" in output and "openCfMotoRevision: revision" in output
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
# Build279 already delegates save to the current-scope controller closure.
# Assert the real ownership guard and both immediate/deferred save targets instead.
assert "guard isCurrent(snapshot), let settings" in coordinator
area_save = controller[controller.index('    fileprivate func viewAreaPage()'):controller.index('    fileprivate func screensPage()')]
assert "snapshot.accepts(current: self.currentAreaEditSnapshot(), editable: self.canEditNextConnectionSettings)" in area_save
assert "let output = self.outputMode.rawValue, instrument = self.motoplaySettingsKey" in area_save
assert "$0.save(output: output, instrument: instrument)" in area_save
assert "settings.save(output: output, instrument: instrument)" in area_save
assert "conn.hasWrittenLegacyVideo" in output and "reportVideoSubmitted()" in output
print("PASS: MotoPlay named bridge, scoped settings, current-generation canvas memory, and actual TCP write status wiring (source only)")

# Recovery35: only the two already explicit generic routes opt out of the
# upstream instrument's steady-frame watchdog; no user setting involved.
assert "var usesGenericEasyConnMedia: Bool { self == .easyConnGeneric || self == .automotiveEasyConn }" in profile
assert "profile.usesGenericEasyConnMedia ? { [weak self] format" in receiver
assert "rawGenericCanvas: onGenericNegotiation != nil" in output
assert "if rawGenericCanvas {\n            options.reconnectOnMissingStreamingFrames = false" in bridge
assert "if options.reconnectOnMissingStreamingFrames, state == .streaming," in pxc_session
assert "if state == .awaitingMedia, mediaActive, let since = firstUnansweredPullAt" in pxc_session
print("PASS: generic native frame-idle recovery isolated from named instruments (source wiring)")

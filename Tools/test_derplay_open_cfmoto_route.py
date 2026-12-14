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
start = profile.index("if isAutomotiveEasyConn {", pxc_start)
end = profile.index("if self == .easyConnGeneric {", start)
automotive = profile[start:end]
assert "usesOpenCfMotoCore: true" in automotive
assert "automaticBikeProfile: true" in automotive
assert "discoversEasyConn: true" in automotive
assert "automotiveAdapter" not in automotive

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

assert "LinkConfiguration(profileOverride: automaticProfile ? nil : .legacy" in bridge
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
assert "_EasyConn._tcp" in discovery
assert "_EasyConn._tcp" in plist

# Existing named models remain on their prior CarWithin PXC profiles.
for model in ["benelli552X2024Test2", "benelli552X2025", "benelli552X2026"]:
    assert f".{model}" in profile
print("PASS: single EasyConn entry routes through OpenCfMoto auto-profile PXC; named vehicle profiles remain untouched")

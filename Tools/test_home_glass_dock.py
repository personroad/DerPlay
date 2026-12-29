#!/usr/bin/env python3
"""Source wiring and size model only; actual native glass needs Apple UI testing."""
from pathlib import Path
import json
root = Path(__file__).resolve().parents[1]
view = (root/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
vc = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
shell = (root/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
dock = view.split('struct DerPlayHomeSettingsDock: View',1)[1].split('struct DerPlayGlassDashboard: View',1)[0]
status = view.split('struct DerPlayGlassDashboard: View',1)[1].split('// A bar item',1)[0]
assert dock.count('.glassEffect(') == 1 and '.glassEffect(.regular.interactive(), in: .capsule)' in dock
assert 'if #available(iOS 26.0, macCatalyst 26.0, *)' in dock and '#if compiler(>=6.2)' in dock
assert 'if reduceTransparency' in dock and '.regularMaterial' in dock and '.secondarySystemBackground' in dock
assert 'HStack(spacing: 0)' in dock and 'VStack(spacing: 4)' in dock
assert dock.index('Image(systemName: symbol)') < dock.index('Text(title)')
assert 'entry(CWL("连接"), symbol: "car.fill"' in dock and 'entry(CWL("设置"), symbol: "gearshape.fill"' in dock
assert 'minHeight: 56' in dock and 'minHeight: 64, maxHeight: 64' in dock
assert 'Button(action: action)' in dock and '.accessibilityValue(Text(state.mode))' in dock
assert all(x not in dock for x in ('strokeBorder', '.shadow(', 'LinearGradient', 'Divider()', 'selectedIndex'))
assert all(x not in status for x in ('glassEffect', 'Material', 'RoundedRectangle', 'menuRow', 'Divider()'))
assert 'Text(state.mode)' in status and 'state.statusLines.enumerated()' in status
assert 'copyBrowserAddress(address)' in status and 'importCertificate' in status
assert 'rowsSize: proxy.size' in status and '.clipped()' in status
assert 'homeContainer.addSubview(settingsDock)' in vc
assert vc.index('homeContainer.addSubview(settingsDock)') < vc.index('installConnectionLayer(in: homeContainer')
assert 'settingsDockHost.didMove(toParent: self)' in vc
assert 'connection: { [weak self] in self?.openConnectionLayer() }' in vc
assert 'settings: { [weak self] in self?.revealSettings() }' in vc
for x in ('playbackHomeSlot.widthAnchor.constraint(equalToConstant: 260)', 'settingsDock.widthAnchor.constraint(equalToConstant: 180)', 'playbackHomeSlot.heightAnchor.constraint(equalToConstant: 56)', 'settingsDock.heightAnchor.constraint(equalToConstant: 64)', 'playbackHomeSlot.bottomAnchor.constraint(equalTo: settingsDock.topAnchor, constant: -18)', 'settingsDock.bottomAnchor.constraint(equalTo: homeSafeAreaGuide.bottomAnchor, constant: -8)', 'settingsDock.widthAnchor.constraint(lessThanOrEqualTo: playbackHomeSlot.widthAnchor, constant: -24)', 'stack.setCustomSpacing(20, after: previewRow)', 'available = scroll.bounds.height - dashboardHeight - 16 - 32 - 20'):
    assert x in vc, x
assert 'connectionOnly ? CWL("连接设置") : CWL("设置")' in vc
assert 'max(96, dashboardHost?.baseHeight ?? 0)' in shell
assert 'UIColor.systemGreen' in view and 'UIColor.systemRed' in view
assert 'owner.addChild(host)' in shell.split('func makeHomeSettingsDock(',1)[1].split('func updateVehicleCard',1)[0]
strings=json.loads((root/'App/Localization/Localizable.xcstrings').read_text())['strings']
for key in ('连接','设置'):
    for lang in ('en','zh-Hans'):
        assert strings[key]['localizations'][lang]['stringUnit']['value']
# Layout model in safe-area points (not a claim of actual Auto Layout execution).
for width in (240, 280, 320, 375, 393, 430, 600, 720, 1024):
    p=min(260,width-32); d=min(180,p-24)
    assert p>d and (d-8)/2>=44 and 56>=44
print('PASS: single native interactive glass capsule, two actions, no status card, preserved callbacks/localization, nine safe-width models (static/model only)')

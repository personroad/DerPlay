#!/usr/bin/env python3
"""Static wiring and layout model for the adaptive deep-red Liquid Glass home."""
from pathlib import Path
import json

root = Path(__file__).resolve().parents[1]
view = (root / 'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
vc = (root / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
shell = (root / 'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
dock = view.split('struct DerPlayHomeSettingsDock: View', 1)[1].split('struct DerPlayGlassDashboard: View', 1)[0]
status = view.split('struct DerPlayGlassDashboard: View', 1)[1].split('// A bar item', 1)[0]
playback = view.split('final class ConnectionControlLayer:', 1)[1].split('final class DerPlayPreviewMark', 1)[0]
backdrop = view.split('struct DerPlayGlassBackdrop: View', 1)[1].split('@MainActor final class DerPlayGlassDashboardState', 1)[0]

# Bottom dock: one un-tinted native capsule with two independent actions.
assert dock.count('.glassEffect(') == 1
assert '.glassEffect(.regular.interactive(), in: .capsule)' in dock
assert 'if #available(iOS 26.0, macCatalyst 26.0, *)' in dock and '#if compiler(>=6.2)' in dock
assert 'if reduceTransparency' in dock and '.regularMaterial' in dock and '.secondarySystemBackground' in dock
assert 'HStack(spacing: 0)' in dock and 'VStack(spacing: 4)' in dock
assert dock.index('Image(systemName: symbol)') < dock.index('Text(title)')
assert 'entry(CWL("连接"), symbol: "car.fill"' in dock and 'entry(CWL("设置"), symbol: "gearshape.fill"' in dock
assert 'minHeight: 56' in dock and 'minHeight: 64, maxHeight: 64' in dock
assert 'Button(action: action)' in dock and '.accessibilityValue(Text(state.mode))' in dock
assert 'dockForeground' in dock and '.white' in dock
assert all(x not in dock for x in ('strokeBorder', '.shadow(', 'LinearGradient', 'Divider()', 'selectedIndex'))

# Status is plain left-aligned text, with existing certificate and browser actions.
assert all(x not in status for x in ('glassEffect', 'Material', 'RoundedRectangle', 'menuRow', 'Divider()'))
assert 'Text(state.mode)' in status and 'state.statusLines.enumerated()' in status
assert 'copyBrowserAddress(address)' in status and 'importCertificate' in status
assert 'rowsSize: proxy.size' in status and '.clipped()' in status
assert '.foregroundStyle(.white)' in status and '.white.opacity(0.88)' in status

# Deep-red gradient is consistent between SwiftUI and the window fallback.
assert 'Color(red: 0.49, green: 0.14, blue: 0.14)' in backdrop
assert 'Color(red: 0.58, green: 0.24, blue: 0.23)' in backdrop
assert 'UIColor(red: 0.50, green: 0.14, blue: 0.14, alpha: 1)' in view
assert 'UIColor(red: 0.58, green: 0.24, blue: 0.23, alpha: 1)' in view
assert 'derPlayTitle.textColor = .white' in shell

# Playback is an icon-only 76pt native tinted glass circle; no visible title label.
assert 'startButton.configuration?.title = nil' in vc
assert 'startButton.configuration?.image = nil' in vc
assert 'startButton.configuration?.contentInsets = .zero' in vc
assert 'playbackHomeSlot.widthAnchor.constraint(equalToConstant: 260)' in vc
assert 'playbackHomeSlot.heightAnchor.constraint(equalToConstant: 56)' in vc
assert 'private let playbackTitle' not in view and 'playbackTitle' not in playback
assert 'pointSize: 36' in playback and 'let iconSize = 36 - 12 * p' in playback
assert 'button.accessibilityLabel = active ? CWL("停止 CarPlay") : CWL("启动 CarPlay")' in playback
assert 'DerPlayGlassPalette.usesNativeButtonGlass ? .clear : color' in playback
assert 'UIColor.systemGreen' in view and 'UIColor.systemRed' in view

# Three equal flexible gaps; scroll viewport is bounded by title and the fixed button.
assert 'let topPreviewGap = UIView()' in vc
assert 'let previewStatusGap = UIView()' in vc
assert 'let statusPlaybackGap = UIView()' in vc
assert 'topPreviewGap.heightAnchor.constraint(equalTo: previewStatusGap.heightAnchor)' in vc
assert 'previewStatusGap.heightAnchor.constraint(equalTo: statusPlaybackGap.heightAnchor)' in vc
assert 'gap.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.homeFlexibleGapMinimum)' in vc
assert 'scroll.bottomAnchor.constraint(equalTo: playbackHomeSlot.topAnchor)' in vc
assert 'stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor)' in vc
assert 'stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor)' in vc
assert 'stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)' in vc
assert 'stack.spacing = 0' in vc and 'stack.setCustomSpacing(' not in vc
assert 'homeFlexibleGapMinimum: CGFloat = 12' in vc
assert 'available = max(0, scroll.bounds.height - dashboardHeight - vehicleHeight - Self.homeFlexibleGapMinimum * 3)' in vc
assert 'vehicleCard.systemLayoutSizeFitting' in vc
assert 'dashboardLayoutHeight' in shell and 'homePreviewWidthConstraint' in vc
assert 'let fittedWidth = min(width, max(120, maximumHeight / max(0.001, presentation.rowAspect)))' in vc
assert 'homePreviewWidthConstraint?.constant = presentation.rowWidth' in vc
assert 'homeColumnWidth' in vc and 'previewWidth' in vc
# Build025 Hotfix1: parsing alone misses use-before-declaration diagnostics.
# Keep the width constraint declaration ahead of the preview's first use.
column_declaration = 'let homeColumnWidth = stack.widthAnchor.constraint(equalToConstant: min(max(0, view.bounds.width - 32), 720))'
preview_declaration = 'let previewWidth = previewRow.widthAnchor.constraint(equalToConstant: homeColumnWidth.constant)'
assert vc.count(column_declaration) == vc.count(preview_declaration) == 1
assert vc.index(column_declaration) < vc.index(preview_declaration), 'homeColumnWidth must be declared before previewWidth'
assert vc.index(preview_declaration) < vc.index('homeDashboardWidthConstraint = homeColumnWidth')
assert 'settingsDock.bottomAnchor.constraint(equalTo: homeSafeAreaGuide.bottomAnchor, constant: -8)' in vc
assert 'playbackHomeSlot.bottomAnchor.constraint(equalTo: settingsDock.topAnchor, constant: -18)' in vc
assert 'settingsDock.widthAnchor.constraint(equalToConstant: 180)' in vc
assert 'settingsDock.heightAnchor.constraint(equalToConstant: 64)' in vc
assert 'settingsDock.widthAnchor.constraint(lessThanOrEqualTo: playbackHomeSlot.widthAnchor, constant: -24)' in vc

# Preserve the existing connection/settings callbacks, localization and sheet ownership.
assert 'homeContainer.addSubview(settingsDock)' in vc
assert vc.index('homeContainer.addSubview(settingsDock)') < vc.index('installConnectionLayer(in: homeContainer')
assert 'settingsDockHost.didMove(toParent: self)' in vc
assert 'connection: { [weak self] in self?.openConnectionLayer() }' in vc
assert 'settings: { [weak self] in self?.revealSettings() }' in vc
assert 'connectionOnly ? CWL("连接设置") : CWL("设置")' in vc
assert 'max(96, dashboardHost?.baseHeight ?? 0)' in shell

strings = json.loads((root / 'App/Localization/Localizable.xcstrings').read_text())['strings']
for key in ('连接', '设置'):
    for lang in ('en', 'zh-Hans'):
        assert strings[key]['localizations'][lang]['stringUnit']['value']

# Layout model: equal gaps expand with free space; preview shrinks proportionally if needed.
minimum_gap = 12
for viewport in (220, 260, 320, 420, 520, 640, 760, 900):
    for width in (240, 280, 320, 375, 393, 430, 600, 720):
        for aspect in (0.46, 0.56, 0.75, 1.0, 1.33, 1.78, 2.17):
            for info_height in (96, 120, 180):
                available = max(0, viewport - info_height - minimum_gap * 3)
                preview_width = min(width, max(120, available / aspect))
                preview_height = preview_width * aspect
                content_height = info_height + preview_height + minimum_gap * 3
                if content_height <= viewport:
                    gap = (viewport - info_height - preview_height) / 3
                    assert gap >= minimum_gap - 1e-6
                    assert abs((info_height + preview_height + 3 * gap) - viewport) < 1e-5
                else:
                    assert preview_width >= 120 and preview_width <= width
                assert abs(preview_height / preview_width - aspect) < 1e-9

print('PASS: native glass dock; icon-only tinted playback; deep-red canvas; three equal flexible gaps; aspect-preserving preview fit; 1,344 layout cases (model only)')

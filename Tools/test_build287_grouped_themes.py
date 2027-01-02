#!/usr/bin/env python3
"""Source contract and actual palette model extraction. No UIKit optics claim."""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
vc=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
ui=(r/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
settings=(r/'App/DerPlay/UI/SettingsUI.swift').read_text()
coordinator=(r/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
support=(r/'App/SupportViews.swift').read_text()
root=vc.split('let guideRows: [SettingsRow] = [',1)[1].split('// R518 checked list',1)[0]
assert 'SettingsSection(guideRows), SettingsSection(generalRows), SettingsSection(managementRows)' in root
assert 'CarPlay 封面取色' not in root and '主页背景' not in root
assert root.index('CWL("主题")') < root.index('CWL("画中画")') < root.index('projectionActivitySettingsRow()')
guide=vc.split('private func usagePage()',1)[1].split('private func httpsHelpPage()',1)[0]
for n in range(1,5): assert f'SettingsSection(CWL("{n}.' in guide
assert 'SettingsSection(editorName, networkRows)' in vc and 'SettingsSection(CWL("CarPlay 设置")' in vc
assert 'UIBackgroundConfiguration.listGroupedCell()' in settings
assert 'UIColor.black.withAlphaComponent(0.25)' in ui
assert 'UITraitCollection(userInterfaceStyle: .dark)' in settings
assert 'SettingsIcon.image(icon.0, icon.1, traits: iconTraits,' in settings
assert 'tileSide: usesSharedMenuInk ? SettingsMenuMetrics.iconSide : 32)' in settings
# Pending post-288 compact menu: retain self sizing and all native control padding.
for metric in ('minimumRowHeight: CGFloat = 52', 'iconSide: CGFloat = 28',
               'imageToTextPadding: CGFloat = 12', 'rowVerticalMargin: CGFloat = 8',
               'sectionGapHalf: CGFloat = 12'):
    assert metric in settings
assert 'tableView.rowHeight = UITableView.automaticDimension' in settings
assert 'content.directionalLayoutMargins = insets' in settings
assert 'content.imageToTextPadding = SettingsMenuMetrics.imageToTextPadding' in settings
assert 'greaterThanOrEqualToConstant: SettingsMenuMetrics.minimumRowHeight' in settings
assert 'equalToConstant: SettingsMenuMetrics.minimumRowHeight' not in settings
assert 'content.textProperties.numberOfLines = 0' in settings
assert 'content.secondaryTextProperties.numberOfLines = 0' in settings
assert 'if usesSharedMenuInk, sections[section].header == nil { return SettingsMenuMetrics.sectionGapHalf }' in settings
assert 'if usesSharedMenuInk, sections[section].footer == nil { return SettingsMenuMetrics.sectionGapHalf }' in settings
assert 'tile.useCompactLayout(usesSharedMenuInk)' in settings
assert 'greaterThanOrEqualToConstant: 44' in settings
assert 'SharedGlassSwitchAccessory(toggle)' in settings and 'control.frame = CGRect(x: 6, y: 4' in settings
assert 'row.previewImage ?? SettingsIcon.image' in settings
# The color artwork path now has distinct local/browser, brand and monochrome cache keys.
# Every key must retain both display scale and requested tile size.
for prefix in ('modeArtwork', 'brand', 'quiet'):
    keys = [line for line in settings.splitlines() if f'let key = "{prefix}|' in line]
    assert len(keys) == 1, prefix
    assert r'\(traits.displayScale)|\(tileSide)' in keys[0], prefix
assert 'root.overrideUserInterfaceStyle = .dark' in coordinator
assert 'if usesEmbeddedSettings { viewController.overrideUserInterfaceStyle = .dark }' in ui
assert 'panel.isHidden = !open' in ui and 'grabber.isHidden = !open' in ui
assert 'for child in panel.subviews where child !== grabber { child.isHidden = !open }' in ui
assert 'if dragging { panel.isHidden = progress < 0.18 }' in ui
assert 'logView.backgroundColor = .clear; logView.isOpaque = false' in vc
assert 'DerPlayGlassPalette.settingsGroupSurface' in support
assert 'qr.setImage(Self.circularCodeDisplay(original), for: .normal)' in support
assert 'PHAssetChangeRequest.creationRequestForAsset(from: image)' in support
assert 'private static let homeThemeKey = "derplay.homeTheme.v287"' in vc
assert '?? "automatic"' in vc and 'renderedHomeTheme != renderTheme' in vc
assert 'let useArtwork = homeMusicFollows && running && nativeArtworkImage != nil' in vc
assert 'let data = useArtwork ? nativeArtworkData : (theme == "custom" ? customHomeBackdrop : nil)' in vc
assert 'row.previewImage = UIGraphicsImageRenderer(size: size)' in vc
assert 'DerPlayGlassPalette.themeColors(theme.id)' in vc and 'DerPlayGlassPalette.themeColors(renderTheme)' in vc
assert 'selectHomeTheme("custom")' in vc and 'Self.homeMusicFollowsKey' in vc
assert 'UIGlassEffect(style: regular ? .regular : .clear)' in ui
assert 'glass.tintColor' not in ui and 'readabilityBackdrop' not in ui
# Extract production interpolation, including the actual actor isolation of the palette.
# Build287 failed Apple Swift 6.3.3 because a nested synchronous helper called
# a local function inferred to be main-actor isolated. Keep this context in the test.
assert "@MainActor enum DerPlayGlassPalette" in ui
assert "nonisolated static func themeMixedChannel(" in ui
a=ui.index('    static let themePresets:'); b=ui.index('    // Secondary ink',a)
code=ui[a:b]
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'Main.swift'
    p.write_text('import Foundation\nstruct UIColor: Equatable { let red: CGFloat; let green: CGFloat; let blue: CGFloat; let alpha: CGFloat }\n@MainActor enum Palette { static let homeGradientLocations: [CGFloat] = [0,0.12,0.25,0.40,0.53,0.64,1]; static let homeGradientColors = Array(repeating: UIColor(red:0,green:0,blue:0,alpha:1),count:7)\n'+code+'''
}
// Explicit nonisolated caller proves the numeric helper has no actor dependency.
func numericProbe() -> CGFloat { Palette.themeMixedChannel(0x000000, 0xFFFFFF, 16, 0.5) }
@main struct Main {
 @MainActor static func main() {
precondition(numericProbe() == 0.5)
precondition(Palette.themePresets.count == 10)
precondition(Set(Palette.themePresets.map { $0.id }).count == 10)
for theme in Palette.themePresets {
 let colors = Palette.themeColors(theme.id)
 precondition(colors.count == 7)
 for color in colors { precondition([color.red,color.green,color.blue].allSatisfy { $0 >= 0 && $0 <= 1 } && color.alpha == 1) }
 precondition(colors.first != colors.last)
 // All seven stops must remain numerically identical to Build287's original formula.
 for (index, location) in Palette.homeGradientLocations.enumerated() {
   let p = min(1, location / 0.76)
   let c = colors[index]
   for (shift, actual) in [(UInt32(16),c.red),(UInt32(8),c.green),(UInt32(0),c.blue)] {
     let expected = CGFloat((theme.top >> shift) & 255) / 255 * (1-p) + CGFloat((theme.bottom >> shift) & 255) / 255 * p
     precondition(abs(actual-expected) < 1e-8)
   }
 }
 let first = colors[0]; let last = colors[6]
 func value(_ hex: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((hex >> shift) & 255)/255 }
 precondition(abs(first.red-value(theme.top,16)) < 1e-8 && abs(first.green-value(theme.top,8)) < 1e-8 && abs(first.blue-value(theme.top,0)) < 1e-8)
 precondition(abs(last.red-value(theme.bottom,16)) < 1e-8 && abs(last.green-value(theme.bottom,8)) < 1e-8 && abs(last.blue-value(theme.bottom,0)) < 1e-8)
}
precondition(Palette.themeColors("unknown") == Palette.homeGradientColors)
print("PASS: 10 theme gradients, 70 unchanged color stops, unknown-ID fallback and nonisolated arithmetic")
 }
}
''')
    for mode in ('5','6'):
        executable = Path(d)/('palette-swift'+mode)
        subprocess.run(['swiftc','-swift-version',mode,'-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',str(p),'-o',str(executable)],check=True)
        subprocess.run([str(executable)],check=True)
print('PASS: grouping, icon traits, closing cleanup, theme selection, log and QR source contracts')

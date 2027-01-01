#!/usr/bin/env python3
"""Source contract only: actual native optics/controls still require Apple SDK and device."""
from pathlib import Path
r = Path(__file__).resolve().parents[1]
vc = (r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
ui = (r/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
support = (r/'App/SupportViews.swift').read_text()
def part(s,a,b): return s.split(a,1)[1].split(b,1)[0]
root = part(vc,'let generalRows: [SettingsRow] = [','// R518 checked list')
ordered = ['CWL("使用说明")','CWL("画中画")','projectionActivitySettingsRow()','CWL("主页背景")','CWL("MFi 证书管理")','CWL("关于")']
assert [root.index(t) for t in ordered] == sorted(root.index(t) for t in ordered)
for retired in ['CWL("深色模式")','CWL("启动按钮玻璃")']: assert retired not in root
background = part(vc,'private func homeBackgroundPage()', 'private func editHomePreviewCrop()')
for retired in ['背景来源','封面来源','查看封面接收诊断','CarPlay 封面取色（实验）','锁屏风格背景','主页玻璃材质','footer:']: assert retired not in background
for retained in ['从照片选择默认背景','调整未连接预览窗图片位置','移除默认背景','移除未连接预览窗图片','SettingsSection(rows)']: assert retained in background
assert 'derplay.homePlaybackGlass' not in vc and 'regularGlassPreferenceKey' not in ui
assert 'nativeButtonConfiguration(prominent: true)' in vc
assert 'let regular = settingsExpanded' in ui and 'material.overrideUserInterfaceStyle = .dark' in ui
assert 'static var embeddedMenuAppearance: UIUserInterfaceStyle { .dark }' in ui
appearance = (r/'App/DerPlay/Services/DerPlayAppearanceService.swift').read_text()
assert 'owner.overrideUserInterfaceStyle = .unspecified' in appearance and 'UserDefaults' not in appearance
probe = (r/'App/Protocols/CarPlay/Connection/SameDeviceProbe.swift').read_text()
assert 'artworkRequested = expectsLocalControl' in probe and 'IAP2ArtworkReceiver.preferenceKey' not in probe
feedback=part(support,'final class ContributionsViewController:', 'final class SupportInformationViewController:')
contact=part(support,'final class ProjectAuthorContactViewController:', '// Fixed contributor name')
assert 'usesEmbeddedSettings == true' in feedback and 'usesEmbeddedSettings == true' in contact
assert 'UIBackgroundConfiguration.clear()' in feedback and 'tableView.backgroundView = nil' in feedback
assert 'settingsNeedsOpaqueSurface ? .secondarySystemGroupedBackground : .clear' in feedback and 'settingsNeedsOpaqueSurface ? .secondarySystemGroupedBackground : .clear' in contact
assert 'nativeButtonConfiguration() ?? .tinted()' in contact
for keep in ['DeveloperSupport.composeEmail','UIPasteboard.general.string = DeveloperSupport.email','ProjectAuthorDouyin','PHPhotoLibrary.requestAuthorization','creationRequestForAsset']: assert keep in contact
assert 'ProjectAuthorContactViewController()' in feedback and 'await store.refresh()' in feedback
print('PASS: fixed material/appearance, settings ordering, defaults, background simplification, shared feedback/contact and original action paths (source checks)')

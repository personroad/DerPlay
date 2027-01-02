#!/usr/bin/env python3
"""Source contract only: actual native optics/controls still require Apple SDK and device."""
from pathlib import Path
r = Path(__file__).resolve().parents[1]
vc = (r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
ui = (r/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
support = (r/'App/SupportViews.swift').read_text()
def part(s,a,b): return s.split(a,1)[1].split(b,1)[0]
root = part(vc,'let guideRows: [SettingsRow] = [','// R518 checked list')
ordered = ['CWL("使用说明")','CWL("主题")','CWL("画中画")','projectionActivitySettingsRow()','CWL("MFi 证书管理")','CWL("关于")']
assert [root.index(t) for t in ordered] == sorted(root.index(t) for t in ordered)
for retired in ['CWL("深色模式")','CWL("启动按钮玻璃")']: assert retired not in root
background = part(vc,'private func homeBackgroundPage()', 'private func presentHomePreviewCropEditor')
for retired in ['背景来源','封面来源','查看封面接收诊断','CarPlay 封面取色（实验）','锁屏风格背景','主页玻璃材质','footer:']: assert retired not in background
for retained in ['选择背景图片','已保存的背景','saved.onDelete','SettingsSection(CWL("自定义主题"), rows)']: assert retained in background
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
assert 'UIBackgroundConfiguration.listGroupedCell()' in feedback and 'tableView.backgroundView = nil' in feedback
assert 'DerPlayGlassPalette.settingsGroupSurface' in feedback and 'DerPlayGlassPalette.settingsGroupSurface' in contact
assert 'nativeButtonConfiguration() ?? .tinted()' in contact
for keep in ['DeveloperSupport.composeEmail','UIPasteboard.general.string = DeveloperSupport.email','ProjectAuthorDouyin','PHPhotoLibrary.requestAuthorization','creationRequestForAsset']: assert keep in contact
assert 'ProjectAuthorContactViewController()' in feedback and 'await store.refresh()' not in feedback and 'refreshControl' not in feedback
print('PASS: fixed material/appearance, settings ordering, defaults, background simplification, shared feedback/contact and original action paths (source checks)')

# Inline statement replaces contributor UI; preserve contact and donation paths.
import json, re
strings=json.loads((r/'App/Localization/Localizable.xcstrings').read_text())['strings']
statement=part(feedback,'private var declaration:', 'private var usesSharedGlass:')
keys=re.findall(r'CWL\("([^"\n]+)"\)', statement)
assert len(keys)==8 and [keys[i] for i in (0,2,4)]==['版权与许可','特别致谢','免责声明']
for key in keys+['开源声明']:
    for lang in ('zh-Hans','en'):
        value=strings[key]['localizations'][lang]['stringUnit']['value']
        assert value and not value.endswith(('。','.')), (key,lang)
assert 'return declaration.count' in feedback and 'numberOfSections(in tableView: UITableView) -> Int { 2 }' in feedback
assert 'SupporterDirectoryStore' not in feedback and 'ContributionScrollingLine' not in feedback
assert 'label.numberOfLines = 0' in feedback and 'label.adjustsFontForContentSizeCategory = true' in feedback
assert 'if indexPath.section == 0 { navigationController?.pushViewController(ProjectAuthorContactViewController()' in feedback
for key in ['在连接设置中选择车机支持的互联模式，打开车机上的互联软件','不支持CarPlay车载音频的设备，请在连接设置中关闭「原生音频」，使用iPhone或蓝牙播放声音']:
    assert 'CWL("'+key+'")' in vc
    assert strings[key]['localizations']['zh-Hans']['stringUnit']['value']==key
assert '打开车机上打开互联软件' not in vc
print('PASS: inline bilingual open-source statement, contact routing, guide corrections and no feedback directory refresh')

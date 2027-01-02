#!/usr/bin/env python3
"""Source-level layout/route checks; no claim of UIKit or vehicle execution."""
from pathlib import Path
import json
import re

root = Path(__file__).resolve().parents[1]
host = (root / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
def section(start, end):
    return host.split(start, 1)[1].split(end, 1)[0]

main = section('fileprivate func rootSettingsPage(', '// R518 checked list')
main = main.split('let generalRows:', 1)[0]
video = section('private func displaySettingsSections()', 'private func currentAreaEditSnapshot()')
output = section('private func headUnitConnectionSections(', 'private func restoreHondaMirror()')
head = section('fileprivate func headUnitPage()', 'private func reloadVehiclePresets()')
browser = section('private func browserOutputSections(', 'private func browserPlayerStatsPage()')
car_life = section('private func carLifeOutputSections(', 'private func carLinkDirectSections(')
mode = section('private func interconnectPage()', 'private func originalPictureRatioMenu()')
assert main.index('SettingsSection(editorName, networkRows)') < main.index('SettingsSection(CWL("CarPlay 设置")') < main.index('SettingsSection(CWL("连接与输出")') < main.index('batterySettingsRow()')
assert 'carPlayRows.append(contentsOf: pictureRows)' in main
assert main.index('carPlayRows.append(contentsOf: pictureRows)') < main.index('CWL("自由画布")') < main.index('CWL("车辆设置")')
assert 'pictureSections.compactMap { $0.footer }' in main
assert 'SettingsSection(CWL("车辆设置")' not in main
assert '.page(CWL("车辆设置"), icon: vehicleSettingsIcon)' in main
assert 'page(CWL("车辆设置"))' in host
assert '.field(CWL("车辆名称"), pendingField(nameField)' in host
assert 'CWL("软件设置")' not in main
assert 'let title = self.pendingWiFiPreset?.ssid ?? CWL("未选择")' in main
assert 'self.pendingWiFiPreset != WiFiPresetStore.selected()' in main
assert 'row.checked = { [weak self] in self?.pendingWiFiPreset?.ssid == preset.ssid }' in host
assert 'if permitsLegacyHandlebar(for: outputMode) {' in main
assert 'iconSizeControl' not in host and 'screenIconSizePage' not in host
assert '智能显示缩放' in main

for token in ['displaySettingsSections()', 'self.viewAreaPage()', 'self.carPlayAudioChannelSwitch()', 'self.ninebotVehiclePage()', 'batterySettingsRow(']:
    assert main.count(token) == 1, token
for token in ['self.viewAreaPage()', 'iconSizeControl', 'autoRestartSwitch', 'browserOriginalExperimentsPage', 'carLifeAddressField']:
    assert token not in video, token
for token in ['frameRateControl', 'codecControl', 'resolutionControl', 'automotiveChoiceMenu', 'carLifeAddressField', 'self.screensPage()', 'autoRestartSwitch']:
    assert token not in main, token
assert 'let outputMode = settingsOutputMode' in main and 'let localOnly = settingsLocalOnly' in main
assert 'if localOnly || outputMode.isDedicatedBMSMode' in main
assert 'if !localOnly {\n                    carPlayRows.append(.control(CWL("副屏地图")' in main
assert 'if !localOnly {\n                    upstreamNetwork.append' in main
assert 'if outputMode == .browser {\n                        upstreamNetwork.append(.page(CWL("HTTPS 设置")' in main
assert 'screensPage' not in host and 'CarScreenStore' not in host
assert 'CWL("画质")' in video and video.index('CWL("画质")') < video.index('CWL("编码")') < video.index('CWL("帧率")')
assert 'CWL("低清"), CWL("标清"), CWL("高清")' in host
assert 'if outputMode == .browser {\n            videoRows.append(.control(CWL("编码")' in video
assert 'if outputMode == .carLinkDirect {\n            videoRows.append(.info(CWL("帧率")' in video
assert 'videoRows.append(.info(CWL("编码"), "H.264", icon: ConnectionItemIcon.codec))' in video
assert 'importedVehicle.engine.usesDeclaredProtocol' in video
assert 'if let profile = eylinkProfile' in video
assert 'carLifeAddressField' in car_life and 'carLifeDirectionControl' not in car_life
canvas = section('fileprivate func viewAreaPage()', 'private func savedSwitch(')
for title in ('Dock 栏', '画面比例', '画面旋转'):
    assert f'CWL("{title}")' in canvas and f'CWL("{title}")' not in main
assert 'self.dockPositionPage()' in canvas and 'originalPictureRatioMenu()' in canvas
assert 'pendingChoice(carLifeDirectionControl)' in canvas and 'DerPlaySettingsCoordinator.region(' in canvas
assert 'if !localOnly {\n                    carPlayRows.append(.control(CWL("原生音频")' in main
assert 'if isLocalCarPlayOnly { return false }' in host
assert 'ChoiceMenu(items: [CWL("自动"), CWL("横屏"), CWL("竖屏")])' in host
assert 'self.ninebotVehiclePage()' not in head and 'batterySettingsRow(' not in head
assert 'supportsInstrumentAutoStart' in head and 'connectionAutoStartSwitch' in head
assert 'autoRestartSwitch' in browser and browser.count('autoRestartSwitch') == 1
assert '.control(CWL("局域网接收页")' not in browser
assert 'self.applyOutputChoice(choice)' in mode and 'browser: false' in mode and 'browser: true' in mode
# B layout coverage runs inside the existing Full gate as well.
assert 'SettingsSection(CWL("通用互联"), rows)' in mode
assert 'InterconnectBrandGrid(tiles: tiles, columns: columns)' in mode
assert 'menu.configureBrandTile(title: CWL(brand.0), icon: brand.1' in mode
assert 'otherRows.append(row(entry.preset.displayName, index: HeadUnitOutput.menuOrder.count + index' in mode
assert 'if !otherRows.isEmpty { sections.append(SettingsSection(CWL("其他车型"), footer: footer, otherRows)) }' in mode
assert 'if choice.rawMode == HeadUnitOutput.browser.rawValue { videoOutputToggled() }' in host
for control in ('zeehoAE4iFrameRateControl', 'zeehoAE4iBitrateControl', 'zeehoAE4iEncodeProfileControl', 'zeehoSEPlusFrameRateControl', 'zeehoSEPlusCanvasControl', 'zeehoSEPlusVideoModeControl'):
    assert video.count(control) == 1 and control not in output, control
for token in ('automotiveAutoStartMenu()', 'automotiveSentProfilesPage()', 'toggleVogeTestPattern()', 'matchAutomotiveNetwork()', 'confirmAutomotiveWiFiJoin()', 'instrumentQRRows()', 'eryaVideoPortField', 'eryaControlPortField', 'scanMotorcycleBluetooth()', 'ninebotVehicleAutoWakeSwitch', 'scanZeehoDashes()', 'restoreHondaMirror()', 'zxmotoPortField', 'reconnectEylinkLink()'):
    assert token in output, token
assert '.page(CWL("画面设置")' not in host
assert 'func displayPage()' not in host
assert 'pictureSections[0].header' not in main
assert 'sections.append(contentsOf: pictureSections)' not in main
assert 'return sections' in video
# Every selectable output reaches the same migrated section factory. Verify the
# current routing categories, including dedicated/declared presets and browser-off local mode.
menu = re.search(r'static let menuOrder: \[Self\] = \[([^\]]+)\]', host).group(1)
mode_ids = set(re.findall(r'\.(\w+)', menu))
assert len(mode_ids) == 71
assert 'browser: false' in mode and 'browser: true' in mode
moto = section('var motorcycleProfile: MotorcycleProfile?', 'var cfmoto: Bool')
zeeho = section('var zeehoProfile: TailingDisplayProfile?', 'var motorcycleProfile: MotorcycleProfile?')
ninebot = section('var ninebotMode: NinebotOutput.Mode?', 'var zeehoProfile: TailingDisplayProfile?')
def cases(src):
    return {name for group in re.findall(r'case ([^:]+):', src) for name in re.findall(r'\.(\w+)', group)}
assert mode_ids <= cases(moto) | cases(zeeho) | cases(ninebot) | {'browser', 'carLife', 'carLinkDirect', 'cfmoto5', 'cfmoto62', 'tailing', 'tailingSeven', 'zxmoto25', 'zxmoto26', 'zxmoto820r'}
for branch in ('if let importedVehicle, importedVehicle.engine.usesDeclaredProtocol', 'if let profile = outputMode.motorcycleProfile', 'if let cfmoto = cfmotoProfile', 'if let profile = outputMode.zeehoProfile', 'if let mode = outputMode.ninebotMode', 'if outputMode == .tailingSeven', 'if outputMode == .tailing', 'if let profile = eylinkProfile', 'if outputMode.isZXMoto'):
    assert branch in video, branch
assert 'browserOriginalExperimentsPage' not in host
assert 'private func viewAreaSection()' not in host
# The removed duplicate row shared this property with eight remaining geometry callers.
assert host.count("private var motoplaySettingsKey: String? {") == 1
assert 'outputMode.motorcycleProfile?.motoplaySettingsKey(ssid: ssidField.text ?? "")' in host
assert host.count("motoplaySettingsKey") >= 10
strings = json.loads((root / 'App/Localization/Localizable.xcstrings').read_text())['strings']
for key in ('车机设置', '配对说明', '画面设置', '连接与输出', '车辆设置', '帧率', '画质', '编码', '标清', 'CarPlay 车辆图标'):
    assert strings[key]['localizations']['en']['stringUnit']['value'], key
# The selector artwork is independent of the two OEM silhouettes.
import struct, hashlib
names=['Night','Browser','CarLink','CarLife','EasyConn']
images=[]
for name in names:
    asset=root/'App/Assets.xcassets'/('DerPlayVehicle'+name+'.imageset')
    meta=json.loads((asset/'Contents.json').read_text())
    png=(asset/meta['images'][0]['filename']).read_bytes()
    assert png[:8]==b'\x89PNG\r\n\x1a\n' and struct.unpack('>II',png[16:24])==(120,120), name
    images.append(hashlib.sha256(png).hexdigest())
    # Historical artwork retained; no longer used by the mode selector.
assert len(set(images))==len(names)
for name in ('DerPlayModeLocal', 'DerPlayModeSafari', 'DerPlayBrandCarlink', 'DerPlayBrandCarLife', 'DerPlayBrandEasyConnection'):
    assert name in mode, name
# User-provided original-color mode artwork, not monochrome SF Symbols.
for name in ('DerPlayModeLocal', 'DerPlayModeSafari'):
    asset = root/'App/Assets.xcassets'/(name+'.imageset')
    meta = json.loads((asset/'Contents.json').read_text())
    png = (asset/meta['images'][0]['filename']).read_bytes()
    w, h = struct.unpack('>II', png[16:24])
    assert png[:8] == b'\x89PNG\r\n\x1a\n' and w == h == 96, name
settings_ui = (root/'App/DerPlay/UI/SettingsUI.swift').read_text()
mode_art = settings_ui.split('if symbol == "DerPlayModeLocal"', 1)[1].split('if symbol.hasPrefix("DerPlayVehicle")', 1)[0]
assert 'UIImage(named: symbol)' in mode_art and '.alwaysOriginal' in mode_art
assert 'UIImage(systemName:' not in mode_art
assert '("scooter", .systemOrange)' in mode
# Brand groups are presentation only; all existing vehicle IDs remain selectable.
brand_assets = dict(zip(('本田','豪爵','钱江','凯越','贝纳利','无极','首驱','赛科龙','张雪','高金','莫里尼','升仕'), ('Honda','Haojue','QJMotor','Kove','Benelli','Voge','Shouqu','Cyclone','Zhangxue','Gaokin','Morini','Zontes')))
brand_groups = section('private func interconnectBrandGroups()', 'private func connectionProfileIcon')
assert 'let brands = self.interconnectBrandGroups()' in mode
for label, suffix in brand_assets.items():
    assert f'("{label}", ("DerPlayBrand{suffix}",' in brand_groups, label
assert '("新大洲本田",' not in brand_groups and '("五羊本田",' not in brand_groups
assert '[.ns150la, .sundiroNS125LA, .ns150gx25, .wuyangNWG150, .nwt150Pro2025, .wuyangNWF150]' in brand_groups

brand_ids = re.findall(r'\.(\w+)', '\n'.join(re.findall(r'\[([^\[\]]+)\]\)', brand_groups)))
assert len(brand_ids) == len(set(brand_ids)) == 67
assert set(brand_ids) == mode_ids - {'browser', 'carLinkDirect', 'carLife', 'automotiveEasyConn'}
asset_root = root/'App/Assets.xcassets'
artwork = list(asset_root.glob('DerPlayBrand*.imageset')) + list(asset_root.glob('DerPlayMode*.imageset'))
assert len(artwork) == 21
for asset in artwork:
    meta = json.loads((asset/'Contents.json').read_text())
    png = (asset/meta['images'][0]['filename']).read_bytes()
    assert struct.unpack('>II', png[16:24]) == (96, 96), asset
# Build295 experiment: grayscale OEM tile declared as mask; preserve both fallbacks.
assert '"DerPlayVehicleScooterGrayOEM" : "DerPlayVehicleDay"' in host
assert '"DerPlayVehicleScooterMask" : "DerPlayVehicleCarMask"' in host
assert '"DerPlayVehicleScooterGrayExperiment" : "DerPlayVehicleCarGrayExperiment"' in host
assert 'let mask = defaultVehicleAppearanceArtwork()' in host
assert 'pendingVehicleIcon ?? defaultVehicleAppearanceArtwork(scooter: scooter) ?? defaultVehicleIcon(scooter: scooter)' in host
mask_fn = section('private func defaultVehicleAppearanceArtwork(scooter usesScooterArtwork: Bool)', 'private func defaultVehicleIcon()')
assert 'ProjectionDisplayCompatibility.vehicleButtonSize(png) == 120' in mask_fn
assert 'for name in [experimental, original]' in mask_fn
assert 'config.oemIconPNG = customVehicleIcon ?? mask ?? defaultVehicleIcon()' in host
assert 'config.oemIconPrerendered = customVehicleIcon != nil || mask == nil' in host
for name in ('DerPlayVehicleCarMask', 'DerPlayVehicleScooterMask', 'DerPlayVehicleDay', 'DerPlayVehicleScooterGrayOEM', 'DerPlayVehicleCarGrayExperiment', 'DerPlayVehicleScooterGrayExperiment'):
    asset = root/'App/Assets.xcassets'/(name+'.imageset')
    meta = json.loads((asset/'Contents.json').read_text())
    png = (asset/meta['images'][0]['filename']).read_bytes()
    assert png[:8] == bytes.fromhex('89504e470d0a1a0a') and struct.unpack('>II',png[16:24]) == (120,120), name
icons = (root/'App/DerPlay/UI/SettingsUI.swift').read_text()
for symbol in ('DerPlayInterconnectWirelessCar','DerPlaySettingsClassicFront','DerPlayQualityHD'):
    assert symbol in host and symbol in icons
# A2 approved SVG geometry (40x40), with the classic vehicle icon untouched.
a2 = icons.split('if symbol == "DerPlayInterconnectWirelessCar" {', 1)[1].split('} else {', 1)[0]
for command in (
    'path.move(to: CGPoint(x: 7, y: 9))',
    'path.addQuadCurve(to: CGPoint(x: 33, y: 9), controlPoint: CGPoint(x: 20, y: -1))',
    'path.move(to: CGPoint(x: 12, y: 12))',
    'path.addQuadCurve(to: CGPoint(x: 28, y: 12), controlPoint: CGPoint(x: 20, y: 6))',
    'path.move(to: CGPoint(x: 18, y: 15))',
    'path.addQuadCurve(to: CGPoint(x: 22, y: 15), controlPoint: CGPoint(x: 20, y: 13))',
    'line([CGPoint(x: 8, y: 24), CGPoint(x: 12, y: 17), CGPoint(x: 28, y: 17), CGPoint(x: 32, y: 24)])',
    'line([CGPoint(x: 9, y: 34), CGPoint(x: 9, y: 37)])',
    'line([CGPoint(x: 31, y: 34), CGPoint(x: 31, y: 37)])',
    'line([CGPoint(x: 10, y: 28), CGPoint(x: 14, y: 28)])',
    'line([CGPoint(x: 26, y: 28), CGPoint(x: 30, y: 28)])',
    'CGRect(x: 5, y: 24, width: 30, height: 10), cornerRadius: 3',
):
    assert command in a2, command
assert 'path.lineWidth = symbol == "DerPlayInterconnectWirelessCar" ? 1.9 : 1.8' in icons
assert 'DerPlayInterconnectPhoneCar' not in host and 'DerPlayInterconnectPhoneCar' not in icons
# Build295 semantic glyphs: same item across read-only, editable, and favorite rows.
# Test all source branches; do not infer device rendering from a source gate.
shared = section('private enum ConnectionItemIcon {', 'private var vehicleSettingsIcon:')
expected = {
    "画质": ("quality", "DerPlayQualityHD"), "编码": ("codec", "film.fill"),
    "帧率": ("frameRate", "gauge.with.dots.needle.67percent"),
    "车机目标帧率": ("frameRate", "gauge.with.dots.needle.67percent"),
    "画面比例": ("ratio", "aspectratio.fill"), "画面旋转": ("rotation", "rotate.right.fill"),
    "CarPlay 方向": ("rotation", "rotate.right.fill"), "Wi-Fi 网络": ("wifi", "wifi"),
    "副屏地图": ("map", "map"), "初始 CarPlay 画布": ("canvas", "rectangle"),
    "使用说明": ("guide", "book.fill"), "本机 CarPlay": ("phone", "iphone"),
}
for title, (semantic, symbol) in expected.items():
    assert f'static var {semantic}: (String, UIColor) {{ ("{symbol}",' in shared, title
    # Literal row constructors, excluding page title builders and brand selector entries.
    pattern = r'\.(?:info|control|page|spacedGuide)\((?:CWL\()?"' + re.escape(title) + r'"\)?,'
    found = [line for line in host.splitlines() if re.search(pattern, line)]
    assert found, title
    assert all(f'icon: ConnectionItemIcon.{semantic}' in line for line in found), (title, found)
# The old read-only profile-detail page was replaced by the shared editor.
assert 'private func connectionProfilePage(id:' not in host
assert 'connectionProfileIcon(profile.snapshot)' in host and 'navigation.pushViewController(connectionEditorPage(), animated: true)' in host
for key, semantic in {'displayResolutionTier':'quality', 'displayAspectRatio':'ratio', 'displayMaxFPS':'frameRate', 'videoCodec':'codec', 'portraitDisplay':'rotation', 'browserInstrumentMap':'map'}.items():
    assert f'case "{key}": return {semantic}' in shared, key
assert '.info(CWL("帧率"), CWL("最高 30 FPS"), icon: ConnectionItemIcon.frameRate)' in video
for name, fallback in [('film.fill','film'), ('gauge.with.dots.needle.67percent','speedometer'), ('aspectratio.fill','aspectratio'), ('rotate.right.fill','rotate.right')]:
    assert f'case "{name}": compatibleSymbol = "{fallback}"' in icons, name
# Same literal title within one receiver screen family: field default equals the shared field icon.
assert '.info(CWL("密码"), CWL("请稍候"), icon: ConnectionItemIcon.field)' in host
assert '.info(CWL("车机 IP 地址"), importedVehicle.address, icon: ConnectionItemIcon.field)' in host
assert '.field(CWL("Wi-Fi 名称"), name, icon: ConnectionItemIcon.wifi)' in host
print('PASS: 12 semantic settings title groups, six saved configuration keys and four media/geometry compatibility glyphs (static).')
assert 'case .browser, .carLinkDirect, .carLife,' in section('private var permitsLegacyHandlebar:', 'private func refreshHandlebarBluetooth()')
assert 'CarPlay 车辆图标' in host
print('PASS: canonical settings groups, inline picture sections, unique edit routes, mode-scoped display/connection entries, fixed-protocol labels, retained dedicated controls and English labels (static).')

# Build260: preserve the original layout gate and run the actual deferred-settings model.
import subprocess, sys
subprocess.run([sys.executable, str(root/'Tools/test_settings_refresh260.py')], check=True)

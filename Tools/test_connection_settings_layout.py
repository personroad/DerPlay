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
output = section('private func headUnitConnectionSections()', 'private func restoreHondaMirror()')
head = section('fileprivate func headUnitPage()', 'private func reloadVehiclePresets()')
browser = section('private func browserOutputSections()', 'private func browserPlayerStatsPage()')
car_life = section('private func carLifeOutputSections()', 'private func carLinkDirectSections()')
mode = section('private func interconnectPage()', 'private func originalPictureRatioMenu()')
assert main.index('SettingsSection(networkRows)') < main.index('SettingsSection(CWL("CarPlay 设置")') < main.index('SettingsSection(CWL("连接与输出")') < main.index('batterySettingsRow()')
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
assert 'if permitsLegacyHandlebar {' in main
assert 'iconSizeControl' not in host and 'screenIconSizePage' not in host
assert '智能显示缩放' in main

for token in ['displaySettingsSections()', 'self.viewAreaPage()', 'self.carPlayAudioChannelSwitch()', 'self.ninebotVehiclePage()', 'batterySettingsRow(']:
    assert main.count(token) == 1, token
for token in ['self.viewAreaPage()', 'iconSizeControl', 'autoRestartSwitch', 'browserOriginalExperimentsPage', 'carLifeAddressField']:
    assert token not in video, token
for token in ['frameRateControl', 'codecControl', 'resolutionControl', 'automotiveChoiceMenu', 'carLifeAddressField', 'self.screensPage()', 'autoRestartSwitch']:
    assert token not in main, token
assert 'let localOnly = outputMode == .browser && !videoOutputSwitch.isOn' in main
assert 'if localOnly || outputMode.isDedicatedBMSMode' in main
assert 'if !localOnly {\n                    carPlayRows.append(.control(CWL("副屏地图")' in main
assert 'if !localOnly {\n                    upstreamNetwork.append' in main
assert 'if outputMode == .browser {\n                        upstreamNetwork.append(.page(CWL("HTTPS 设置")' in main
assert 'screensPage' not in host and 'CarScreenStore' not in host
assert 'CWL("画质")' in video and video.index('CWL("画质")') < video.index('CWL("编码")') < video.index('CWL("帧率")')
assert 'CWL("低清"), CWL("标清"), CWL("高清")' in host
assert 'if outputMode == .browser {\n            videoRows.append(.control(CWL("编码")' in video
assert 'if outputMode == .carLinkDirect {\n            videoRows.append(.info(CWL("帧率")' in video
assert 'videoRows.append(.info(CWL("编码"), "H.264"))' in video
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
assert '("scooter", .systemOrange)' in mode
# Build294 explicit full-gray OEM experiment; keep original masks for rollback.
assert '"DerPlayVehicleScooterGrayOEM" : "DerPlayVehicleDay"' in host
assert 'config.oemIconPNG = customVehicleIcon ?? defaultVehicleIcon()' in host
assert 'config.oemIconPrerendered = true' in host
for name in ('DerPlayVehicleCarMask', 'DerPlayVehicleScooterMask', 'DerPlayVehicleDay', 'DerPlayVehicleScooterGrayOEM'):
    asset = root/'App/Assets.xcassets'/(name+'.imageset')
    meta = json.loads((asset/'Contents.json').read_text())
    png = (asset/meta['images'][0]['filename']).read_bytes()
    assert png[:8] == bytes.fromhex('89504e470d0a1a0a') and struct.unpack('>II',png[16:24]) == (120,120), name
icons = (root/'App/DerPlay/UI/SettingsUI.swift').read_text()
for symbol in ('DerPlayInterconnectPhoneCar','DerPlaySettingsClassicFront','DerPlayQualityHD'):
    assert symbol in host and symbol in icons
assert 'case .browser, .carLinkDirect, .carLife,' in section('private var permitsLegacyHandlebar:', 'private func refreshHandlebarBluetooth()')
assert 'CarPlay 车辆图标' in host
print('PASS: canonical settings groups, inline picture sections, unique edit routes, mode-scoped display/connection entries, fixed-protocol labels, retained dedicated controls and English labels (static).')

# Build260: preserve the original layout gate and run the actual deferred-settings model.
import subprocess, sys
subprocess.run([sys.executable, str(root/'Tools/test_settings_refresh260.py')], check=True)

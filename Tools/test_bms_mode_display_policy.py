#!/usr/bin/env python3
"""BMS telemetry survives; every projection overlay is retired. No hardware claim."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
receiver=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
controller=(root/'App/ANTBMSController.swift').read_text()
policy=receiver.split('var isDedicatedBMSMode: Bool',1)[1].split('var menuIndex:',1)[0]
for mode in ('.browser','.carLife','.carLinkDirect','.automotiveEasyConn','.easyConnGeneric','.easyConnGenericLegacy','.easyConnGenericAuto'):
    assert mode in policy
assert 'default: return true' in policy
assert 'let outputMode = settingsOutputMode\n                let localOnly = settingsLocalOnly' in receiver
assert 'if localOnly || outputMode.isDedicatedBMSMode' in receiver
assert 'self.antBMS.settingsPage(extraDisplayRow:' in receiver
for label in ('读取 BMS 数据','连接设备','实时电池','板型与支持范围','本次统计与记录','电池详情'):
    assert label in controller
for symbol in ('onLiveReading?(bmsEnabledSwitch.isOn ? reading : nil)','bmsSession.append(sample','bmsClient.start()','bmsClient.stop()'):
    assert symbol in controller
for name in ('BMSOverlay','BMSCardRenderer','BMSCardPreviewView','BMSCardOrderViewController'):
    assert not (root/'App'/f'{name}.swift').exists()
    assert name not in (root/'DerPlay.xcodeproj/project.pbxproj').read_text()
for p in (root/'App').rglob('*.swift'):
    s=p.read_text()
    for retired in ('setBMSOverlay(', 'updateMapCard(', 'BMSOverlayPresenter', 'BMSVideoCompositor', 'bmsCardPreview', '在悬浮窗显示 BMS', '本地 BMS 分屏'):
        assert retired not in s, (p, retired)
for p in (root/'App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift',root/'App/Localization/Receiver.en.html'):
    assert 'mapCard' not in p.read_text()
assert 'multiRegion: false' in receiver
assert 'if sourceWidth == width, sourceHeight == height { return image }' in (root/'App/InstrumentVideoCanvas.swift').read_text()
print('PASS: local and dedicated BMS settings, generic-mode exclusion, telemetry/records retained, no phone/browser/instrument overlay routes')

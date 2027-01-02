#!/usr/bin/env python3
"""Static inventory of snapshot allowlist, draft bindings and explicit device exceptions.
This is NOT a UIKit traversal or proof that every legacy/runtime side effect is equivalent.
Run by the connection-profiles CI gate; unclassified future keys fail review.
"""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
model = (root/'App/DerPlay/Services/DerPlayConnectionProfiles.swift').read_text()
vc = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
display = (root/'Modules/DerPlayCore/Sources/DerPlayCore/DisplaySettingsStore.swift').read_text()
sound = (root/'Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift').read_text()
https = (root/'App/HTTPSConfiguration.swift').read_text()

def model_set(name):
    return set(re.search(r'static let '+name+r': Set<String> = Set\("""(.*?)"""', model, re.S).group(1).split())

groups = {
    'mode / iPad role / legacy migration': 'connectionMode derplay.profile.bluetoothSetup headUnitOutputV2 headUnitOutput carLifeEnabled importedVehiclePresetID videoOutputEnabled',
    'identity and artwork draft': 'receiverName customVehicleButtonPNG',
    'browser / HTTPS ordinary draft': 'videoOutputPort secureVideoOutputPort browserInstrumentMap browserPerformance autoRestart showTouches httpsMode httpsDuckDomain',
    'display draft and fixed audio/input compatibility': 'portraitDisplay displayResolutionTier displayAspectRatio displaySizeMode displayMaxFPS videoCodec carButton derplay.carLife.canvasDirection derplay.genericEasyConn.maxFPS derplay.automotiveEasyConn.canvas derplay.automotiveEasyConn.maxFPS derplay.localCarPlay.receiveAudio unifiedCarPlayAudioChannelEnabled derplay.dockPosition',
    'retired decode-only compatibility': 'widthPhysicalMM carScreenDefault',
    'auto-start draft': 'derplay.automotiveEasyConn.boundNetworkAutoStart experimentalInstrumentAutoStart',
    'address draft': 'carLinkHeadUnitAddress carLifeAddress zeehoAddress zeehoSEPlusAddress qjZeehoAddress cfmotoAddress eylinkAddress ninebotAddress ninebot43Address tailingAddress tailingSevenAddress',
    'dedicated media / auto-discovery draft': 'zeehoSEPlusFrameRate zeehoSEPlusCanvas zeehoSEPlusVideoMode zeehoSEPlusAutomaticAddress zeeho62AutomaticAddress zeehoAE4iFrameRate zeehoAE4iBitrate zeehoAE4iEncodeProfile',
    'existing Ninebot auto-wake scope': 'ninebot43VehiclePairingExperiment ninebot43VehiclePairingExperiment.5inch ninebot43VehiclePairingExperiment.7inch',
    'protected device/BMS/Live Activity (not generic sender controls)': 'projectionActivityBMSOutput projectionActivityBMS.charge projectionActivityBMS.voltage projectionActivityBMS.power antBMSEnabled antBMSPeripheral antBMSName',
}
all_keys = model_set('keys')
flat = [key for group in groups.values() for key in group.split()]
assert len(flat)==len(set(flat)) and set(flat)==all_keys, ('unclassified or duplicate snapshot fields',all_keys^set(flat))
mode_keys = model_set('modePreferenceKeys')
assert mode_keys <= all_keys | {'derplay.dockPosition.0'}, 'unclassified mode-bank key'
for key in ['wifiPassword','duckToken','certificate','mfiPrivateKey','carScreens','wifiPresets.v1','ninebot.vehicle.selection','deviceCapabilities','diagnosticLog']:
    assert key not in all_keys and key not in mode_keys, key
prefixes = ['carPlayPresetAudioChannel.', 'motorcycleIP-', 'motorcycleBLE-', 'bmsFamily.', 'carPlayViewArea.', 'derplay.dockPosition.', 'carPlayInstrumentAudioChannel.', 'derplay.genericEasyConn.canvas.', 'zxmoto.', 'handlebarBluetooth.']
for prefix in prefixes: assert '"'+prefix+'"' in model, prefix
# Literal controls in the detached editor; dynamic scopes are reviewed separately.
start=vc.index('    private func detachedOutputRows(')
end=vc.index('    private func connectionEditorPage()',start)
editor=vc[start:end]
keys=set(re.findall(r'detached(?:Choice|Switch|Text|Port)\(draft,\s*key:\s*"([^"\\]+)"',editor))
keys.update(re.findall(r'\btext\("([A-Za-z][A-Za-z0-9_.-]+)"',editor))
keys.update(re.findall(r'setDraftPreference\("([^"\\]+)"',editor))
assert keys <= all_keys, ('detached binding not in allowlist',keys-all_keys)
for dynamic in ['"carPlayPresetAudioChannel.\\($0.id)"','"carPlayInstrumentAudioChannel.\\(mode.rawValue)"','"motorcycleIP-" + profile.rawValue','"zxmoto.\\(mode.rawValue)"','"derplay.dockPosition.\\(mode.rawValue)"','"derplay.genericEasyConn.canvas.\\(mode.rawValue)"']:
    assert dynamic in editor, dynamic
assert 'Self.ninebotVehicleAutoWakeKey + suffix' in editor and 'AutomotiveEasyConnAdapter.autoStartKey' in editor
# Default checks use the actual production stores/rehydration, not an invented capability table.
for token in ['[0: 0, 30: 1, 60: 2]', '?? "auto"', '?? false', 'ResolutionTier.standard.rawValue']:
    assert token in display, token
assert 'fallbackToGlobal' in sound and 'as? Bool ?? true' in sound
assert '?? .local' in https and 'string(forKey: "httpsDuckDomain") ?? ""' in https
assert 'defaults.object(forKey: "videoOutputEnabled") as? Bool ?? true' in vc
assert '(values["videoOutputEnabled"] as? Bool ?? true)' in vc
assert 'defaults.object(forKey: "videoOutputPort") as? Int ?? 9888' in vc
assert 'detachedPort(draft, key: "videoOutputPort", fallback: 9888)' in editor
assert 'detachedPort(draft, key: "secureVideoOutputPort", fallback: nil)' in editor
for factory,target in [('vehiclePage','detachedVehiclePage'),('headUnitPage','detachedOutputPage'),('wifiPage','detachedNetworkPage')]:
    body=vc.split('fileprivate func '+factory+'()',1)[1].split('\n    }',1)[0]
    assert 'modeControl.selectedSegmentIndex == 1' in body and target+'(draft.token)' in body and 'return connectionEditorPage()' in body, factory
print(f'PASS: {len(all_keys)} explicit allowlist keys classified; {len(mode_keys)} bank keys; {len(prefixes)} dynamic namespaces; {len(keys)} literal detached editor keys covered; default and sender-route source checks (not UI/device execution)')

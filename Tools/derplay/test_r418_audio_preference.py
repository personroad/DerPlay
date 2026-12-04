"""Execute actual portable persistence and sink policy, then guard UI wiring."""
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
AUDIO = (ROOT/'App/CarPlayAudio.swift').read_text()
UI = (ROOT/'App/ReceiverViewController.swift').read_text()
class AudioPreferenceTests(unittest.TestCase):
    def test_persistence_and_restore(self):
        policy = AUDIO.split('struct AudioOutputPreference:',1)[1].split('final class CarPlayAudio {',1)[0]
        main = '''
let suite = "DerPlay.AudioPreference.Test." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let speaker = AudioOutputPreference(uid: "speaker-1", type: "Speaker", name: "iPhone")
let bluetooth = AudioOutputPreference(uid: "bt-1", type: "BluetoothA2DP", name: "Headset")
precondition(AudioOutputPreference.enabled("browser", defaults: defaults))
precondition(AudioOutputPreference.saved("browser", defaults: defaults) == nil)
AudioOutputPreference.save(speaker, scope: "browser", defaults: defaults)
AudioOutputPreference.save(bluetooth, scope: "local", defaults: defaults)
let reopened = UserDefaults(suiteName: suite)!
precondition(AudioOutputPreference.saved("browser", defaults: reopened) == speaker)
precondition(AudioOutputPreference.saved("local", defaults: reopened) == bluetooth)
precondition(AudioOutputPreference.saved("receiver-0-browser", defaults: reopened) == nil)
precondition(speaker.matches(uid: "speaker-1", type: "Speaker"))
precondition(!speaker.matches(uid: "speaker-2", type: "Speaker"))
precondition(!speaker.matches(uid: "speaker-1", type: "BluetoothA2DP"))
let r = BrowserMediaRouteState()
var events: [BrowserMediaRouteState.Destination] = []
r.onChange = { events.append($0) }
precondition(r.observe(.physical, allowPhysicalSelection: true, matchesRememberedPhysical: false) == .browser)
precondition(r.observe(.physical, allowPhysicalSelection: false, matchesRememberedPhysical: true) == .browser)
precondition(r.observe(.physical, allowPhysicalSelection: true, matchesRememberedPhysical: true) == .local)
precondition(r.observe(.carAudio, allowPhysicalSelection: true, matchesRememberedPhysical: true) == .browser)
precondition(events == [.local, .browser])
precondition(AudioOutputPreference.saved("browser", defaults: reopened) == speaker)
AudioOutputPreference.setEnabled(false, scope: "browser", defaults: defaults)
AudioOutputPreference.save(bluetooth, scope: "browser", defaults: defaults)
precondition(AudioOutputPreference.saved("browser", defaults: reopened) == nil)
precondition(AudioOutputPreference.saved("local", defaults: reopened) == bluetooth)
AudioOutputPreference.setEnabled(true, scope: "browser", defaults: defaults)
precondition(AudioOutputPreference.saved("browser", defaults: reopened) == nil)
AudioOutputPreference.save(speaker, scope: "browser", defaults: defaults)
AudioOutputPreference.clear("browser", defaults: defaults)
precondition(AudioOutputPreference.saved("browser", defaults: reopened) == nil)
print("Audio preference PASS")
'''
        with tempfile.TemporaryDirectory() as t:
            f=Path(t)/'main.swift'; f.write_text('import Foundation\nstruct AudioOutputPreference:'+policy+main)
            exe=Path(t)/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(f),'-o',str(exe)],check=True,timeout=60)
            self.assertIn('PASS',subprocess.check_output([str(exe)],text=True,timeout=10))
    def test_native_picker_and_scope(self):
        body=UI.split('private func makeAudioRoutePicker()',1)[1].split('private var audioRouteDescription',1)[0]
        self.assertIn('AVRoutePickerView(frame:',body)
        self.assertIn('prioritizesVideoDevices = false',body)
        self.assertIn('picker.delegate = self',body)
        self.assertIn('routePickerView !== airPlayRoutePicker',body)
        self.assertIn('scope == audioPreferenceScope',body)
        self.assertIn('!audioPickerTopologyChanged',body)
        self.assertIn('current != audioPickerInitial',body)
        self.assertNotIn('sendActions(',body)
        self.assertIn('receiver-\\(modeControl.selectedSegmentIndex)',UI)
        self.assertIn('self.makeAudioRoutePicker()',UI)
    def test_observation_and_fallback(self):
        body=UI.split('@objc private func airPlayAudioRouteChanged(',1)[1].split('private func resetAirPlayProgress',1)[0]
        self.assertIn('self.reloadVisibleSettings()',body)
        self.assertIn('.oldDeviceUnavailable',body)
        self.assertIn('audioPickerTopologyChanged = true',body)
        self.assertNotIn('AudioOutputPreference.save(',body)
        self.assertIn('guard !audioPickerPresented else { return }',UI)
        self.assertIn('CWL("保存当前输出")',UI)
    def test_restore_never_forces_route(self):
        handler=AUDIO.split('private func handleOutputRouteChange(',1)[1].split('private func suppressLocalMediaForCarAudio',1)[0]
        self.assertIn('remembered?.matches(uid: $0.uid, type: $0.portType.rawValue)',handler)
        self.assertIn('isPhysical && outputs.count == 1',handler)
        self.assertIn('mayLoopBackLocally, let browserRouteState',handler)
        self.assertIn('allowPhysicalSelection: allowPhysical',handler)
        self.assertIn('preferenceSaved: true',AUDIO)
        self.assertIn('removeObserver(preferenceObserver)',AUDIO)
        for token in ('overrideOutputAudioPort(', 'setActive(', 'setCategory(', 'setPreferredInput('):
            self.assertNotIn(token,handler)
    def test_localized_settings(self):
        for path in ('App/Localization/Localizable.xcstrings','docs/localization/en/Localizable.xcstrings'):
            strings=json.loads((ROOT/path).read_text())['strings']
            for label in ('音频输出','选择声音设备','系统当前输出','记忆输出','上次记忆','恢复状态','保存当前输出','清除记忆'):
                self.assertIn('en',strings[label]['localizations'])

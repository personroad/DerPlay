#!/usr/bin/env python3
"""Run production theme preference and pending Wi-Fi logic with isolated test backends.
This is not a UIKit, Keychain or network integration test."""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
vc=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
ui=(r/'App/SupportViews.swift').read_text()
def chunk(a,b): return vc[vc.index(a):vc.index(b,vc.index(a))]
# Assert real integration points before testing extracted host methods.
assert 'view.addGestureRecognizer(pan)' in vc and 'view.addGestureRecognizer(UIPinchGestureRecognizer' in vc
assert 'canvas.addGestureRecognizer(pan)' not in vc
assert 'let autoRow = SettingsRow.control(CWL("自动·音乐随动")' in vc
assert 'saved.checked = { [unowned self] in self.homeTheme == "custom" }' in vc
assert 'saved.onDelete' in vc and '选择背景图片' in vc
assert 'guard self.applyPendingConnectionSettings() else' in vc
assert 'if self.usesPendingConnectionSettings {\n                self.stageWiFiEdit' in vc
assert 'let savedDraft = preset.flatMap { pendingWiFiEdits[$0.ssid] }' in vc
assert 'name.isEnabled = editable' in vc
assert 'WiFiCredentials.save(edit.password, for: ssid)' in vc
assert 'version.text = Self.runtimeBuildIdentity.components' in vc
assert '查看投屏画面' not in chunk('private func usagePage()', 'private func httpsHelpPage()')
assert 'qr.setImage(Self.circularCodeDisplay(original)' in ui and 'PHAssetChangeRequest.creationRequestForAsset(from: image)' in ui
# Keep production computed properties and transaction functions, stub external effects.
theme=chunk('    private static let homeThemeKey', '    private var nativeArtworkWireData')
# Include the exact render decision in a fixture exposing it for exhaustive checks.
render=chunk('        let theme = homeTheme\n        let useArtwork', '        if !homeBackdropInitialized')
wifi=chunk('    private struct PendingWiFiEdit:', '    private var pendingVehicleIcon')
apply=chunk('    @discardableResult private func applyPendingConnectionSettings()', '    private func refreshCarPlayWithPendingSettings()')
fixture='''import Foundation
let NSOSStatusErrorDomain = "TestKeychain"
let errSecMissingEntitlement = -34018
func CWL(_ key: String) -> String { key }
struct WiFiPreset: Equatable { let ssid: String; var channel: UInt8; var isOpen: Bool }
enum WiFiPresetStore {
 static var values: [WiFiPreset] = []
 static var current: WiFiPreset?
 static func presets() -> [WiFiPreset] { values }
 static func selected() -> WiFiPreset? { current }
 static func upsert(ssid: String, channel: UInt8, isOpen: Bool, selectAfterSave: Bool) {
   let p = WiFiPreset(ssid:ssid,channel:channel,isOpen:isOpen)
   values.removeAll { $0.ssid == ssid }; values.append(p)
   if selectAfterSave { current=p }
 }
}
enum WiFiCredentials {
 static var secrets: [String:String] = [:]; static var fail: String?
 static func password(for ssid: String) throws -> String? { secrets[ssid] }
 static func save(_ password: String, for ssid: String) throws {
   if ssid == fail { throw NSError(domain:"test",code:1) }; secrets[ssid]=password
 }
 static func forget(_ ssid:String) throws { secrets.removeValue(forKey:ssid) }
}
enum DerPlayGlassPalette { static let themePresets = [(id:"crimson", title:"red"),(id:"ocean",title:"blue")] }
final class Host {
 var customHomeBackdrop: Data?
 var nativeArtworkImage: Bool?; var nativeArtworkData: Data?
 var running=false; var waitingForNetwork=false
 var wifiAddSavePending=false; var wifiJoinPending=false
 var canEditNextConnectionSettings=true; var canStageConnectionSettings=true
 var pendingConnectionSettings=DerPlayPendingConnectionSettings()
 var applied: WiFiPreset?; var alerts=0
 func refreshHomeBackdrop(force:Bool) {} ; func reloadVisibleSettings() {}
 func pendingSettingsChanged(reload:Bool=true) {}
 func updateVideoAspect() {} ; func refreshConnectionProfilePresentation() {}
 func log(_ s:String) {} ; func alert(_ a:String,_ b:String) { alerts += 1 }
 func applyWiFiPreset(_ p:WiFiPreset) { applied=p; WiFiPresetStore.current=p }
 func stageConnectionSetting<T:Equatable>(_ key:String,current:T,value:T,priority:Int=0,reload:Bool=true,commit:@escaping(T)->Void) {
   pendingConnectionSettings.stage(key,current:current,value:value,priority:priority,commit:commit)
 }
'''+theme+wifi+apply+'''
 func themeState() -> (String,Bool) { (homeTheme,homeMusicFollows) }
 func setTheme(_ id:String) { selectHomeTheme(id) }
 func follows(_ value:Bool) { UserDefaults.standard.set(homeTheme,forKey:Self.homeThemeKey); UserDefaults.standard.set(value,forKey:Self.homeMusicFollowsKey) }
 func renderChoice() -> (String,Data?) {
'''+render+'''
 return (renderTheme,data)
 }
 func stage(_ p:WiFiPreset,_ password:String,select:Bool) { stageWiFiEdit(p,password:password,select:select) }
 func next() -> WiFiPreset? { pendingWiFiPreset }
 func choices() -> [WiFiPreset] { editableWiFiPresets }
 func apply() -> Bool { applyPendingConnectionSettings() }
}
let defaults=UserDefaults.standard
let tk="derplay.homeTheme.v287", mk="derplay.homeMusicFollows"
// Test executable has its own ephemeral HOME; restore keys regardless.
let oldT=defaults.object(forKey:tk), oldM=defaults.object(forKey:mk)
defer { defaults.set(oldT,forKey:tk); defaults.set(oldM,forKey:mk) }
defaults.removeObject(forKey:tk); defaults.removeObject(forKey:mk)
let host=Host()
precondition(host.themeState() == ("crimson",true))
host.setTheme("ocean"); precondition(host.themeState() == ("ocean",true))
host.nativeArtworkImage=true; host.nativeArtworkData=Data([1]); host.customHomeBackdrop=Data([2])
for theme in ["ocean","custom"] {
 host.setTheme(theme)
 for music in [false,true] {
  host.follows(music)
  for active in [false,true] {
   host.running=active
   let result=host.renderChoice()
   precondition(result.0 == (music && active ? "artwork":theme))
   precondition(result.1 == (music && active ? Data([1]):theme == "custom" ? Data([2]):nil))
  }
 }
}
// Migration from old explicit preset/custom does not unexpectedly turn music on.
defaults.removeObject(forKey:mk); defaults.set("ocean",forKey:tk)
precondition(host.themeState() == ("ocean",false))
defaults.set("custom",forKey:tk); precondition(host.themeState() == ("custom",false))
defaults.set("automatic",forKey:tk); precondition(host.themeState() == ("custom",true))
// Same SSID + password-only changes must still require refresh.
let a=WiFiPreset(ssid:"A",channel:36,isOpen:false), b=WiFiPreset(ssid:"B",channel:44,isOpen:false)
WiFiPresetStore.values=[a]; WiFiPresetStore.current=a; WiFiCredentials.secrets=["A":"oldpassword"]
host.running=true; host.stage(a,"newpassword",select:true)
precondition(!host.pendingConnectionSettings.isEmpty && WiFiCredentials.secrets["A"] == "oldpassword")
precondition(!host.apply()); host.pendingConnectionSettings.clear()
precondition(WiFiCredentials.secrets["A"] == "oldpassword" && host.next() == a)
host.stage(a,"newpassword",select:true); host.stage(b,"bpassword",select:true)
precondition(host.next() == b && host.choices().contains(b) && WiFiPresetStore.values == [a])
host.running=false; WiFiCredentials.fail="B"
precondition(!host.apply() && !host.pendingConnectionSettings.isEmpty && host.applied == nil)
precondition(WiFiCredentials.secrets["A"] == "oldpassword" && WiFiPresetStore.values == [a])
WiFiCredentials.fail=nil; precondition(host.apply()); precondition(host.pendingConnectionSettings.isEmpty)
precondition(WiFiCredentials.secrets["A"] == "newpassword" && WiFiCredentials.secrets["B"] == "bpassword" && host.applied == b)
host.stage(b,"changedpassword",select:true); precondition(host.apply() && host.applied == b && WiFiCredentials.secrets["B"] == "changedpassword")
print("PASS: theme migration and 8 music/theme/connection combinations; staged Wi-Fi add/edit, discard, failed write compensation, retry and password-only update")
'''
with tempfile.TemporaryDirectory() as d:
    main=Path(d)/'main.swift'; exe=Path(d)/'test'; main.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(r/'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift'),str(main),'-o',str(exe)],check=True,timeout=90)
    subprocess.run([str(exe)],check=True,timeout=20)

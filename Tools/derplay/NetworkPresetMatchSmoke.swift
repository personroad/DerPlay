import Foundation
@main struct NetworkPresetMatchSmoke {
 static func main() {
  let suite = "R247-" + UUID().uuidString
  let d = UserDefaults(suiteName: suite)!
  defer { d.removePersistentDomain(forName: suite) }
  var n = 0
  func check(_ condition: @autoclosure () -> Bool) { precondition(condition()); n += 1 }
  var s = DerPlayNetworkInspectionState()
  check(s.presetMatch(names: []) == .checking)
  let a = s.beginRead(); _ = s.finishRead(a, ssid: nil, bssid: nil)
  check(s.presetMatch(names: ["Car"]) == .identityUnavailable)
  let b = s.beginRead(); _ = s.finishRead(b, ssid: "Car", bssid: nil)
  check(s.presetMatch(names: nil) == .presetsUnavailable)
  check(s.presetMatch(names: []) == .unmatched)
  check(s.presetMatch(names: ["car", "Car "]) == .unmatched)
  check(s.presetMatch(names: ["Car"]) == .nameMatched)
  let c = s.beginRead(); _ = s.finishRead(c, ssid: "é", bssid: nil)
  check(s.presetMatch(names: ["e\u{301}"]) == .unmatched)
  s.updateWiFiPath(false); check(s.presetMatch(names: ["é"]) == .checking)
  check(WiFiPresetStore.inspectionNames(d) == [])
  d.set("Legacy", forKey: "wifiSSID")
  check(WiFiPresetStore.inspectionNames(d) == ["Legacy"])
  check(d.object(forKey: "wifiPresets.v1") == nil && d.object(forKey: "selectedWiFiPreset") == nil)
  d.set(Data([0xff]), forKey: "wifiPresets.v1")
  check(WiFiPresetStore.inspectionNames(d) == nil)
  let data = try! JSONEncoder().encode([WiFiPreset(ssid: "Saved", channel: 36, isOpen: false)])
  d.set(data, forKey: "wifiPresets.v1")
  check(WiFiPresetStore.inspectionNames(d) == ["Saved"])
  check(d.data(forKey: "wifiPresets.v1") == data && d.string(forKey: "wifiSSID") == "Legacy")
  print("NetworkPresetMatchSmoke: \(n)/\(n) PASS")
 }
}

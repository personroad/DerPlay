#!/usr/bin/env python3
"""Actual legacy browser JSON and display defaults migration; no iOS UI claim."""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
h=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
for retired in ('iconSizeControl','screenIconSizePage','editPhysicalWidth','configureIconWidthMenu','selectedIconWidthMM','screenIcons','图标大小'):
    assert retired not in h, retired
plan=h[h.index('    private func planDisplay('):h.index('    private func refreshScreenMenu')]
assert 'screen?.iconWidthMM' not in plan
assert plan.count('let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM')==9
assert 'let iconWidth = ProjectionDisplayCompatibility.defaultWidthPhysicalMM' in plan
assert 'config.widthPhysicalMM = plan.physicalWidthMM' in h
fixture=r'''import Foundation
func CWL(_ text: String, _ args: [String] = []) -> String { text }
struct BrowserDisplay {
    let width: Int, height: Int, refreshHz: Int
    let devicePixelRatio: Double, supportsH265: Bool?
    let screenWidth: Int?, screenHeight: Int?
}
let suite = "DerPlay259-" + UUID().uuidString
let d = UserDefaults(suiteName: suite)!
defer { d.removePersistentDomain(forName: suite) }
let store = DisplaySettingsStore(defaults: d)
for width in [125,200,250,300,875] {
    d.set(width,forKey:"widthPhysicalMM")
    d.set(30,forKey:"displayMaxFPS")
    let loaded = store.load()
    precondition(loaded.frameRateIndex==1 && d.object(forKey:"widthPhysicalMM")==nil)
}
let legacyJSON = #"[{"width":2210,"height":1080,"devicePixelRatio":2,"refreshHz":60,"supportsH265":true,"lastUsed":0,"profileKey":"screen:540x1105@200","iconWidthMM":875}]"#
let list = try JSONDecoder().decode([CarScreen].self,from:Data(legacyJSON.utf8))
precondition(list.count==1 && list[0].width==2210 && list[0].height==1080 && list[0].supportsH265==true && list[0].key=="screen:540x1105@200")
let missing = legacyJSON.replacingOccurrences(of: ",\"supportsH265\":true", with: "")
let unknown = try JSONDecoder().decode([CarScreen].self,from:Data(missing.utf8))
precondition(unknown[0].supportsH265 == nil)
let encoded = try JSONEncoder().encode(list)
let object = try JSONSerialization.jsonObject(with: encoded) as! [[String:Any]]
precondition(object[0]["iconWidthMM"]==nil)
print("PASS: all five retired widths removed on settings load; legacy browser JSON retains raster, identity and H.265 without icon override")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture);exe=p.with_name('test')
    subprocess.run(['swiftc','-swift-version','5',str(r/'App/CarScreenStore.swift'),str(r/'Modules/DerPlayCore/Sources/DerPlayCore/DisplaySettingsStore.swift'),str(r/'Modules/DerPlayCore/Sources/DerPlayCore/ProjectionConfigurationPolicy.swift'),str(p),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

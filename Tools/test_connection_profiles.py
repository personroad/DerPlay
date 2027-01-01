#!/usr/bin/env python3
"""Exercise production Foundation snapshot and persistence. UIKit/real hardware require iOS."""
from pathlib import Path
import subprocess, tempfile, re
root=Path(__file__).resolve().parents[1]
model=root/'App/DerPlay/Services/DerPlayConnectionProfiles.swift'
vc=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
# Derive persisted raw mode IDs from the actual enum, not a manually shortened fixture.
body=vc.split('private enum HeadUnitOutput: Int {',1)[1].split('static let menuOrder:',1)[0]
ids=[]; previous=-1
for line in body.splitlines():
    if not line.strip().startswith('case '): continue
    for spec in line.strip()[5:].split(','):
        part=spec.strip().split('='); previous=int(part[1]) if len(part)==2 else previous+1; ids.append(previous)
assert len(ids)==len(set(ids)) and 201 in ids and 206 in ids
swift=r'''
import Foundation
func check(_ value: Bool, _ description: String) { if !value { fatalError(description) } }
func rejects(_ action: () throws -> Void) { do { try action(); fatalError("expected failure") } catch {} }
let suite = "DerPlay.Profile.Test."+UUID().uuidString
let d = UserDefaults(suiteName:suite)!
defer { d.removePersistentDomain(forName:suite) }
let store=DerPlayConnectionProfileStore(defaults:d)
let id=UUID().uuidString, unrelated=UUID().uuidString
let net=DerPlayConnectionSnapshot.Network(ssid:"fixture-network",channel:36,isOpen:false)
let otherNet=DerPlayConnectionSnapshot.Network(ssid:"other",channel:149,isOpen:true)
func snap(_ n:DerPlayConnectionSnapshot.Network?=net) throws -> DerPlayConnectionSnapshot {
 try DerPlayConnectionSnapshot.capture(d,network:n,ninebotSelections:["":id,".5inch":"",".7inch":""])
}
let privateKeys=["wifiPassword","duckToken","certificate","mfiPrivateKey","carScreens","wifiPresets.v1","ninebot.vehicle.selection","motoplayCanvas.7","derplay.automotiveEasyConn.savedInvitationAddress","derplay.automotiveEasyConn.sentProfiles","deviceCapabilities","diagnosticLog","motorcycleIP-test-password"]
for k in privateKeys { d.set("SECRET-FIXTURE",forKey:k) }
d.set(id,forKey:"antBMSPeripheral"); d.set("ant",forKey:"bmsFamily."+id); d.set("shared",forKey:"bmsFamily."+unrelated)
let modes:[Int]=MODEIDS
var assertions=0
for mode in modes {
 d.set(mode,forKey:"headUnitOutputV2"); d.set(1,forKey:"connectionMode"); d.set(true,forKey:"videoOutputEnabled")
 d.set(325,forKey:"widthPhysicalMM"); d.set(60,forKey:"displayMaxFPS"); d.set("h264",forKey:"videoCodec"); d.set("16:9",forKey:"displayAspectRatio")
 d.set([1,2,3,4],forKey:"carPlayViewArea.\(mode)"); d.set(0,forKey:"carPlayInstrumentAudioChannel.\(mode)")
 d.set("10.0.0.1",forKey:"motorcycleIP-test"); d.set(9888,forKey:"videoOutputPort")
 let captured=try snap(); let values=try captured.decodedValues()
 check(values["headUnitOutputV2"] as? Int == mode,"mode retained")
 check(values["widthPhysicalMM"] == nil && captured.screenIcons.isEmpty,"retired width excluded")
 check(privateKeys.allSatisfy{values[$0]==nil},"private settings excluded")
 check(values["bmsFamily."+unrelated]==nil,"inactive BMS family excluded")
 d.set(30,forKey:"displayMaxFPS"); d.set("h265",forKey:"videoCodec"); d.set("new",forKey:"receiverName")
 check(!captured.matches(try snap()),"dirty state")
 try captured.apply(to:d)
 check(d.object(forKey:"receiverName")==nil,"absent preference removed")
 check(captured.matches(try snap()),"roundtrip equality mode \(mode)")
 check(privateKeys.allSatisfy{d.string(forKey:$0)=="SECRET-FIXTURE"},"shared data untouched")
 check(d.string(forKey:"bmsFamily."+unrelated)=="shared","other BMS preserved")
 assertions += 9
}
// Old width settings are ignored without invalidating old saved profiles.
var legacyWidth = try snap()
legacyWidth.values["widthPhysicalMM"] = try DerPlayConnectionSnapshot.encode(875)
legacyWidth.screenIcons = ["obsolete-screen": 333]
d.set(125,forKey:"widthPhysicalMM")
check(legacyWidth.matches(try snap()),"old width must not dirty profile")
try legacyWidth.apply(to:d)
check(d.object(forKey:"widthPhysicalMM")==nil,"old width never restored")
// Old generic snapshots remain readable but cannot reactivate the removed observer.
let legacyKeys = [0,1,201,203,204,205,206].map { "handlebarBluetooth.\($0).volume" }
for key in legacyKeys { d.set(true,forKey:key) }
d.set(true,forKey:"handlebarBluetooth.51.volume"); d.set(true,forKey:"handlebarBluetooth.201.volume")
var migrated = try snap()
for key in legacyKeys { check(migrated.values[key]==nil,"legacy capture excluded"); migrated.values[key]=try DerPlayConnectionSnapshot.encode(true) }
try migrated.apply(to:d)
for key in legacyKeys { check(d.object(forKey:key)==nil,"legacy apply removed"); d.set(true,forKey:key) }
DerPlayConnectionSnapshot.removeRetiredGenericHandlebarPreferences(from:d)
check(legacyKeys.allSatisfy{d.object(forKey:$0)==nil},"startup cleanup")
check(d.bool(forKey:"handlebarBluetooth.51.volume") && d.object(forKey:"handlebarBluetooth.201.volume")==nil,"dedicated retained and CarLink retired")
d.set("old-screen",forKey:"carScreenDefault")
var oldScreen = try snap()
check(oldScreen.values["carScreenDefault"]==nil,"screen selection capture excluded")
oldScreen.values["carScreenDefault"] = try DerPlayConnectionSnapshot.encode("old-screen")
check(oldScreen.matches(try snap()),"old screen selection not dirty")
try oldScreen.apply(to:d)
check(d.object(forKey:"carScreenDefault")==nil,"old screen selection not restored")
// Retired overlay preferences must not be captured or reactivated by legacy profiles.
let retiredOverlayKeys = DerPlayConnectionSnapshot.retiredBMSOverlayKeys
for key in retiredOverlayKeys { d.set(true,forKey:key) }
var oldOverlay = try snap()
for key in retiredOverlayKeys {
 check(oldOverlay.values[key]==nil,"overlay capture excluded")
 oldOverlay.values[key]=try DerPlayConnectionSnapshot.encode(true)
}
check(oldOverlay.matches(try snap()),"old overlay not dirty")
try oldOverlay.apply(to:d)
check(retiredOverlayKeys.allSatisfy{d.object(forKey:$0)==nil},"old overlay preferences cannot return")
check(d.string(forKey:"antBMSPeripheral")==id,"BMS device retained")
let a=try snap(); try store.add(name:"车辆 A",summary:"A",snapshot:a)
let aid=try store.load().activeID!; d.set(30,forKey:"displayMaxFPS")
let b=try snap(otherNet); try store.add(name:"车辆 B",summary:"B",snapshot:b,activate:false)
let bid=try store.load().profiles.last!.id
check(try store.load().activeID==aid,"copy not selected")
rejects{try store.add(name:"车辆 a",summary:"",snapshot:a)}
rejects{try store.rename(aid,name:" ")}
try store.rename(aid,name:"车辆 C"); check(try store.load().active?.name=="车辆 C","rename persistence")
try store.update(aid,summary:"changed",snapshot:a)
let previous=try snap(otherNet)
var appliedNetwork=otherNet
var applications=0
rejects { try store.activate(bid,validate:{_ in throw DerPlayProfileError.missing},capture:{try snap(otherNet)},apply:{_ in applications+=1}) }
check(applications==0,"stale references rejected before apply")
rejects { try store.activate(aid,validate:{_ in},capture:{previous},apply:{ s in
 try s.apply(to:d); appliedNetwork=s.network!; applications+=1
 if applications==1 { throw DerPlayProfileError.unavailable }
}) }
check(previous.matches(try snap(appliedNetwork)),"rollback settings and external selection")
check(try store.load().activeID==aid,"rollback selection")
try store.activate(bid,validate:{_ in},capture:{try snap(appliedNetwork)},apply:{s in try s.apply(to:d); appliedNetwork=s.network!})
check(try store.load().activeID==bid && b.matches(try snap(appliedNetwork)),"successful switch")
let reopened=DerPlayConnectionProfileStore(defaults:UserDefaults(suiteName:suite)!)
check(try reopened.load().activeID==bid,"reopen persisted selection")
try store.remove(bid); check(try store.load().activeID==nil,"delete selected resets")
var bad=a; bad.values["wifiPassword"]=try DerPlayConnectionSnapshot.encode("secret")
rejects{try bad.apply(to:d)}
bad=a; bad.values["displayMaxFPS"]=try DerPlayConnectionSnapshot.encode(999)
rejects{try bad.apply(to:d)}
let good=try store.load(); var future=good; future.version=2
let futureData=try JSONEncoder().encode(future); d.set(futureData,forKey:DerPlayConnectionProfileStore.key)
rejects{try store.add(name:"X",summary:"",snapshot:a)}
check(d.data(forKey:DerPlayConnectionProfileStore.key)==futureData,"future record untouched")
let corrupt=Data([0,1,2]); d.set(corrupt,forKey:DerPlayConnectionProfileStore.key)
rejects{try store.save(good)}; check(d.data(forKey:DerPlayConnectionProfileStore.key)==corrupt,"corrupt record untouched")
print("PASS: \(modes.count) raw mode IDs; \(assertions) mode roundtrip/privacy assertions; add/update/rename/copy/delete, active persistence, validation/rollback and schema protection")
'''.replace('MODEIDS',str(ids))
with tempfile.TemporaryDirectory() as t:
    p=Path(t)/'main.swift';p.write_text(swift);binary=Path(t)/'test'
    subprocess.run(['swiftc',str(model),str(p),'-o',str(binary)],check=True,timeout=90)
    subprocess.run([str(binary)],check=True,timeout=45)
for token in ['configureSettingsControls(installActions: false)','canRestoreConnectionProfile','validate: validateConnectionProfile','profile.snapshot.matches','WiFiPresetStore.upsert','profileNavigation = navigation','connectionProfiles.remove(id)','connectionProfiles.rename(id','activate: false','connectionProfiles.update(id','nativeButtonConfiguration(prominent: true)']:
    assert token in vc, token
assert 'DerPlayConnectionProfiles.swift' in (root/'DerPlay.xcodeproj/project.pbxproj').read_text()
assert 'homeControlModeTapButton.accessibilityHint = matched ? CWL("已收藏") : CWL("未保存修改")' in vc
assert 'homeControlModeTapButton.addAction(UIAction { [weak self] _ in self?.openConnectionProfiles() }' in vc
assert 'derPlayShell.updateConnectionProfileTitle(profile.name)' in vc
print('PASS: static host wiring, persistent native sheet, profile text entry and Xcode source membership (not UIKit execution)')
# Build293: preserve rich subtitle rows without the nonexistent UIKit member.
ui=(root/'App/DerPlay/UI/SettingsUI.swift').read_text()
assert 'content.attributedSecondaryText' not in ui
assert 'subtitleLabel.attributedText = subtitle' in ui
assert 'installRichText(in: cell, row: row, content: content, subtitle: richSubtitle)' in ui
assert 'row.attributedSubtitle = ' in vc
assert 'cell.accessibilityValue = subtitle.string' in ui
print('PASS: profile rich subtitle uses UILabel and preserves accessible row text (source checks)')

#!/usr/bin/env python3
"""Exercise production Foundation snapshot and persistence. UIKit/real hardware require iOS."""
from pathlib import Path
import subprocess, tempfile, re, sys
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
let a=try snap(); let aid=try store.add(name:"车辆 A",summary:"A",snapshot:a)
check(try store.load().activeID==nil,"library add never activates")
try store.applyTarget(.init(profileID:aid,snapshot:a),validate:{_ in},capture:{a},apply:{try $0.apply(to:d)})
 d.set(30,forKey:"displayMaxFPS")
let b=try snap(otherNet); try store.add(name:"车辆 B",summary:"B",snapshot:b)
let bid=try store.load().profiles.last!.id
check(try store.load().activeID==aid,"copy not selected")
rejects{try store.add(name:"车辆 a",summary:"",snapshot:a)}
rejects{try store.rename(aid,name:" ")}
try store.rename(aid,name:"车辆 C"); check(try store.load().active?.name=="车辆 C","rename persistence")
try store.update(aid,summary:"changed",snapshot:a)
let previous=try snap(otherNet)
var appliedNetwork=otherNet
var applications=0
rejects { try store.applyTarget(.init(profileID:bid,snapshot:b),validate:{_ in throw DerPlayProfileError.missing},capture:{try snap(otherNet)},apply:{_ in applications+=1}) }
check(applications==0,"stale references rejected before apply")
rejects { try store.applyTarget(.init(profileID:aid,snapshot:a),validate:{_ in},capture:{previous},apply:{ s in
 try s.apply(to:d); appliedNetwork=s.network!; applications+=1
 if applications==1 { throw DerPlayProfileError.unavailable }
}) }
check(previous.matches(try snap(appliedNetwork)),"rollback settings and external selection")
check(try store.load().activeID==aid,"rollback selection")
try store.applyTarget(.init(profileID:bid,snapshot:b),validate:{_ in},capture:{try snap(appliedNetwork)},apply:{s in try s.apply(to:d); appliedNetwork=s.network!})
check(try store.load().activeID==bid && b.matches(try snap(appliedNetwork)),"successful switch")
let reopened=DerPlayConnectionProfileStore(defaults:UserDefaults(suiteName:suite)!)
check(try reopened.load().activeID==bid,"reopen persisted selection")
try store.remove(bid); check(try store.load().activeID==nil,"delete selected resets")
var bad=a; bad.values["wifiPassword"]=try DerPlayConnectionSnapshot.encode("secret")
rejects{try bad.apply(to:d)}
bad=a; bad.values["displayMaxFPS"]=try DerPlayConnectionSnapshot.encode(999)
rejects{try bad.apply(to:d)}
// Connection manager reuses the library and never overwrites saved records for a new draft.
let initial=try snap(); let originalLibrary=try store.load()
let draft=try initial.newConnectionDefaults(localOutput:0,standardTier:1)
let dv=try draft.decodedValues()
check(dv["headUnitOutputV2"] as? Int == 0 && dv["videoOutputEnabled"] as? Bool == false,"new local default")
check(dv["displayResolutionTier"] as? Int == 1 && dv["displayMaxFPS"] as? Int == 0 && dv["videoCodec"] as? String == "auto" && dv["displaySizeMode"] as? Int == 0,"new display defaults")
check(draft.network==initial.network && draft.ninebotSelections==initial.ninebotSelections,"shared references retained")
check(dv.keys.allSatisfy{!$0.hasPrefix("carPlayViewArea.") && !$0.hasPrefix("derplay.dockPosition")},"new geometry and dock default")
var projected=initial
try projected.setDraftPreference("videoCodec","auto"); try projected.setDraftPreference("displayMaxFPS",0)
rejects{try projected.setDraftPreference("wifiPassword","SECRET")}
check(try snap().matches(initial),"projection never writes working settings")
let pendingID=try store.add(name:"Deferred",summary:"draft",snapshot:projected)
check(try store.load().activeID==originalLibrary.activeID,"save deferred does not select")
try store.update(pendingID,summary:"draft 2",snapshot:projected)
check(try store.load().activeID==originalLibrary.activeID,"update deferred does not select")
try store.applyTarget(.init(profileID:nil,snapshot:draft),validate:{_ in},capture:{initial},apply:{try $0.apply(to:d)})
check(try store.load().activeID==nil,"new connection detached from saved ID")
check(try store.load().profiles.contains(where:{$0.id==pendingID}),"new connection keeps saved profiles")
check(try store.load().profiles.filter{$0.id != pendingID}==originalLibrary.profiles,"old profiles unchanged")
let beforeFailure=try snap(); let beforeLibrary=try store.load()
var failOnce=true
rejects{try store.applyTarget(.init(profileID:nil,snapshot:initial),validate:{_ in},capture:{beforeFailure},apply:{ snapshot in try snapshot.apply(to:d); if failOnce {failOnce=false;throw DerPlayProfileError.invalid} })}
check(try snap().matches(beforeFailure),"new connection rollback")
check(try store.load().activeID==beforeLibrary.activeID && store.load().profiles==beforeLibrary.profiles,"new connection rollback keeps library")
print("PASS: new connection defaults, pure draft projection, deferred save/update and new-draft rollback")
// Test production draft + immutable target + library transaction, not a mock of those types.
let runningBaseline = try snap()
let runningID = try store.add(name:"Running",summary:"running",snapshot:runningBaseline)
try store.applyTarget(.init(profileID:runningID,snapshot:runningBaseline),validate:{_ in},capture:{runningBaseline},apply:{try $0.apply(to:d)})
var otherDraft = DerPlayConnectionDraft(profileID: nil, snapshot: try runningBaseline.newConnectionDefaults(localOutput:0,standardTier:1))
try otherDraft.edit { $0.network = otherNet; try $0.setDraftPreference("headUnitOutputV2", 1) }
let untouched = otherDraft.snapshot
rejects { try otherDraft.edit { try $0.setDraftPreference("displayMaxFPS",999) } }
rejects { try otherDraft.edit { try $0.setDraftPreference("wifiPassword","SECRET") } }
check(otherDraft.snapshot == untouched,"invalid draft edit atomic")
let savedOtherID = try store.saveDraft(otherDraft,name:"Other",summary:"other")
otherDraft.saved(as:savedOtherID)
check(try store.load().activeID==runningID,"save-as does not activate")
check(try snap().matches(runningBaseline),"save-as leaves live preferences")
let stagedTarget = otherDraft.target
var queue = DerPlayPendingConnectionSettings()
var legacyCommits=0
queue.stage("wholeConnection",current:Optional<DerPlayConnectionTarget>.none,value:Optional(stagedTarget)){_ in legacyCommits+=1}
try otherDraft.edit { try $0.setDraftPreference("headUnitOutputV2",206); try $0.setDraftPreference("displayMaxFPS",60) }
_ = try store.saveDraft(otherDraft,summary:"other changed")
check(try store.load().profiles.first{$0.id==savedOtherID}!.snapshot.matches(otherDraft.snapshot),"update writes only the other profile")
check(try store.load().activeID==runningID && snap().matches(runningBaseline),"running unaffected by other edits and save")
check(queue.value("wholeConnection",fallback:Optional<DerPlayConnectionTarget>.none)==stagedTarget,"pending copy does not follow subsequent edits/save")
check(stagedTarget.snapshot.matches(untouched),"target is immutable")
queue.clear()
check(try queue.isEmpty && legacyCommits==0 && snap().matches(runningBaseline),"cancel only clears pending")
check(try store.load().profiles.first{$0.id==savedOtherID}!.snapshot.matches(otherDraft.snapshot),"cancel preserves saved data")
queue.stage("wholeConnection",current:Optional<DerPlayConnectionTarget>.none,value:Optional(stagedTarget)){_ in legacyCommits+=1}
var targetNetwork=runningBaseline.network
var targetApplications=0
rejects { try store.applyTarget(stagedTarget,validate:{_ in throw DerPlayProfileError.missing},capture:{runningBaseline},apply:{_ in targetApplications+=1}) }
check(targetApplications==0 && !queue.isEmpty,"preflight failure keeps target and runtime")
var failTargetOnce=true
rejects { try store.applyTarget(stagedTarget,validate:{_ in},capture:{runningBaseline},apply:{ snapshot in
 try snapshot.apply(to:d); targetNetwork=snapshot.network; targetApplications+=1
 if failTargetOnce { failTargetOnce=false; throw DerPlayProfileError.invalid }
}) }
check(try snap(targetNetwork).matches(runningBaseline) && store.load().activeID==runningID,"failed apply rollback")
check(queue.value("wholeConnection",fallback:Optional<DerPlayConnectionTarget>.none)==stagedTarget,"failed apply keeps exact target")
try store.applyTarget(stagedTarget,validate:{_ in},capture:{runningBaseline},apply:{ snapshot in try snapshot.apply(to:d); targetNetwork=snapshot.network })
check((try snap(targetNetwork)).matches(stagedTarget.snapshot),"refresh applies exact staged snapshot, not new saved revision")
check((try store.load()).activeID==nil,"changed saved revision cannot label the applied old snapshot")
queue.clear()
let newestTarget=otherDraft.target
try store.applyTarget(newestTarget,validate:{_ in},capture:{try snap(targetNetwork)},apply:{ snapshot in try snapshot.apply(to:d); targetNetwork=snapshot.network })
check(try store.load().activeID==savedOtherID && snap(targetNetwork).matches(newestTarget.snapshot),"matching revision activates correct ID")
try store.remove(savedOtherID)
try store.applyTarget(newestTarget,validate:{_ in},capture:{try snap(targetNetwork)},apply:{ snapshot in try snapshot.apply(to:d); targetNetwork=snapshot.network })
check((try store.load()).activeID==nil,"deleted source record not resurrected")
check(legacyCommits==0,"full-snapshot path never invokes control commit closures")
// Mode-to-mode draft switching is scoped to the independent copy, not defaults.
let beforeModeLoop=try snap(targetNetwork)
for mode in modes {
 var isolated=DerPlayConnectionDraft(profileID:nil,snapshot:beforeModeLoop)
 try isolated.edit { try $0.setDraftPreference("headUnitOutputV2",mode); try $0.setDraftPreference("derplay.dockPosition.\(mode)","left") }
 let freeze=isolated.target
 try isolated.edit { try $0.setDraftPreference("derplay.dockPosition.\(mode)","right") }
 check((try freeze.snapshot.decodedValues())["derplay.dockPosition.\(mode)"] as? String == "left","frozen per-mode setting")
 check((try snap(targetNetwork)).matches(beforeModeLoop),"no live write for mode \(mode)")
}
print("PASS: isolated draft/save/stage/cancel/apply/rollback, deleted/edited source and \(modes.count) mode-scoped copy checks")

// Preserve a v1 record without the new optional editor metadata.
let oldData = try JSONEncoder().encode(beforeModeLoop)
check((try JSONDecoder().decode(DerPlayConnectionSnapshot.self, from:oldData)).matches(beforeModeLoop),"legacy v1 snapshot decodes")
var scoped = DerPlayConnectionDraft(profileID:nil,snapshot:try beforeModeLoop.newConnectionDefaults(localOutput:0,standardTier:1))
let local = DerPlayConnectionSnapshot.modeScope(rawMode:0,browser:false,presetID:nil)
let browser = DerPlayConnectionSnapshot.modeScope(rawMode:0,browser:true,presetID:nil)
check(local != browser,"local and browser independent despite same raw ID")
try scoped.edit { try $0.setDraftPreference("displayMaxFPS",60); try $0.setDraftPreference("derplay.dockPosition.0","left") }
try scoped.edit { try $0.selectMode(from:local,to:browser,rawMode:0,browser:true,presetID:nil) }
check((try scoped.snapshot.decodedValues())["displayMaxFPS"]==nil,"new browser uses native defaults, not local FPS")
check((try scoped.snapshot.decodedValues())["derplay.dockPosition.0"]==nil,"browser dock independent")
try scoped.edit { try $0.setDraftPreference("displayMaxFPS",30); try $0.setDraftPreference("videoOutputPort",9899) }
let browserTarget=scoped.target
try scoped.edit { try $0.selectMode(from:browser,to:local,rawMode:0,browser:false,presetID:nil) }
check((try scoped.snapshot.decodedValues())["displayMaxFPS"] as? Int==60,"local remembered")
check((try scoped.snapshot.decodedValues())["derplay.dockPosition.0"] as? String=="left","local dock restored")
check((try scoped.snapshot.decodedValues())["videoOutputPort"]==nil,"browser port not transferred")
let persistedBank=try JSONDecoder().decode(DerPlayConnectionSnapshot.self,from:JSONEncoder().encode(scoped.snapshot))
check(persistedBank.editorMatches(scoped.snapshot),"bank persists in profile schema")
var corruptBank=persistedBank
corruptBank.modePreferences=["browser":["wifiPassword":try DerPlayConnectionSnapshot.encode("secret")]]
rejects { _ = try corruptBank.decodedValues() }
var invalidScope=persistedBank; invalidScope.modePreferences=["bad-scope":[:]]
rejects { _ = try invalidScope.decodedValues() }
check((try browserTarget.snapshot.decodedValues())["displayMaxFPS"] as? Int==30,"frozen target remains unchanged")
let preModes = try snap(targetNetwork)
for raw in modes where raw != 0 {
 var isolated = scoped.snapshot
 let scope=DerPlayConnectionSnapshot.modeScope(rawMode:raw,browser:false,presetID:nil)
 try isolated.selectMode(from:local,to:scope,rawMode:raw,browser:false,presetID:nil)
 check((try isolated.decodedValues())["displayMaxFPS"]==nil,"mode \(raw) has independent defaults")
 try isolated.setDraftPreference("displayMaxFPS",30)
 try isolated.selectMode(from:scope,to:local,rawMode:0,browser:false,presetID:nil)
 check((try isolated.decodedValues())["displayMaxFPS"] as? Int==60,"mode \(raw) preserves local value")
 try isolated.selectMode(from:local,to:scope,rawMode:raw,browser:false,presetID:nil)
 check((try isolated.decodedValues())["displayMaxFPS"] as? Int==30,"mode \(raw) remembers explicit value")
}
check((try snap(targetNetwork)).matches(preModes),"all mode transitions remain value-only")
var presetsDraft = scoped.snapshot
let p1=DerPlayConnectionSnapshot.modeScope(rawMode:nil,browser:false,presetID:"fixture-a")
let p2=DerPlayConnectionSnapshot.modeScope(rawMode:nil,browser:false,presetID:"fixture-b")
try presetsDraft.selectMode(from:local,to:p1,rawMode:0,browser:false,presetID:"fixture-a")
try presetsDraft.setDraftPreference("displayMaxFPS",30)
try presetsDraft.selectMode(from:p1,to:p2,rawMode:0,browser:false,presetID:"fixture-b")
check((try presetsDraft.decodedValues())["displayMaxFPS"]==nil,"imported preset scopes independent")
try presetsDraft.selectMode(from:p2,to:p1,rawMode:0,browser:false,presetID:"fixture-a")
check((try presetsDraft.decodedValues())["displayMaxFPS"] as? Int==30,"imported preset previous value restored")
// Legacy raster and dedicated mapping migration must remain snapshot-only.
var rasterDraft=DerPlayConnectionDraft(profileID:nil,snapshot:scoped.snapshot)
try rasterDraft.edit {
 try $0.setDraftPreference("derplay.genericEasyConn.canvas.203", 1)
 try $0.setDraftPreference("derplay.genericEasyConn.canvas.204", 2)
 try $0.setDraftPreference("derplay.automotiveEasyConn.canvas", 2)
 try $0.setDraftPreference("handlebarBluetooth.51.action.up", "custom-existing")
}
let frozenRaster=rasterDraft.target
let beforeMigration=try snap(targetNetwork)
try rasterDraft.edit {
 try $0.setDraftPreference("displayResolutionTier", 2)
 try $0.retireLegacyRaster(.init(key:"derplay.genericEasyConn.canvas.203",automaticValue:6))
 try $0.migrateLegacyHandlebarActions(prefix:"handlebarBluetooth.51.",actions:["up":"legacy-up","down":"legacy-down"])
}
let migratedRasterValues=try rasterDraft.snapshot.decodedValues()
check(migratedRasterValues["derplay.genericEasyConn.canvas.203"] as? Int == 6,"shared raster reset")
check(migratedRasterValues["derplay.genericEasyConn.canvas.204"] as? Int == 2,"fixed compatibility raster unchanged")
check(migratedRasterValues["derplay.automotiveEasyConn.canvas"] as? Int == 2,"unrelated automotive raster unchanged")
check(migratedRasterValues["handlebarBluetooth.51.action.up"] as? String == "custom-existing","explicit dedicated mapping preserved")
check(migratedRasterValues["handlebarBluetooth.51.action.down"] as? String == "legacy-down","missing legacy mapping migrated")
check((try frozenRaster.snapshot.decodedValues())["derplay.genericEasyConn.canvas.203"] as? Int == 1,"frozen target unchanged")
try rasterDraft.edit { try $0.retireLegacyRaster(.init(key:"derplay.automotiveEasyConn.canvas",automaticValue:8)); try $0.retireLegacyRaster(nil) }
check((try rasterDraft.snapshot.decodedValues())["derplay.automotiveEasyConn.canvas"] as? Int == 8,"automotive reset")
let migrationCheckpoint=rasterDraft.snapshot
for raw in [0,1,201,203,204,205,206] {
 rejects { try rasterDraft.edit { try $0.setDraftPreference("displayResolutionTier",0); try $0.migrateLegacyHandlebarActions(prefix:"handlebarBluetooth.\(raw).",actions:["up":"legacy"]) } }
 check(rasterDraft.snapshot == migrationCheckpoint,"retired mapping rejected atomically")
}
rejects { try rasterDraft.edit { try $0.retireLegacyRaster(.init(key:"wifiPassword",automaticValue:0)) } }
check(rasterDraft.snapshot == migrationCheckpoint,"unrelated raster key rejected")
check((try snap(targetNetwork)).matches(beforeMigration),"migration never writes live preferences")
print("PASS: legacy raster and dedicated mapping migration, fixed compatibility and frozen target preservation")
var cache=DerPlayConnectionDraftCache()
let oldToken=scoped.token, cacheID=UUID()
cache.retain(scoped,at:.current(cacheID))
check(cache.resume(.new)==nil && cache.resume(.saved(cacheID))==nil,"draft keyed by route and saved ID")
var resumed=cache.resume(.current(cacheID))!
check(resumed.token != oldToken && resumed.snapshot.editorMatches(scoped.snapshot) && resumed.isDirty,"resume changes token and retains dirty snapshot")
cache.retain(resumed,at:.new); cache.discard(.new)
check(cache.resume(.new)==nil,"discard removes only temporary draft")
cache.retain(resumed,at:.saved(cacheID)); cache.removeProfile(cacheID)
check(cache.resume(.saved(cacheID))==nil,"deleted profile has no orphan draft")
resumed.saved(as:cacheID); cache.retain(resumed,at:.saved(cacheID))
check(cache.resume(.saved(cacheID))==nil,"clean saved draft not retained")
// Test read-only Wi-Fi projection against real isolated UserDefaults, not UIKit/Keychain.
let wifiSuite="DerPlay.Profile.Wifi."+UUID().uuidString
let wifi=UserDefaults(suiteName:wifiSuite)!
defer { wifi.removePersistentDomain(forName:wifiSuite) }
wifi.set("legacy",forKey:"wifiSSID"); wifi.set(36,forKey:"wifiChannel")
let legacy=WiFiPresetStore.inspectionPresets(wifi)!
check(legacy.count==1 && legacy[0].ssid=="legacy" && WiFiPresetStore.inspectionSelected(in:legacy,defaults:wifi)?.channel==36,"legacy read-only Wi-Fi")
check(wifi.object(forKey:"wifiPresets.v1")==nil && wifi.object(forKey:"selectedWiFiPreset")==nil,"inspection did not migrate or select")
let shared=[WiFiPreset(ssid:"A",channel:36,isOpen:false),WiFiPreset(ssid:"B",channel:149,isOpen:true)]
let sharedData=try JSONEncoder().encode(shared)
wifi.set(sharedData,forKey:"wifiPresets.v1"); wifi.set("B",forKey:"selectedWiFiPreset")
check(WiFiPresetStore.inspectionSelected(in:WiFiPresetStore.inspectionPresets(wifi)!,defaults:wifi)?.ssid=="B","inspection selected existing reference")
check(wifi.data(forKey:"wifiPresets.v1")==sharedData && wifi.string(forKey:"selectedWiFiPreset")=="B","no network metadata write")
wifi.set(Data([1,2,3]),forKey:"wifiPresets.v1")
check(WiFiPresetStore.inspectionPresets(wifi)==nil && wifi.data(forKey:"wifiPresets.v1")==Data([1,2,3]),"corrupt network records fail closed")
print("PASS: \(modes.count-1) independent mode scopes plus local/browser and two imported presets; v1 compatibility, bank privacy, draft cache/token/discard and read-only Wi-Fi inspection")

// Repeated lifecycle on the actual model. The fake defaults and cache are isolated.
let stressLive = try snap(targetNetwork)
let stressLibrary = try store.load()
var stressDraft = DerPlayConnectionDraft(profileID:nil,snapshot:try stressLive.newConnectionDefaults(localOutput:0,standardTier:1))
var stressCache = DerPlayConnectionDraftCache()
let stressID = try store.saveDraft(stressDraft,name:"Stress",summary:"")
stressDraft.saved(as:stressID)
var stressQueue = DerPlayPendingConnectionSettings()
for i in 0..<1000 {
    try stressDraft.edit { try $0.setDraftPreference("displayMaxFPS",i % 2 == 0 ? 30 : 60); try $0.setDraftPreference("receiverName","stress-\(i)") }
    let frozen = stressDraft.target
    let token = stressDraft.token
    stressQueue.stage("wholeConnection",current:Optional<DerPlayConnectionTarget>.none,value:Optional(frozen)){_ in fatalError("draft commit")}
    stressCache.retain(stressDraft,at:.saved(stressID))
    stressDraft = stressCache.resume(.saved(stressID))!
    check(stressDraft.token != token && stressDraft.target == frozen,"stress draft resume \(i)")
    try stressDraft.edit { try $0.setDraftPreference("receiverName","edit-\(i)") }
    check((try frozen.snapshot.decodedValues())["receiverName"] as? String == "stress-\(i)","stress frozen \(i)")
    check(stressQueue.value("wholeConnection",fallback:Optional<DerPlayConnectionTarget>.none)==frozen,"stress pending \(i)")
    stressQueue.clear()
    if i % 50 == 0 {
        _ = try store.saveDraft(stressDraft,summary:"")
        check(try store.load().activeID == stressLibrary.activeID,"stress save cannot activate")
        check((try snap(targetNetwork)).matches(stressLive),"stress save cannot apply")
    }
}
check((try snap(targetNetwork)).matches(stressLive),"stress runtime unchanged")
try store.remove(stressID)
check(try store.load().profiles == stressLibrary.profiles && store.load().activeID == stressLibrary.activeID,"stress library isolation")
var duplicateLibrary=try store.load()
if let first=duplicateLibrary.profiles.first { duplicateLibrary.profiles.append(first); rejects { try store.save(duplicateLibrary) } }
print("PASS: 1000 edit/freeze/cache/cancel cycles; 20 library updates; unchanged live settings and original library; duplicate-ID write rejected")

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
    subprocess.run(['swiftc',str(model),str(root/'App/WiFiPresetStore.swift'),str(root/'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift'),str(p),'-o',str(binary)],check=True,timeout=90)
    subprocess.run([str(binary)],check=True,timeout=45)
for token in ['configureSettingsControls(installActions: false)','canRestoreConnectionProfile','validate: validateConnectionProfile','saved.snapshot.matches','WiFiPresetStore.upsert','profileNavigation = navigation','connectionProfiles.remove(profile.id)','connectionProfiles.rename(profile.id','connectionProfiles.add(name: name, summary: latest.summary, snapshot: latest.snapshot)','connectionProfiles.saveDraft(draft','nativeButtonConfiguration(prominent: true)']:
    assert token in vc, token
assert 'DerPlayConnectionProfiles.swift' in (root/'DerPlay.xcodeproj/project.pbxproj').read_text()
assert 'homeControlModeTapButton.accessibilityHint = matched && pendingConnectionSettings.isEmpty ? CWL("已保存的连接") : CWL("未保存修改")' in vc
assert 'homeControlModeTapButton.addAction(UIAction { [weak self] _ in self?.openHomeSettings(connectionOnly: true) }' in vc
assert 'derPlayShell.updateConnectionProfileTitle(displayedConnectionName ?? liveMode)' in vc
print('PASS: static host wiring, persistent native sheet, profile text entry and Xcode source membership (not UIKit execution)')
# Build293: preserve rich subtitle rows without the nonexistent UIKit member.
ui=(root/'App/DerPlay/UI/SettingsUI.swift').read_text()
assert 'content.attributedSecondaryText' not in ui
assert 'subtitleLabel.attributedText = subtitle' in ui
assert 'installRichText(in: cell, row: row, content: content, subtitle: richSubtitle)' in ui
assert 'row.attributedSubtitle = ' in vc
assert 'cell.accessibilityValue = subtitle.string' in ui
print('PASS: profile rich subtitle uses UILabel and preserves accessible row text (source checks)')

# Both entry points use one editor; Save never consumes or commits the pending queue.
assert 'private func openConnectionLayer() { openConnectionProfiles() }' in vc
assert 'navigation.pushViewController(connectionEditorPage(), animated: true)' in vc
assert 'let editor = rootSettingsPage(connectionOnly: true)' in vc
projection=vc.split('private func captureConnectionEditorSnapshot()',1)[1].split('private func saveEditorConnection(',1)[0]
assert 'pendingConnectionSettings.stagedKeys' in projection and 'setDraftPreference' in projection
assert 'pendingConnectionSettings.take()' not in projection and 'UserDefaults.standard.set' not in projection and 'applyPendingConnectionSettings()' not in projection
assert 'pendingWiFiEdits.isEmpty' in projection and 'throw DerPlayProfileError.unavailable' in projection
assert 'connectionProfiles.saveDraft(draft, name: name' in vc
assert 'try openConnectionDraft(.current(id))' in vc
assert 'row.onContextMenu =' in vc and 'contextMenuConfigurationForRowAt' in ui
print('PASS: unified editor, original brand artwork, fail-closed draft projection and context-menu wiring (source checks)')

# The independent editor must not call the original restore or flush path.
open_saved=vc.split('private func openSavedConnection(',1)[1].split('private func validateConnectionProfileReferences(',1)[0]
assert 'try openConnectionDraft(.saved(id)) { .init(profileID: id, snapshot: profile.snapshot) }' in open_saved
assert 'try openConnectionDraft(.new) { .init(profileID: nil, snapshot: draft) }' in open_saved
for prohibited in ('canRestoreConnectionProfile','activateConnectionProfile(', 'beginUnsaved(', 'flushConnectionProfilePreferences(', 'UserDefaults.standard.set(', 'stop(reason:'):
    assert prohibited not in open_saved, prohibited
save=vc.split('private func saveEditorConnection(',1)[1].split('private func draftOutputChoice(',1)[0]
assert 'guard var draft = detachedConnectionDraft' in save and 'connectionProfiles.saveDraft(' in save
for prohibited in ('flushConnectionProfilePreferences(', 'applyConnectionProfile(', 'stageConnectionSetting(', 'pendingConnectionSettings.clear(', 'connectionProfiles.activate(', 'UserDefaults.standard.set('):
    assert prohibited not in save, prohibited
ui_edit=vc.split('private func editDetachedConnection(',1)[1].split('private func connectionEditorPage(',1)[0]
assert 'draft.edit(change)' in ui_edit and 'pendingConnectionSettings.stage("wholeConnection"' in ui_edit
assert 'UserDefaults.standard.set' not in ui_edit and 'applyConnectionProfile(' not in ui_edit and 'stop(reason:' not in ui_edit
assert 'WiFiPresetStore.inspectionPresets()' in ui_edit
assert 'protectedDevicePage' in ui_edit
assert 'if let draft = detachedConnectionDraft { return detachedConnectionSections(draft) }' in vc
assert 'if let target = wholeConnectionTarget { return applyWholeConnectionTarget(target) }' in vc
apply_target=vc.split('private func applyWholeConnectionTarget(',1)[1].split('private func withConnectionProfileRollback(',1)[0]
assert apply_target.index('guard !running, !waitingForNetwork') < apply_target.index('try restoreConnectionTarget(target)') < apply_target.index('pendingConnectionSettings.clear()')
restore_target=vc.split('private func restoreConnectionTarget(',1)[1].split('private func applyWholeConnectionTarget(',1)[0]
assert restore_target.index('guard !running, !waitingForNetwork, profileDeviceOperationsIdle') < restore_target.index('validateConnectionProfileReferences(') < restore_target.index('withConnectionProfileRollback') < restore_target.index('connectionProfiles.applyTarget(')
assert 'pendingConnectionSettings.take()' not in apply_target
stage_gate=vc.split('private var canStageWholeConnection:',1)[1].split('private func captureConnectionProfile(',1)[0]
assert 'antBMS.canStageConnectionPreferences' in stage_gate and 'profileDeviceOperationsIdle' not in stage_gate
assert 'var canStageConnectionPreferences: Bool { !bmsClient.isConfirmingSelection && !bmsClient.isScanning }' in (root/'App/ANTBMSController.swift').read_text()
print('PASS: static detached editor entry, no runtime writes on save, explicit frozen target, stopped-only application and BMS stage guard')

# No sender connection entry can fall through to direct live controls.
current=vc.split('private func connectionEditorPage()',1)[1].split('private func refreshConnectionEditorHeader()',1)[0]
assert 'try captureConnectionEditorSnapshot()' in current and 'try openConnectionDraft(.current(id))' in current
assert 'connectionDraftUnavailable = true' in current
assert 'if connectionDraftUnavailable || modeControl.selectedSegmentIndex == 1' in vc
assert 'connectionDraftCache.retain(draft, at: entry)' in vc and 'connectionDraftCache.resume(entry)' in vc
assert 'snapshot.selectMode(from:' in vc and 'draftVehicleIcon(UUID)' in vc
assert 'let select = !referenceOnly &&' in vc and 'self.wifiListPage(referenceOnly: true)' in vc
apply_profile=vc.split('private func applyConnectionProfile(',1)[1].split('private func restoreConnectionTarget(',1)[0]
assert 'WiFiPresetStore.select(network.ssid)' in apply_profile and 'WiFiPresetStore.upsert' not in apply_profile
validate=vc.split('private func validateConnectionProfileReferences(',1)[1].split('private func applyConnectionProfile(',1)[0]
assert 'current.channel == network.channel, current.isOpen == network.isOpen' in validate
assert 'WiFiCredentials.password(for: network.ssid)' in validate
print('PASS: sender routes use draft or fail closed; device management explicitly protected; saved Wi-Fi references never upsert shared metadata')

# Ordinary preferences are no longer constructed in sender device pages.
operations=vc.split('private func deviceOutputOperationsPage()',1)[1].split('private func headUnitConnectionSections(',1)[0]
assert 'headUnitConnectionSections(includePreferences: false)' in operations
assert 'rows: @autoclosure () -> [SettingsRow]' in operations and 'include ? rows() : []' in operations
policy=vc.split('private func sharedRasterPreference(',1)[1].split('private func retireLegacyGenericEasyConnRaster(for',1)[0]
assert 'profile.usesGenericEasyConnMedia' in policy and 'AutomotiveEasyConnAdapter.Canvas.autoMatch.rawValue' in policy and 'EasyConnGenericCanvas.autoMatch.rawValue' in policy
assert 'try $0.retireLegacyRaster(preference)' in ui_edit
assert 'viewAreaPage(calibrationOnly: self.modeControl.selectedSegmentIndex == 1)' in ui_edit
assert 'if calibrationOnly && !canRestoreConnectionProfile' in vc and 'let preferences = calibrationOnly ? []' in vc
handlebar=vc.split('private func detachedHandlebarPage(',1)[1].split('private func handlebarSystemVolumeSection()',1)[0]
assert 'guard permitsLegacyHandlebar(for: mode)' in handlebar and 'if mode == .zeehoAE6' in handlebar
assert 'migrateLegacyHandlebarActions' in handlebar and 'UserDefaults.standard' not in handlebar and 'handlebarBluetooth.update' not in handlebar
print('PASS: shared raster policy, sender device-only controls and dedicated-only draft handlebar wiring')

# The library cannot select a new or updated record without the one apply transaction.
model_text = model.read_text()
assert 'activate: Bool' not in model_text and 'func beginUnsaved(' not in model_text and 'func activate(' not in model_text
assert 'library.activeID = profile.id' not in model_text and 'library.activeID = id' not in model_text
assert model_text.count('library.activeID = library.profiles.first') == 1
assert 'key == pendingKey(nameField)' in projection and 'key == pendingKey(videoOutputPortField)' in projection
assert 'try draft.setDraftPreference(preference, port)' in projection
staging=vc.split('private func stageDetachedConnection(',1)[1].split('private func detachedConnectionSections(',1)[0]
assert staging.index('view.endEditing(true)') < staging.index('let draft = detachedConnectionDraft') < staging.index('let target = draft.target')
https_sender=vc.split('private func httpsCredentialPage()',1)[1].split('private func updateDuckDNS()',1)[0]
assert 'if modeControl.selectedSegmentIndex == 1 { return httpsCredentialPage() }' in vc
assert 'canRestoreConnectionProfile' in https_sender and 'HTTPSConfiguration.saveSecret' in https_sender
assert 'onLeave' not in https_sender and 'pendingField(' not in https_sender and 'HTTPSConfiguration.domain =' not in https_sender.replace('HTTPSConfiguration.domain ==','') and 'HTTPSConfiguration.mode =' not in https_sender.replace('HTTPSConfiguration.mode ==','')
assert '.info(CWL("域名"), HTTPSConfiguration.domain)' in https_sender
assert 'guard modeControl.selectedSegmentIndex != 1, connectionSettingsEditable' in vc
assert 'HTTPSConfiguration.domain == certificateDomain' in vc and 'self.canRestoreConnectionProfile && HTTPSConfiguration.mode == .duckDNS' in vc
assert 'connectionRefreshRecovery == nil && modeControl.selectedSegmentIndex != 1' in vc
assert '(values["videoOutputEnabled"] as? Bool ?? true)' in vc
print('PASS: library has one activation path; sender HTTPS shared credentials, legacy text migration, stage flush and browser default source checks')

# Historical imports are device/library operations, not ordinary draft setters.
# Check the actual callback boundary after permission/download awaits, not just the page guard.
qr = vc.split('private var offersInstrumentQRImport: Bool',1)[1].split('private func discoverGenericEasyConn()',1)[0]
assert 'connectionSettingsEditable && !wifiJoinPending && !wifiAddSavePending' in qr
qr_apply = vc.split('private func applyInstrumentQR(',1)[1].split('private func fillInstrumentWiFi(',1)[0]
assert qr_apply.index('guard offersInstrumentQRImport, outputMode == output') < qr_apply.index('UserDefaults.standard.set')
legacy = vc.split('private func vehiclePresetsPage()',1)[1].split('private func deviceOutputOperationsPage()',1)[0]
for signature in ('private func deleteVehiclePreset(', 'private func importVehiclePresetFile(', 'private func confirmVehiclePreset('):
    body = legacy.split(signature,1)[1].split('\n    }',1)[0]
    assert 'guard connectionSettingsEditable else' in body, signature
confirm = legacy.split('private func confirmVehiclePreset(',1)[1].split('@objc private func vehiclePresetUpdateSwitchChanged()',1)[0]
assert confirm.index('guard let self, self.connectionSettingsEditable else') < confirm.index('vehiclePresetStore.install')
update = legacy.split('private func checkForVehiclePresetUpdates()',1)[1]
assert 'guard automaticVehiclePresetUpdate.isOn, connectionSettingsEditable,' in update
assert update.index('let package = try await VehiclePresetDownload.download(candidate)') < update.index('self.connectionSettingsEditable,', update.index('let package = try await VehiclePresetDownload.download(candidate)')) < update.index('self.vehiclePresetStore.install')
assert 'if changed, self.connectionSettingsEditable {' in update
record = vc.split('private func applyAutomotiveProfile(',1)[1].split('private func restoreAutomotiveProfile(',1)[0]
assert record.index('guard connectionSettingsEditable, !wifiJoinPending') < record.index('record.restorePreferences()')
print('PASS: historical QR, preset import/update/delete and sent-record callbacks retain stopped transaction guards')

# The existing connection-profiles CI gate also runs the field inventory and refresh recovery coordinator.
subprocess.run([sys.executable, str(root/"Tools/audit_connection_field_coverage.py")], check=True, timeout=30)
subprocess.run([sys.executable, str(root/"Tools/test_connection_refresh_recovery.py")], check=True, timeout=100)

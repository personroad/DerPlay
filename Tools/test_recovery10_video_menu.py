#!/usr/bin/env python3
"""Execute the actual automotive display branch and raw cache; no Apple runtime."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
h=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
def part(a,b):
 i=h.index(a,h.index('private func planDisplay('));return h[i:h.index(b,i)]
legacy=part('            if profile.isGenericEasyConn {','            let learned = profile.motoplaySourceCanvas')
autoBranch=part('        if genericEasyConn, followsCarScreen, legacyGenericEasyConnRaster == nil {','        if let raster = reportedRaster {')
manualBranch=part('        if !followsCarScreen, let ratio = selectedAspectRatio {','        // R518 automatic local geometry')
fpsBranch=part('        if genericEasyConn {\n            let automotive =','        let hasReportedFPS')
legacyRaster=h[h.index('    private var legacyGenericEasyConnRaster:'):h.index('    private func retireLegacyGenericEasyConnRaster()')]
branch=legacy

profile=(r/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
profile=profile[profile.index('enum MotorcycleProfile:'):profile.index('    private var derPlayDefinition:')]+'}\n'
cache=(r/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift').read_text()
auto=(r/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift').read_text()
# Use actual automotive Canvas and resolvedCanvas functions; rest of automotive transport is irrelevant.
canvas=auto[auto.index('    public static func fittedSourceCanvas('):auto.index('    public func mediaPolicy(')]
# Fall back to preset as when no older aligned record exists; old alignment behavior is separately tested.
fixture='import Foundation\n'+(r/'Modules/DerPlayCore/Sources/DerPlayCore/ProjectionConfigurationPolicy.swift').read_text()+profile+cache+'''
struct AutomotiveEasyConnAdapter {
 static let negotiatedWidthKey = "r10.fixture.legacyW", negotiatedHeightKey = "r10.fixture.legacyH"

'''+canvas+'''
}
struct DisplayPlan { let width:Int; let height:Int; let fps:Int; let codec:Codec; let physicalWidthMM:Int; var usesRequestedFullAreas=false; var rawFPS:Int?=nil }
enum Codec { case h264 }
extension MotorcycleProfile {
 var isAutomotiveEasyConn:Bool { self == .automotiveEasyConn }
 var isGenericEasyConn:Bool { [.easyConnGeneric,.easyConnGenericLegacy,.easyConnGenericAuto].contains(self) }
}
struct Field { var text:String? }
struct ProjectionVideoFormat { let width:Int; let height:Int; let fps:Int }
enum Mode:Equatable { case browser, carLife, motorcycle(MotorcycleProfile); var motorcycleProfile:MotorcycleProfile? { if case .motorcycle(let p)=self {return p};return nil } }
struct ReceiverConfiguration { static func fixedDisplaySize(area:Int,ratio:ProjectionConfigurationPolicy.AspectRatio,maxWidth:Int,maxHeight:Int)->(Int,Int){ProjectionConfigurationPolicy.fixedDisplaySize(area:area,ratio:ratio,maxWidth:maxWidth,maxHeight:maxHeight)} }
typealias HeadUnitOutput = Mode
struct Host {
 var easyConnCurrentRequest: ProjectionVideoFormat?
 var automotiveCanvas: AutomotiveEasyConnAdapter.Canvas = .autoMatch
 var selectedResolutionTier: ProjectionConfigurationPolicy.ResolutionTier = .standard
 var automotiveFPS=30
 var automotiveAutomaticFPS=false, genericEasyConnAutomaticFPS=false
 var genericEasyConnCanvas: EasyConnGenericCanvas = .autoMatch
 func genericEasyConnCanvas(for mode: HeadUnitOutput) -> EasyConnGenericCanvas { genericEasyConnCanvas }
 var genericEasyConnFPSLimit=30
 var ssidField:Field
 var followsCarScreen=true
 var selectedAspectRatio:ProjectionConfigurationPolicy.AspectRatio? = .init(width:16,height:9)
 var outputMode:Mode { Mode.motorcycle(profile) }
 var profile:MotorcycleProfile = .easyConnGeneric
'''+legacyRaster+'''
 func genericNativeCodecDecision()->(codec:Codec,reason:String) { (.h264,"baseline") }
 func plan(_ profile:MotorcycleProfile)->DisplayPlan? {
 var host=self;host.profile=profile;return host.planCurrent()
 }
 func planCurrent()->DisplayPlan? { let icon=200
 let genericEasyConn=profile.usesGenericEasyConnMedia
 if !genericEasyConn {
'''+legacy+'''
 return nil
 }
 let cap=ProjectionConfigurationPolicy.fallbackRaster(tier:selectedResolutionTier)
 let capArea=cap.width*cap.height
 var (width,height)=(cap.width,cap.height),usesRequestedFullAreas=false
 var reportedRaster:(width:Int,height:Int)?
'''+autoBranch+'''
 if let raster=reportedRaster {(width,height)=(raster.width,raster.height)}
'''+manualBranch+'''
 var rawFPS:Int?;var fps=30
'''+fpsBranch+'''
 return DisplayPlan(width:width,height:height,fps:fps,codec:.h264,physicalWidthMM:icon,usesRequestedFullAreas:usesRequestedFullAreas,rawFPS:rawFPS)
 }
}
let network=UUID().uuidString
var h=Host(ssidField:.init(text:network))
let profileValue=MotorcycleProfile.automotiveEasyConn
precondition(h.plan(profileValue)!.width==1280 && h.plan(profileValue)!.height==720 && !h.plan(profileValue)!.usesRequestedFullAreas)
for (w,ht,fps,ew,eh,valid) in [(1080,2340,0,1080,2340,true),(2017,757,59,2016,752,true),(4097,301,90,1280,720,false),(160,160,24,1280,720,false)] {
 EasyConnGenericCanvasMemory.save(width:w,height:ht,ssid:network,rawRequest:true)
 EasyConnGenericCanvasMemory.saveRequestedFPS(fps,ssid:network)
 let p=h.plan(profileValue)!
 precondition(p.width==ew && p.height==eh && p.rawFPS==(valid && fps>0 ? fps:nil) && p.fps==30 && p.usesRequestedFullAreas==valid)
 h.automotiveCanvas = .hd; let manual=h.plan(profileValue)!
 precondition(manual.width==1280 && manual.height==720 && !manual.usesRequestedFullAreas && manual.rawFPS==nil)
 h.automotiveCanvas = .autoMatch
}
EasyConnGenericCanvasMemory.saveRequestedFPS(nil,ssid:network)
precondition(h.plan(profileValue)!.rawFPS==nil)
h.ssidField.text=UUID().uuidString
precondition(!h.plan(profileValue)!.usesRequestedFullAreas)
precondition(h.plan(.cfmoto700MT)==nil)
for p in MotorcycleProfile.allCases { precondition(p.usesGenericEasyConnMedia == (p == .automotiveEasyConn || p == .easyConnGeneric)) }
h.ssidField.text=network
EasyConnGenericCanvasMemory.save(width:1080,height:2340,ssid:network,rawRequest:true)
EasyConnGenericCanvasMemory.saveRequestedFPS(53,ssid:network)
EasyConnGenericCanvasMemory.save(width:1024,height:600,ssid:network)
let generic=h.plan(.easyConnGeneric)!
precondition(generic.width==1080 && generic.height==2340 && generic.rawFPS==53 && generic.usesRequestedFullAreas)
// Old compatibility choices no longer affect the generic reply/planner.
// This is a storage/planner fixture, not evidence of a device accepting that raster.
EasyConnGenericCanvasMemory.saveEffectiveRaster(width:1080,height:2340,requestedWidth:1080,requestedHeight:2340,ssid:network)
for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
 let exact=h.plan(mode)!; precondition(exact.width==1080 && exact.height==2340)
}
for fps in [1,15,24,25,29,30,53,60] {
 EasyConnGenericCanvasMemory.saveRequestedFPS(fps,ssid:network)
 for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
  h.automotiveAutomaticFPS=true; h.automotiveFPS=60
  h.genericEasyConnAutomaticFPS=true; h.genericEasyConnFPSLimit=60
  let p=h.plan(mode)!; precondition(p.fps==fps && p.rawFPS==fps)
 }
}
EasyConnGenericCanvasMemory.saveRequestedFPS(53,ssid:network)
h.genericEasyConnAutomaticFPS=false; h.genericEasyConnFPSLimit=30
h.automotiveAutomaticFPS=false
h.automotiveFPS=60; precondition(h.plan(.automotiveEasyConn)!.fps==53)
h.automotiveFPS=30
// A manual raster must not disable an independently selected automatic rate.
h.automotiveAutomaticFPS=true; h.automotiveFPS=60; h.automotiveCanvas = .hd
precondition(h.plan(.automotiveEasyConn)!.width==1280 && h.plan(.automotiveEasyConn)!.fps==53)
h.automotiveAutomaticFPS=false; h.automotiveFPS=30; h.automotiveCanvas = .autoMatch
h.genericEasyConnAutomaticFPS=true; h.genericEasyConnFPSLimit=60; h.genericEasyConnCanvas = .hd
precondition(h.plan(.easyConnGeneric)!.width==1280 && h.plan(.easyConnGeneric)!.fps==53)
h.genericEasyConnAutomaticFPS=false; h.genericEasyConnFPSLimit=30; h.genericEasyConnCanvas = .autoMatch
EasyConnGenericCanvasMemory.saveEffectiveRaster(width:240,height:240,requestedWidth:1080,requestedHeight:2340,ssid:network)
precondition(EasyConnGenericCanvasMemory.effectiveRaster(ssid:network,requestedWidth:1080,requestedHeight:2340)==nil)
EasyConnGenericCanvasMemory.save(width:1024,height:600,ssid:network,rawRequest:true)
precondition(h.plan(.easyConnGeneric)!.width==1024 && h.plan(.easyConnGeneric)!.height==600)

for legacy in [MotorcycleProfile.easyConnGenericLegacy,.easyConnGenericAuto] {
 let p=h.plan(legacy)!; precondition(p.width==1024 && p.height==600 && p.rawFPS==nil && !p.usesRequestedFullAreas)
}
EasyConnGenericCanvasMemory.save(width:65535,height:1,ssid:network,rawRequest:true)
precondition(h.plan(.easyConnGeneric)!.width==1280 && h.plan(.easyConnGeneric)!.rawFPS==nil)
h.genericEasyConnCanvas = .hd
precondition(h.plan(.easyConnGeneric)!.width==1280 && h.plan(.easyConnGeneric)!.height==720)
h.genericEasyConnCanvas = .autoMatch; h.automotiveCanvas = .autoMatch
h.automotiveAutomaticFPS=true; h.automotiveFPS=60
h.genericEasyConnAutomaticFPS=true; h.genericEasyConnFPSLimit=60
EasyConnGenericCanvasMemory.save(width:1080,height:2340,ssid:network,rawRequest:true)
EasyConnGenericCanvasMemory.saveRequestedFPS(24,ssid:network)
h.easyConnCurrentRequest = .init(width:2340,height:1080,fps:0)
for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
 let p=h.plan(mode)!; precondition(p.width==2340 && p.height==1080 && p.rawFPS==nil && p.fps==60)
}
h.easyConnCurrentRequest = .init(width:2340,height:1080,fps:25)
for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
 let p=h.plan(mode)!; precondition(p.width==2340 && p.height==1080 && p.rawFPS==25 && p.fps==25)
}
h.genericEasyConnCanvas = .hd; h.automotiveCanvas = .hd
for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
 let p=h.plan(mode)!; precondition(p.width==1280 && p.height==720 && p.fps==25)
}
h.genericEasyConnCanvas = .autoMatch;h.automotiveCanvas = .autoMatch
h.followsCarScreen=false
for mode in [MotorcycleProfile.automotiveEasyConn,.easyConnGeneric] {
 for tier in ProjectionConfigurationPolicy.ResolutionTier.allCases {
  h.selectedResolutionTier=tier
  for ratio in ProjectionConfigurationPolicy.aspectRatios {
   h.selectedAspectRatio=ratio
   let p=h.plan(mode)!,cap=ProjectionConfigurationPolicy.fallbackRaster(tier:tier)
   let e=ProjectionConfigurationPolicy.fixedDisplaySize(area:cap.width*cap.height,ratio:ratio,maxWidth:3840,maxHeight:3840)
   precondition((p.width,p.height)==e && !p.usesRequestedFullAreas)
  }
 }
}
print("PASS: actual common ratio/tier branch for both generic entries, legacy and current evidence preserved")
print("PASS: current negotiated raster beats history; zero FPS never inherits stale report; manual raster retained")
print("PASS: generic scope uses raw valid bounded raster, legacy/auto dedicated variants retain existing canvas")
print("PASS: automotive actual auto/manual PXC-compatible raster branch, raw FPS/transport FPS separation, cache scope and media profile isolation")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
# Scope and retirement guards for the two actual callback paths.
n=(r/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
assert 'profile.usesGenericEasyConnMedia ? { [weak self] format, isCurrent in' in n
assert 'onGenericH264Request: profile.usesGenericEasyConnMedia ?' in n
assert h.count('self.localStartupID == startupID, self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true')==2
assert 'self.runtime.isCurrent(outputRun), isCurrent()' in n
# One current report supplies all four config fields, including nil after retirement.
block=h[h.index('        let browserAudioReport ='):h.index('        if let profile = outputMode.zeehoProfile',h.index('        let browserAudioReport ='))]
fixture2='''struct Report { let nativeMusicRate:Int?; let audioCurrentChannels:Int?; let audioMaxChannels:Int?; let supportsAAC:Bool? }
struct Config { var browserAudio:Bool; var browserMusicSampleRate:Int?; var browserMusicChannels:Int?; var browserMaximumChannels:Int?; var browserAAC48:Bool? }
func configure(_ config:inout Config,primaryViewer:Int?,reportedBrowserDisplay:Report?) {
'''+block+'''}
for enabled in [true,false] { for viewer in [nil,1] as [Int?] { for report in [nil,Report(nativeMusicRate:48000,audioCurrentChannels:2,audioMaxChannels:2,supportsAAC:true)] as [Report?] {
 var c=Config(browserAudio:enabled,browserMusicSampleRate:44100,browserMusicChannels:1,browserMaximumChannels:1,browserAAC48:false)
 configure(&c,primaryViewer:viewer,reportedBrowserDisplay:report)
 let valid=enabled && viewer != nil && report != nil
 precondition(c.browserMusicSampleRate == (valid ? 48000:nil) && c.browserMusicChannels == (valid ? 2:nil) && c.browserMaximumChannels == (valid ? 2:nil) && c.browserAAC48 == (valid ? true:nil))
}}}
print("PASS: 8 current report / viewer / mode combinations clear all stale fields")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture2);subprocess.run(['swift',str(p)],check=True)

# The unused UI mirror is gone; the current-run capability owner and declaration still exist.
c=(r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
assert 'reportedCarLifeAAC' not in h and 'onCarLifeAACCapability' not in n
assert 'self.recordAACCapability(value, sessionID: id)' in c
assert 'carLifeAACCapability' not in n
assert 'currentAACCapability(run: run) == true' in c
assert 'negotiationAACCapability == true' in c
print("PASS: CarLife current-session AAC capability retained; unused UI mirror removed (static)")

#!/usr/bin/env python3
"""Actual standard plan tail -> actual /info builder -> binary plist.
UIKit screen/settings and Darwin-dependent configuration are test fixtures.
Generic EasyConn actual plan branches are covered by test_recovery10_video_menu.
"""
from pathlib import Path
import subprocess,tempfile
from projection_contract_test_support import host_contract_imports, build_contracts
r=Path(__file__).resolve().parents[1]
h=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
dock=(r/'Tools/DerPlayDockSmoke.swift').read_text()
def part(text,a,b):
    i=text.index(a);return text[i:text.index(b,i)]
plan=part(h,'        let cap = selectedResolution()','    private func refreshScreenMenu')
choice=part(h,'    private var carLifeCanvasPreferenceKey:', '    private func planDisplay(')
plan_type=part(h,'    struct DisplayPlan:','    /// Local frames')
config=part(dock,'struct ReceiverConfiguration {','@main struct DerPlayDockSmoke')
actual=(r/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
profile=(r/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
profile=part(profile,'enum MotorcycleProfile:','    private var derPlayDefinition:')+'}\n'
audio=part(actual,'    var fixedProtocolMusicSampleRates:','    var motorcycleAddress:')+part(actual,'    var browserMusicSampleRate:','    var eryaVideoPort:')
config=config.replace(part(config,'    var nativeMusicSampleRates:','    var dockPosition:'),"    var carLifeEnabled=false, effectiveBrowserAudio=false\n    var motorcycleProfile: MotorcycleProfile? = nil\n"+audio)
config=profile+config

# Actual product assignment in configureDisplay; leave unrelated hardware reads/other profiles to existing tests.
assign=part(h,'        config.width = plan.width; config.height = plan.height','        // H.264 is the baseline')
fixture='import Foundation\n'+host_contract_imports(h)+config+r'''
// Add only configuration members used by the production plan/assignment.
typealias VideoCodec=ReceiverConfiguration.Codec
extension ReceiverConfiguration {
 static func fixedDisplaySize(area:Int,ratio:ProjectionConfigurationPolicy.AspectRatio,maxWidth:Int,maxHeight:Int)->(Int,Int) {
  ProjectionConfigurationPolicy.fixedDisplaySize(area:area,ratio:ratio,maxWidth:maxWidth,maxHeight:maxHeight)
 }
}
'''
fixture=fixture.replace('var rawFPS: Int? = nil','var rawFPS: Int? = nil\n    var usesRequestedFullAreas=false, usesReportedRaster=false',1)
fixture+=r'''
struct UIDevice { enum Idiom {case pad,phone}; static let current=UIDevice(); var userInterfaceIdiom:Idiom{.phone} }
struct Control { var selectedSegmentIndex=0 }
struct Screen { var maximumFramesPerSecond:Int; var nativeBounds = CGRect(x:0,y:0,width:1179,height:2556) }
struct Scene { var screen:Screen }
struct Window { var windowScene:Scene? }
struct View { var window:Window? }
struct Physical { var ratio:(width:Int,height:Int)?; func canvasRatio(scene:Scene?,localOnly:Bool,viewAreaIsFull:Bool)->(width:Int,height:Int)?{ratio} }
struct Field { var text:String? }
struct CarScreen { let width:Int; let height:Int; let refreshHz:Int; let supportsH265:Bool; let legacyWidthMM:Int? }
enum Mode {case browser,carLife; var motorcycleProfile:MotorcycleProfile? {nil} }
// Generic-only state is unreachable in this standard non-EasyConn fixture.
struct EasyConnGenericCanvasMemory { static func learned(ssid:String?,rawRequest:Bool)->(width:Int,height:Int)? {nil}; static func requestedFPS(ssid:String?)->Int?{nil};static func captureRaster(requestedWidth:Int,requestedHeight:Int)->(width:Int,height:Int)?{nil} }
enum AutoCanvas {case autoMatch,experimental4032;func sourceFPS(preferred:Int)->Int{preferred}}
extension MotorcycleProfile {var isAutomotiveEasyConn:Bool {self == .automotiveEasyConn}}
struct Host {
 var genericEasyConn=false, legacyGenericEasyConnRaster:(width:Int,height:Int)?
 var easyConnCurrentRequest:ProjectionVideoFormat?, automotiveCanvas=AutoCanvas.autoMatch, automotiveFPS=30, genericEasyConnFPSLimit=30, automotiveAutomaticFPS=false, genericEasyConnAutomaticFPS=false
 var outputMode=Mode.browser, isLocalCarPlayOnly=false, usesLocalPhoneAutoGeometry=false, followsCarScreen=true
 var reportedH264:Bool?=true, reportedH265:Bool?=true, reportedScreen:CarScreen?
 var carLifeCurrentRequest:ProjectionVideoFormat?
 var carLifeCanvasDirection:ProjectionConfigurationPolicy.CarLifeCanvasDirection = .report
 var selectedResolutionTier:ProjectionConfigurationPolicy.ResolutionTier = .standard
 var ssidField=Field(text:UUID().uuidString),carLifeAddressField=Field(text:"192.168.1.2")
 var orientationControl=Control(),frameRateControl=Control(),codecControl=Control()
 var selectedAspectRatio:ProjectionConfigurationPolicy.AspectRatio? = .init(width:16,height:9)
 var lightLevel=0, viewIfLoaded:View?, physicalSafeArea=Physical()
 var resolution=(width:1280,height:720)
 func selectedResolution()->(width:Int,height:Int){resolution}
'''+plan_type+choice.replace('private func acceptCarLifeRequest','private mutating func acceptCarLifeRequest')+'''
 @discardableResult mutating func record(_ w:Int,_ h:Int,_ fps:Int)->Bool{acceptCarLifeRequest(.init(width:w,height:h,fps:fps))}
 func planDisplay(for screen:CarScreen?)->DisplayPlan {
'''+plan+'''
 func native(_ plan:DisplayPlan)throws->[String:Any] {
 var config=ReceiverConfiguration()
'''+assign+'''
 config.widthPhysicalMM=plan.physicalWidthMM
 let fields=CarPlayInfoBuilder.build(config)
 let encoded=try PropertyListSerialization.data(fromPropertyList:fields,format:.binary,options:0)
 return try PropertyListSerialization.propertyList(from:encoded,options:[],format:nil) as! [String:Any]
 }
}
var count=0
for mode in [0,1,2] { // local, browser, CarLife
 for raw in [0,1,15,24,25,29,30,31,48,53,59,60,90,120] { for manualFPS in [0,1,2] { for manualCodec in [0,1,2] { for autoSize in [false,true] {
  var h=Host();h.outputMode=mode==2 ? .carLife:.browser; h.isLocalCarPlayOnly=mode==0
  h.followsCarScreen=autoSize;h.frameRateControl.selectedSegmentIndex=manualFPS;h.codecControl.selectedSegmentIndex=manualCodec
  let screen=CarScreen(width:2017,height:757,refreshHz:raw,supportsH265:true,legacyWidthMM:875)
  if mode==0 {h.viewIfLoaded=View(window:Window(windowScene:Scene(screen:Screen(maximumFramesPerSecond:raw))))}
  if mode==1 {h.reportedScreen=screen}
  if mode==2 {h.record(2017,757,raw)}
  let p=h.planDisplay(for:mode==1 ? screen:nil)
  let fitted=mode != 0 && autoSize
  precondition((p.width,p.height)==(fitted ? (2016,756):(1280,720)))
  precondition(p.usesRequestedFullAreas==(mode==2 && autoSize) && p.usesReportedRaster==(mode==1 && autoSize))
  let expectedRaw:Int?=manualFPS==0 && raw>0 ? raw:nil
  precondition(p.rawFPS==expectedRaw)
  let expectedFPS=manualFPS==1 ? 30 : manualFPS==2 ? 60 : ((1...60).contains(raw) ? raw : min(60,max(30,raw/5*5)))
  precondition(p.fps==expectedFPS)
  let exact = manualFPS==0 && (1...60).contains(raw)
  precondition(ProjectionConfigurationPolicy.supportsDisplay(width:1280,height:720,fps:p.fps,physicalWidthMM:200,usesRawFPS:exact))
  precondition(ProjectionConfigurationPolicy.supportsRequestedDisplay(width:p.width,height:p.height,fps:p.fps,physicalWidthMM:200,usesRawFPS:exact))
  let hevc=mode != 2 && manualCodec != 1
  precondition((p.codec == .h265)==hevc)
  let info=try h.native(p)
  let display=(info["displays"] as! [[String:Any]])[0]
  precondition(display["widthPhysical"] as? Int == 200)
  precondition(display["widthPixels"] as? Int==p.width && display["heightPixels"] as? Int==p.height)
  precondition(display["maxFPS"] as? Int==expectedFPS)
  precondition((info["hevcInfo"] != nil)==hevc && info["h264Info"]==nil)
  let view=(display["viewAreas"] as! [[String:Any]])[0], safe=view["safeArea"] as! [String:Any]
  for area in [view,safe] { precondition(area["widthPixels"] as? Int==p.width && area["heightPixels"] as? Int==p.height) }
  count+=1
 }}}}
}
print("PASS: \\(count) actual local/browser/CarLife standard plan to serialized native declaration combinations")

// Real local phone native display, and an explicit existing lighter fallback.
var local = Host(); local.isLocalCarPlayOnly=true; local.usesLocalPhoneAutoGeometry=true
local.viewIfLoaded=View(window:Window(windowScene:Scene(screen:Screen(maximumFramesPerSecond:60))))
let nativeLocal=local.planDisplay(for:nil)
precondition(nativeLocal.width==2556 && nativeLocal.height==1178 && nativeLocal.fps==60)
var car = Host(); car.outputMode = .carLife; car.record(1080,2210,60)
let tall=car.planDisplay(for:nil); precondition(tall.width==1080 && tall.height==2210 && tall.fps==60)
var lowCar = Host(); lowCar.outputMode = .carLife; lowCar.selectedResolutionTier = .low
precondition(lowCar.record(2560,1440,60)); let lowCarPlan=lowCar.planDisplay(for:nil)
precondition(lowCarPlan.width==1920 && lowCarPlan.height==1080)
var highCar = Host(); highCar.outputMode = .carLife; highCar.selectedResolutionTier = .high
precondition(highCar.record(2560,1440,60)); let highCarPlan=highCar.planDisplay(for:nil)
precondition(highCarPlan.width==3840 && highCarPlan.height==2160)
var highBrowser = Host(); highBrowser.outputMode = .browser; highBrowser.selectedResolutionTier = .high
let browser2K=CarScreen(width:2560,height:1440,refreshHz:60,supportsH265:true,legacyWidthMM:875)
let highBrowserPlan=highBrowser.planDisplay(for:browser2K)
precondition(highBrowserPlan.width==3840 && highBrowserPlan.height==2160)
let tallInfo=try car.native(tall); let tallDisplay=(tallInfo["displays"] as! [[String:Any]])[0]
precondition(tallDisplay["heightPixels"] as? Int==2210)
// Same session: a valid landscape report replaces a portrait report; unknown
// FPS does not borrow the former portrait FPS. An invalid later report does
// not replace the current or cached compatible canvas.
precondition(car.record(2210,1080,0))
let wide=car.planDisplay(for:nil);precondition(wide.width==2210 && wide.height==1080 && wide.rawFPS==nil)
precondition(!car.record(65535,65535,60))
let afterBad=car.planDisplay(for:nil);precondition(afterBad.width==2210 && afterBad.height==1080 && afterBad.rawFPS==nil)
car.carLifeCurrentRequest=nil
let cached=car.planDisplay(for:nil);precondition(cached.width==2210 && cached.height==1080 && cached.rawFPS==nil)
precondition(car.record(1080,2210,60))
precondition(car.record(2210,1080,-1))
let absent=car.planDisplay(for:nil);precondition(absent.width==2210 && absent.height==1080 && absent.rawFPS==nil)
car.carLifeCurrentRequest=nil
let absentCached=car.planDisplay(for:nil);precondition(absentCached.rawFPS==nil)
precondition(car.record(1080,2210,60))
print("PASS: current orientation beats cache; invalid report cannot evict valid canvas; unknown FPS does not inherit previous report")
car.lightLevel=2; let lighter=car.planDisplay(for:nil); precondition(lighter.width==1280 && lighter.height==720 && lighter.fps==30)
car.lightLevel=0; car.followsCarScreen=false; car.resolution=(2560,1440)
let manual2K=car.planDisplay(for:nil); precondition(manual2K.width==2560 && manual2K.height==1440)
print("PASS: known local physical raster, portrait CarLife 1080x2210 serialized, existing lighter fallback, manual 2K")

// Real configuration decisions + unchanged builder, not the historical stub mask.
func serializedAudio(_ cfg:ReceiverConfiguration)throws->[[String:Any]]? {
 let data=try PropertyListSerialization.data(fromPropertyList:CarPlayInfoBuilder.build(cfg),format:.binary,options:0)
 let info=try PropertyListSerialization.propertyList(from:data,options:[],format:nil) as! [String:Any]
 return info["audioFormats"] as? [[String:Any]]
}
var standard=ReceiverConfiguration();standard.audioEnabled=true
let base=try serializedAudio(standard)!
var audioCount=0
for profile in [nil]+MotorcycleProfile.allCases.map(Optional.some) {
 for mode in [0,1,2,3] { // native-only / browser / CarLife / CarLink
  if profile != nil && mode != 0 {continue}
  for rate in [nil,44100,48000] as [Int?] { for channels in [nil,1,2] as [Int?] { for evidence in [nil,true,false] as [Bool?] {
   var cfg=standard;cfg.motorcycleProfile=profile;cfg.carLifeEnabled=mode==2;cfg.usesCarLinkAAC=mode==3;cfg.effectiveBrowserAudio=mode==1
   cfg.browserMusicSampleRate=rate;cfg.browserMusicChannels=channels;cfg.browserAAC48=evidence
   let formats=try serializedAudio(cfg)!
   precondition(formats.count==base.count)
   let wire=try PropertyListSerialization.data(fromPropertyList:CarPlayInfoBuilder.build(cfg),format:.binary,options:0)
   let report=CarPlayInfoBuilder.audioDeclarationEvidence(wire)
   precondition(report.contains("102/media:out=0x"+(mode==3 ? "800000" : "c00000")))
   let isBrowser=mode==1
   let expectedAAC=mode==3 ? 0x800000 : 0xc00000
   let pcm44=channels==1 && isBrowser ? 0x400 : 0x800
   let pcm48=channels==1 && isBrowser ? 0x4000 : 0x8000
   let expectedPCM=isBrowser && rate==44100 ? pcm44 : isBrowser && rate==48000 ? pcm48 : pcm44 | pcm48
   for (original,actual) in zip(base,formats) {
    var expected=original
    if original["audioType"] as? String == "media" {
     if original["type"] as? Int == 100 {expected["audioOutputFormats"]=expectedPCM}
     if original["type"] as? Int == 102 {expected["audioOutputFormats"]=expectedAAC}
    } else if isBrowser && channels==1 && original["audioInputFormats"]==nil, let mask=original["audioOutputFormats"] as? Int {
     expected["audioOutputFormats"]=(mask & ~0x8800) | ((mask & 0x8800)>>1)
    }
    precondition(NSDictionary(dictionary:actual).isEqual(NSDictionary(dictionary:expected)))
   }
   cfg.audioEnabled=false; let disabled=try serializedAudio(cfg); precondition(disabled==nil)
   let off=try PropertyListSerialization.data(fromPropertyList:CarPlayInfoBuilder.build(cfg),format:.binary,options:0)
   precondition(CarPlayInfoBuilder.audioDeclarationEvidence(off)=="audioFormats=absent")
   audioCount+=1
  }}}
 }
}
print("PASS: \\(audioCount) actual cross-mode serialized audio declarations plus disabled audio isolation")

'''
with tempfile.TemporaryDirectory() as d:
    tmp=Path(d);p=tmp/'main.swift';p.write_text(fixture)
    geom=r/'App/DerPlay/Models/FullscreenSafeAreaGeometry.swift'
    if not __import__('sys').platform=='darwin':
        geom2=tmp/geom.name;geom2.write_text(geom.read_text().replace('import CoreGraphics',''));geom=geom2
    files=['Sources/DerPlayProtocolCore/Localization.swift','App/ProjectionDisplayCompatibility.swift','App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift','Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift','Modules/DerPlayCore/Sources/DerPlayCore/ProjectionConfigurationPolicy.swift','Modules/DerPlayCore/Sources/DerPlayCore/DisplayGeometry.swift','App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift','App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift','App/DerPlayDockPosition.swift','App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift']
    flags=build_contracts(r,tmp)
    subprocess.run(['swiftc','-swift-version','5',*flags,*[str(r/x) for x in files],str(geom),str(p),'-o',str(tmp/'test')],check=True)
    subprocess.run([str(tmp/'test')],check=True)

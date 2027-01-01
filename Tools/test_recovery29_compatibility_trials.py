#!/usr/bin/env python3
"""Production PXC capture policy + real REQ16/RLY17 byte codecs; local switch policy.
No receiver hardware, Apple audio graph, authentication or network acceptance claim.
"""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
h=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
b=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
n=(r/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
policy=h[h.index('    private var carPlayAudioChannelEnabled:'):h.index('    // Evidence uses')].replace('private var','var',1)
fallback=b.index('} else if rawGenericCanvas, options.captureCanvas == nil, legacyCaptureCanvas == nil {')
closure=b[b.index('            options.captureCanvas = { requested in',fallback):b.index('            log("亿连通用：有效原始',fallback)]
fixture='''import Foundation
struct Options { var captureCanvas: ((VideoCanvas)->VideoCanvas)? }
func capture(_ generic:Bool, _ requested:VideoCanvas)->VideoCanvas {
 var options=Options(); if generic {
'''+closure+'''
 };return options.captureCanvas?(requested) ?? requested
}
for (w,h) in [(1080,2340),(2017,757),(1920,1080),(800,386),(320,320)] {
 for enabled in [false,true] {
  var request=ByteWriter();request.u16le(UInt16(w));request.u16le(UInt16(h));request.i32le(60);request.i32le(2)
  let req=ConfigCaptureRequest(body:request.data);let c=capture(enabled,req.canvas)
  let raw = enabled && w%2==0 && h%2==0
  precondition(c.width == (raw ? w : w & ~15) && c.height == (raw ? h : h & ~15))
  precondition(c.requestedWidth==w && c.requestedHeight==h && c.requestedFps==60)
  let reply=ConfigCaptureReply(canvas:c,encoder:req.replyEncoder,supportExtendProtocol:7).message.encoded()
  var read=ByteReader(reply);let cmd=try read.i16le(), length=try read.u16le(), token=try read.i32le(), codec=try read.i32le(), width=try read.i16le(), height=try read.i16le(), ext=try read.u8()
  precondition(cmd==17 && length==9 && token==0 && codec==2 && Int(width)==c.width && Int(height)==c.height && ext==7)
 }
}
struct Host {
 enum Mode {case browser,automotiveEasyConn}
 let soundSettings:SoundSettingsStore
 var isLocalCarPlayOnly:Bool
 var outputMode:Mode
 var audioPreferenceVehicle:SoundSettingsStore.Vehicle? {outputMode == .automotiveEasyConn ? .instrument(99):nil}
'''+policy+'''
}
let key="derplay.localCarPlay.receiveAudio";let defaults=UserDefaults.standard
let old=defaults.object(forKey:key);defer { if let old { defaults.set(old,forKey:key) } else { defaults.removeObject(forKey:key) } }
let suite="r29.fixture."+UUID().uuidString;let isolated=UserDefaults(suiteName:suite)!;defer{isolated.removePersistentDomain(forName:suite)}
let store=SoundSettingsStore(defaults:isolated)
for local in [false,true] {for global in [false,true] {for vehicle in [false,true] {
 defaults.set(local,forKey:key);store.setCarPlayAudioChannelEnabled(global,for:nil);store.setCarPlayAudioChannelEnabled(vehicle,for:.instrument(99))
 precondition(Host(soundSettings:store,isLocalCarPlayOnly:true,outputMode:.browser).carPlayAudioChannelEnabled==false)
 precondition(Host(soundSettings:store,isLocalCarPlayOnly:false,outputMode:.browser).carPlayAudioChannelEnabled==global)
 precondition(Host(soundSettings:store,isLocalCarPlayOnly:false,outputMode:.automotiveEasyConn).carPlayAudioChannelEnabled==vehicle)
}}}
print("PASS: 10 actual capture reply wire combinations; 24 local/browser/automotive audio preference assertions")
'''
assert 'tryEvenGenericRaster' not in b
assert 'if rawGenericCanvas, options.captureCanvas == nil, legacyCaptureCanvas == nil' in b
assert 'profile.usesGenericEasyConnMedia' in n and 'genericEasyConnTryNativeProfile' not in n
assert 'genericCompatibilityTrial' not in h and 'derplay.easyConn.trial.' not in h
assert 'configuration.browserAudio && configuration.videoOutputPort == nil && configuration.motorcycleProfile == nil && !configuration.carLifeEnabled' in n
assert 'local == self.isLocalCarPlayOnly' in h
with tempfile.TemporaryDirectory() as d:
 p=Path(d);(p/'main.swift').write_text(fixture)
 v=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
 subprocess.run(['swiftc',str(v/'Util/ByteIO.swift'),str(v/'Link/Transport.swift'),str(v/'Protocol/MediaMessage.swift'),str(v/'Protocol/ConfigCapture.swift'),str(v/'Video/VideoTypes.swift'),str(r/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift'),str(r/'Modules/DerPlayCore/Sources/DerPlayCore/SoundSettingsStore.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)

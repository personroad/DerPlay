#!/usr/bin/env python3
"""Compile the actual browser JSON report branch and primary selection on Swift.
Uses Foundation JSONSerialization; clients/network are fixtures, not Apple runtime.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
def part(a,b):
    i=s.index(a); return s[i:s.index(b,i)]
report=part('struct BrowserDisplay:', '/// Browser page options')
branch=part('        case "display":', '        case "struggling":')
selection=part('    private func updatePrimaryDisplay(', '    private func emitTouches(')
fixture='import Foundation\nimport CoreFoundation\n'+report+r'''
func CWL(_ text:String,_ args:[String]=[])->String { text }
final class Client {
 enum Mode { case webSocket, raw }
 let id=UUID(), viewerID=UUID(), peer="fixture"
 var browserReady=true, awaitingDisplay=true, mode=Mode.webSocket, display:BrowserDisplay?
 let browserOrder:Int
 init(_ order:Int) { browserOrder=order }
}
final class Server {
 var clients:[UUID:Client]=[:], primaryBrowser:UUID?, returningViewer:UUID?
 var callMicrophone: (clientID:UUID, id:UUID)?
 var offers=0, reports:[(BrowserDisplay?,UUID?)]=[]
 var onLog:((String)->Void)?
 var onDisplay:((BrowserDisplay?,UUID?)->Void)?
 init() { onDisplay={ [weak self] d,v in self?.reports.append((d,v)) } }
 func endCallMicrophone(fallback:Bool) { callMicrophone=nil }
 func refreshAudioDemand() { offers+=1 }
 func receive(_ json:String, from client:Client) throws {
 let object=try JSONSerialization.jsonObject(with:Data(json.utf8)) as! [String:Any]
 switch "display" {
'''+branch+''' default: break
 }
 }
 func remove(_ c:Client) { clients.removeValue(forKey:c.id); updatePrimaryDisplay() }
'''+selection+r'''
}
let s=Server(), a=Client(1), b=Client(2)
s.clients[a.id]=a; s.clients[b.id]=b
func send(_ fields:String, _ c:Client=a) { try! s.receive("{"+fields+"}",from:c) }
let good = #"""
"w":1920,"h":1080,"sw":2560,"sh":1440,"dpr":1.5,"hz":120,"h264":true,"h265":false,"pcmFloat32":true,"audioRate":48000,"audioMaxChannels":8,"audioCurrentChannels":2,"aac":true,"fullscreen":true
"""#
// Ready gate and valid report, no mutation from unready client.
a.browserReady=false; send(good); precondition(a.display==nil && s.reports.isEmpty)
a.browserReady=true; send(good)
let initial=a.display!
precondition(initial.width==1920 && initial.height==1080 && initial.refreshHz==120 && initial.screenWidth==2560 && initial.screenHeight==1440 && initial.devicePixelRatio==1.5)
precondition(initial.supportsH264==true && initial.supportsH265==false && initial.pcmFloat32==true && initial.nativeMusicRate==48000 && initial.audioMaxChannels==8 && initial.audioCurrentChannels==2 && initial.supportsAAC==true && initial.fullscreen)
precondition(s.primaryBrowser==a.id && s.reports.count==1 && s.reports.last!.1==a.viewerID)
// Invalid required dimensions must not replace a valid report or call downstream.
for bad in ["true","false","1920.5","-1","8193","1e25","\"1920\"","null"] {
 send("\"w\":\(bad),\"h\":1080")
 send("\"w\":1920,\"h\":\(bad)")
 precondition(a.display==initial && s.reports.count==1, "invalid raster accepted: \(bad)")
}
// Unknown/invalid optional fields must never produce positive capability evidence.
for bad in ["true","false","1.5","1e25","\"1\"","null"] {
 send("\"w\":1920,\"h\":1080,\"sw\":\(bad),\"sh\":\(bad),\"hz\":\(bad),\"audioMaxChannels\":\(bad),\"audioCurrentChannels\":\(bad)")
 let d=a.display!; precondition(d.screenWidth==nil && d.screenHeight==nil && d.refreshHz==0 && d.audioMaxChannels==nil && d.audioCurrentChannels==nil, "invalid optional integer accepted: \(bad)")
}
for bad in ["true","false","\"48000\"","null"] {
 send("\"w\":1920,\"h\":1080,\"dpr\":\(bad),\"audioRate\":\(bad)")
 precondition(a.display!.devicePixelRatio==1 && a.display!.audioRate==nil)
}
for bad in ["1","0","1.5","\"true\"","null"] {
 send("\"w\":1920,\"h\":1080,\"h264\":\(bad),\"h265\":\(bad),\"pcmFloat32\":\(bad),\"aac\":\(bad),\"fullscreen\":\(bad)")
 let d=a.display!; precondition(d.supportsH264==nil && d.supportsH265==nil && d.pcmFloat32==nil && d.supportsAAC==nil && !d.fullscreen, "invalid bool accepted: \(bad)")
}
send(#""w":160,"h":8192,"sw":16384,"sh":160,"dpr":8,"hz":360,"audioRate":44100,"audioMaxChannels":1,"audioCurrentChannels":2"#)
let bounded=a.display!; precondition(bounded.width==160 && bounded.height==8192 && bounded.screenWidth==16384 && bounded.refreshHz==240 && bounded.devicePixelRatio==5)
precondition(bounded.nativeMusicRate==nil, "inconsistent channel report narrowed music rate")
// Independent codecs: explicit false must not be turned into unknown, and
// absent HEVC must not be inferred from positive AVC.
for h264 in ["true", "false", "null"] { for hevc in ["true", "false", "null"] {
 send("\"w\":1920,\"h\":1080,\"h264\":\(h264),\"h265\":\(hevc)")
 let expected: (String)->Bool? = { $0 == "null" ? nil : $0 == "true" }
 precondition(a.display!.supportsH264 == expected(h264) && a.display!.supportsH265 == expected(hevc))
}}
send(good); let count=s.reports.count
send(#""w":800,"h":480,"hz":59,"h264":false,"h265":true,"audioRate":44100,"audioMaxChannels":1,"audioCurrentChannels":1,"aac":false"#,b)
precondition(s.reports.count==count && s.primaryBrowser==a.id && b.display!.nativeMusicRate==44100)
s.remove(a); precondition(s.primaryBrowser==b.id && s.reports.last!.0==b.display && s.reports.last!.1==b.viewerID)
s.remove(b); precondition(s.primaryBrowser==nil && s.reports.last!.0==nil && s.reports.last!.1==nil)
print("PASS: actual JSON report validation, readiness, numeric/boolean separation, bounds, contradictory audio evidence, primary isolation and retirement")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(p),'-o',str(Path(d)/'test')],check=True)
    subprocess.run([str(Path(d)/'test')],check=True)

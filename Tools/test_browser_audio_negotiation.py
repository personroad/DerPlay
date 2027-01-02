#!/usr/bin/env python3
"""Exercise browser readiness isolation independently of user-owned declaration.
No Apple networking, CarPlay source, or actual audio hardware is simulated as a pass.
"""
from pathlib import Path
import subprocess, tempfile, sys
root = Path(__file__).resolve().parents[1]
r = (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
v = (root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
c = (root/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
def part(s, a, b):
    i = s.index(a); return s[i:s.index(b,i)]
server = part(v, '    private let audioReadinessLock', '    /// Last observed source format')
assert 'launch(configuration)' in r
assert 'startBrowserAudioPreflight' not in r
assert 'browserAudio: configuration.effectiveBrowserAudio' in r
assert 'client.audioCapable = object["audioClock"] as? Bool == true' in v
assert 'sendJSON(["type": "audioAvailability", "audio": client.usesAudioClock], to: client)' in part(v, '        case "ready":', '        case "audio":')
assert 'refreshAudioSinkReadiness()' in part(v, '    private func remove(', '    private func stopOnQueue()')
for f in ['App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html']:
    assert "m.type==='audioAvailability'" in (root/f).read_text()
fixture = r'''
import Foundation
struct ReceiverConfiguration {
    var audioEnabled=true, browserAudio=true, videoOutputPort: UInt16?=9888, secureVideoOutputPort: UInt16?=nil
    var width=800,height=480,maxFPS=30,browserPerformance=0,showTouches=false,externalMapEnabled=false
}
final class Client {
    enum Mode { case request, raw, webSocket }
    var mode:Mode = .webSocket
    var browserReady=false,audioCapable=false,usesAudioClock=false,wantsAudio=false,streamStarted=false
}
final class VideoOutputServer {
    let queue=DispatchQueue(label:"browser.fixture")
    var clients:[UUID:Client]=[:], browserAudio=false, offers:[Bool]=[], starts=0
    func refreshAudioDemand(){}
    func endCallMicrophone(fallback:Bool){}
    func sendJSON(_ object:[String:Any],to:Client){offers.append(object["audio"] as! Bool)}
    func start(port:UInt16,securePort:UInt16?,width:Int,height:Int,fps:Int,performance:Int,showTouches:Bool,
               preferredViewer:UUID?,browserAudio:Bool,configureCallbacks:@escaping(VideoOutputServer)->Void){
        queue.async { self.starts+=1;self.clients.removeAll();self.browserAudio=browserAudio;configureCallbacks(self) }
    }
    func update(_ client:Client, id:UUID, ready:Bool, capable:Bool, mode:Client.Mode = .webSocket){
        queue.sync {client.browserReady=ready;client.audioCapable=capable;client.mode=mode;clients[id]=client;refreshAudioSinkReadiness()}
    }
    func remove(_ id:UUID){queue.sync{clients.removeValue(forKey:id);refreshAudioSinkReadiness()}}
// SERVER
}
let server = VideoOutputServer(), run = UUID(), a = Client(), b = Client(), id = UUID(), bid = UUID()
server.queue.sync { server.beginAudioReadiness(run: run) }
server.update(a,id:id,ready:true,capable:true,mode:.raw);precondition(!server.currentAudioSinkReady(run:run))
server.update(a,id:id,ready:false,capable:true);precondition(!server.currentAudioSinkReady(run:run))
server.update(a,id:id,ready:true,capable:false);precondition(!server.currentAudioSinkReady(run:run))
server.update(a,id:id,ready:true,capable:true);precondition(server.currentAudioSinkReady(run:run))
server.update(b,id:bid,ready:true,capable:true);server.remove(id);precondition(server.currentAudioSinkReady(run:run))
server.remove(bid);precondition(!server.currentAudioSinkReady(run:run))
precondition(!server.currentAudioSinkReady(run:UUID()))
server.queue.sync { server.clients[id]=a; server.clients[bid]=b; a.audioCapable=true; b.audioCapable=false; a.streamStarted=false; b.streamStarted=false }
server.setInitialAudioAdmission(true)
server.queue.sync { precondition(a.usesAudioClock && !b.usesAudioClock); precondition(server.offers.sorted(by: { !$0 && $1 }) == [false,true]) }
server.setInitialAudioAdmission(false)
server.queue.sync { precondition(!a.usesAudioClock && !b.usesAudioClock); precondition(Array(server.offers.suffix(2)) == [false,false]) }
print("PASS: browser readiness isolation and per-client audio offer, no source declaration dependency")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture.replace('// SERVER',server))
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(tmp)/'test')],check=True)
    subprocess.run([str(Path(tmp)/'test')],check=True)

# Keep the existing Full gate and run the newly scoped initial-capability checks.
for check in ('test_browser_initial_preflight.py','test_browser_touch_snapshot.py','test_current_audio_evidence.py'):
    subprocess.run([sys.executable,str(root/'Tools'/check)],check=True)

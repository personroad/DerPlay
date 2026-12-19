#!/usr/bin/env python3
"""Execute actual host preflight and browser readiness code with recording endpoints.
No Apple networking, CarPlay source, or actual audio hardware is simulated as a pass.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
r = (root/'App/NativeReceiver.swift').read_text()
v = (root/'App/VideoOutputServer.swift').read_text()
c = (root/'App/ReceiverConfiguration.swift').read_text()
def part(s, a, b):
    i = s.index(a); return s[i:s.index(b,i)]
state = part(c, 'struct BrowserAudioNegotiation', 'struct ReceiverConfiguration')
server = part(v, '    private let audioReadinessLock', '    /// Last observed source format')
preflight = part(r, '    private func startBrowserAudioPreflight(', '    private func startExternalAudioPreflight(').replace('private func ', 'func ')
assert 'admitted.audioEnabled = enabled' in preflight
assert 'guard self.browserPreflightRun != self.generation else { return }' in r
assert 'pendingBrowserSource = nil; browserPreflightRun = nil' in r
assert 'client.audioCapable = object["audioClock"] as? Bool == true' in v
assert 'refreshAudioSinkReadiness()' in part(v, '    private func remove(', '    private func logAirPlayRequest')
for f in ['App/BrowserReceiverPage.swift','App/Localization/Receiver.en.html']:
    assert "m.type==='audioAvailability'" in (root/f).read_text()
fixture = r'''
import Foundation
// STATE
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
    func sendJSON(_ object:[String:Any],to:Client){offers.append(object["audio"] as! Bool)}
    func start(port:UInt16,securePort:UInt16?,width:Int,height:Int,fps:Int,performance:Int,showTouches:Bool,
               preferredViewer:UUID?,browserAudio:Bool,mapEnabled:Bool,configureCallbacks:@escaping(VideoOutputServer)->Void){
        queue.async { self.starts+=1;self.clients.removeAll();self.browserAudio=browserAudio;configureCallbacks(self) }
    }
    func update(_ client:Client, id:UUID, ready:Bool, capable:Bool, mode:Client.Mode = .webSocket){
        queue.sync {client.browserReady=ready;client.audioCapable=capable;client.mode=mode;clients[id]=client;refreshAudioSinkReadiness()}
    }
    func remove(_ id:UUID){queue.sync{clients.removeValue(forKey:id);refreshAudioSinkReadiness()}}
// SERVER
}
final class Host {
    let queue=DispatchQueue(label:"host.fixture"),videoOutput=VideoOutputServer()
    var generation=UUID(),browserPreflightRun:UUID?,browserAudioNegotiation=BrowserAudioNegotiation()
    var pendingBrowserSource:((ReceiverConfiguration)->Void)?,browserAudioChange=UUID()
    var onBrowserAudioRenegotiationNeeded:((Bool)->Void)?
    var launched:[Bool]=[]
    func log(_ s:String){}
    func scheduleExternalAudioRenegotiation(){}
    func configureBrowserCallbacks(_ output:VideoOutputServer,run:UUID){}
    func start(browserAudio:Bool=true){queue.sync{startBrowserAudioPreflight(configuration:ReceiverConfiguration(browserAudio:browserAudio),preferredViewer:nil,launch:{[weak self] in self?.launched.append($0.audioEnabled)})};videoOutput.queue.sync{}}
    func flush(){queue.sync{};videoOutput.queue.sync{}}
    func timeout(){queue.sync{resolveBrowserAudioPreflight(configuration:ReceiverConfiguration(),timedOut:true)};flush()}
    func retire(){queue.sync{generation=UUID();pendingBrowserSource=nil;browserPreflightRun=nil;browserAudioNegotiation=BrowserAudioNegotiation();browserAudioChange=UUID()}}
// PREFLIGHT
}
let h=Host();h.start();let id=UUID(),a=Client(),b=Client(),bid=UUID()
precondition(h.launched.isEmpty && !h.videoOutput.browserAudio)
h.videoOutput.update(a,id:id,ready:true,capable:true,mode:.raw);h.flush();precondition(h.launched.isEmpty)
h.videoOutput.update(a,id:id,ready:false,capable:true);h.flush();precondition(h.launched.isEmpty)
h.videoOutput.update(a,id:id,ready:true,capable:false);h.flush();precondition(h.launched.isEmpty)
h.videoOutput.update(a,id:id,ready:true,capable:true);h.flush()
precondition(h.launched == [true] && h.videoOutput.browserAudio && a.usesAudioClock)
h.timeout();precondition(h.launched == [true])
h.videoOutput.update(b,id:bid,ready:true,capable:true);h.flush()
h.videoOutput.remove(id);h.flush();precondition(h.videoOutput.currentAudioSinkReady(run:h.generation))
var changes:[Bool]=[];h.onBrowserAudioRenegotiationNeeded={changes.append($0)}
h.videoOutput.remove(bid);h.flush()
// A brief reload is not a renegotiation; only the last capable viewer matters.
h.videoOutput.update(b,id:bid,ready:true,capable:true);h.flush()
RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(changes.isEmpty)
h.videoOutput.remove(bid);h.flush()
RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(changes == [false])
precondition(h.launched == [true]) // no live mutation; UI must restart the source
let absent=Host();absent.start();absent.timeout();precondition(absent.launched == [false] && !absent.videoOutput.browserAudio)
var late:[Bool]=[];absent.onBrowserAudioRenegotiationNeeded={late.append($0)}
absent.videoOutput.update(Client(),id:UUID(),ready:true,capable:true);absent.flush()
RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(late == [true] && absent.launched == [false])
let native=Host();native.start(browserAudio:false)
native.videoOutput.update(Client(),id:UUID(),ready:true,capable:false);native.flush()
precondition(native.launched == [true] && !native.videoOutput.browserAudio)
let retired=Host();retired.start();let old=retired.generation;retired.retire()
retired.videoOutput.update(Client(),id:UUID(),ready:true,capable:true);retired.flush();retired.timeout()
precondition(retired.launched.isEmpty && !retired.videoOutput.currentAudioSinkReady(run:retired.generation))
precondition(retired.videoOutput.currentAudioSinkReady(run:old)) // stale server state cannot authorize new run
print("PASS: real host preflight, capable viewer handshake, no-viewer fallback, multi-viewer readiness, debounce, late join, retired run")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture.replace('// STATE',state).replace('// SERVER',server).replace('// PREFLIGHT',preflight))
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(tmp)/'test')],check=True)
    subprocess.run([str(Path(tmp)/'test')],check=True)

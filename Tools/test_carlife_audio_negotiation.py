#!/usr/bin/env python3
"""Exercise real CarLife readiness predicate and host negotiation with recording endpoints.
No real sockets, authentication exchange, AVAudioSession or vehicle are exercised.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
r = (root/'App/NativeReceiver.swift').read_text()
c = (root/'App/ReceiverConfiguration.swift').read_text()
o = (root/'App/CarLifeOutput.swift').read_text()
ui = (root/'App/ReceiverViewController.swift').read_text()
def part(s,a,b):
    i=s.index(a); return s[i:s.index(b,i)]
state=part(c,'struct BrowserAudioNegotiation','/// Audio capability changes')
preflight=part(r,'    private func startExternalAudioPreflight(', '    private func startEasyConnOutput(').replace('private func ','func ')
readiness=part(o,'    var projectionReady: Bool {','    private var encryptionRequested')
assert 'self.externalAudioPreflightRun != self.generation' in r
assert 'config.requiresEasyConnAudioReadiness = outputMode == .automotiveEasyConn && config.audioEnabled' in ui
assert 'pendingExternalAudioSource = nil; externalAudioPreflightRun = nil' in r
assert 'config.requiresCarLifeAudioReadiness = outputMode == .carLife && config.audioEnabled' in ui
assert 'link.ready = true\n                self.refreshProjectionReadiness()' in o
assert 'session.attach(link)\n        refreshProjectionReadiness()' in o
assert o.count('self.session = nil\n        refreshProjectionReadiness()') == 2
assert 'readinessRun = nil; projectionReady = false' in o
assert 'streaming = true; hasRequestedVideo = true' in o
assert 'hasRequestedVideo = false' not in part(o, 'case 98314:', 'case 98389:')
cf=(root/'App/CfmotoOutput.swift').read_text()
assert 'negotiatedProjection = state == .negotiated || state == .transmitting' in cf
assert 'lock.withLock { !cancelled && negotiatedProjection }' in cf
assert cf.index('try conn.start()') < cf.index('publishAutomotiveState(.negotiated)')
assert 'publishAutomotiveState(.connecting)' in cf and 'publishAutomotiveState(.disconnected)' in cf
assert 'self.refreshProjectionReadiness()' in part(o,'    private func receive(_ link:', '    private func ended(')
fixture=r'''
import Foundation
// STATE
struct Profile { var isAutomotiveEasyConn=true }
struct ReceiverConfiguration { var audioEnabled=true,requiresCarLifeAudioReadiness=true,requiresEasyConnAudioReadiness=false; var motorcycleProfile:Profile? }
final class Link { var ready=false }
final class Session {
    var active=true,authenticated=false,hasRequestedVideo=false
    var channels:[Int:Link]=[:]
// READINESS
}
final class CarLife {
    private let lock=NSLock()
    private var run:UUID?,ready=false
    var callback:(()->Void)?
    func start(run:UUID,onReadiness:(()->Void)?){lock.lock();self.run=run;ready=false;lock.unlock();callback=onReadiness}
    func currentProjectionReady(run:UUID)->Bool{lock.lock();defer{lock.unlock()};return self.run==run && ready}
    var projectionReady:Bool{lock.lock();defer{lock.unlock()};return ready}
    func projectionReadinessCheck()->()->Bool{{[weak self] in self?.projectionReady == true}}
    func update(_ ready:Bool){lock.lock();self.ready=ready;lock.unlock();callback?()}
}
final class Host {
    let queue=DispatchQueue(label:"carlife.fixture"),carLife=CarLife(),motorcyclePXC=CarLife()
    var externalAudioUsesEasyConn=false
    var generation=UUID(),externalAudioPreflightRun:UUID?,externalAudioNegotiation=BrowserAudioNegotiation()
    var pendingExternalAudioSource:((ReceiverConfiguration)->Void)?,externalAudioChange=UUID()
    var onBrowserAudioRenegotiationNeeded:((Bool)->Void)?
    var launched:[Bool]=[]
    func log(_ s:String){}
    func startCarLifeOutput(configuration:ReceiverConfiguration,run:UUID,onReadiness:(()->Void)?=nil){carLife.start(run:run,onReadiness:onReadiness)}
    func startEasyConnOutput(configuration:ReceiverConfiguration,profile:Profile,outputRun:UUID,onReadiness:(()->Void)?=nil){motorcyclePXC.start(run:outputRun,onReadiness:onReadiness)}
    func start(easyConn:Bool=false){queue.sync{startExternalAudioPreflight(configuration:ReceiverConfiguration(requiresCarLifeAudioReadiness:!easyConn,requiresEasyConnAudioReadiness:easyConn,motorcycleProfile:easyConn ? Profile() : nil),launch:{[weak self] in self?.launched.append($0.audioEnabled)})}}
    func flush(){queue.sync{}}
    func timeout(){queue.sync{resolveExternalAudioPreflight(configuration:ReceiverConfiguration(),timedOut:true)}}
    func retire(){queue.sync{generation=UUID();pendingExternalAudioSource=nil;externalAudioPreflightRun=nil;externalAudioNegotiation=BrowserAudioNegotiation();externalAudioChange=UUID()}}
// PREFLIGHT
}
// All 32 combinations of live/authenticated/streaming/control/video readiness.
for active in [false,true] {for auth in [false,true] {for streaming in [false,true] {for control in [false,true] {for video in [false,true] {
    let s=Session();s.active=active;s.authenticated=auth;s.hasRequestedVideo=streaming
    let a=Link(),b=Link();a.ready=control;b.ready=video;s.channels=[1:a,2:b]
    precondition(s.projectionReady == (active && auth && streaming && control && video))
}}}}}
let s=Session();s.authenticated=true;s.hasRequestedVideo=true;precondition(!s.projectionReady)
let h=Host();h.start();precondition(h.launched.isEmpty)
h.carLife.update(false);h.flush();precondition(h.launched.isEmpty)
h.carLife.update(true);h.flush();precondition(h.launched == [true]);h.timeout();precondition(h.launched == [true])
var changes:[Bool]=[];h.onBrowserAudioRenegotiationNeeded={changes.append($0)}
h.carLife.update(false);h.flush();h.carLife.update(true);h.flush()
RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(changes.isEmpty)
h.carLife.update(false);h.flush();RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(changes == [false])
let absent=Host();absent.start();absent.timeout();precondition(absent.launched == [false])
var late:[Bool]=[];absent.onBrowserAudioRenegotiationNeeded={late.append($0)}
absent.carLife.update(true);absent.flush();RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(late == [true] && absent.launched == [false])
let easy=Host();easy.start(easyConn:true);easy.motorcyclePXC.update(true);easy.flush();precondition(easy.launched == [true]);var easyChanges:[Bool]=[];easy.onBrowserAudioRenegotiationNeeded={easyChanges.append($0)};easy.motorcyclePXC.update(false);easy.flush();RunLoop.main.run(until:Date().addingTimeInterval(3.2));precondition(easyChanges == [false])
let retired=Host();retired.start();retired.retire();retired.carLife.update(true);retired.flush();retired.timeout();precondition(retired.launched.isEmpty)
print("PASS: actual CarLife readiness 32 combinations, CarLife/EasyConn immutable preflight, timeout, reconnect/debounce and retired-run isolation")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture.replace('// STATE',state).replace('// READINESS',readiness).replace('// PREFLIGHT',preflight))
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(tmp)/'test')],check=True)
    subprocess.run([str(Path(tmp)/'test')],check=True)

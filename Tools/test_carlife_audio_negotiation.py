#!/usr/bin/env python3
"""Exercise real CarLife readiness predicate independently of user-owned declaration.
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
readiness=part(o,'    var projectionReady: Bool {','    private var encryptionRequested')
assert 'startExternalAudioPreflight' not in r
assert 'launch(configuration)' in r
assert 'audioEnabled: carPlayAudioChannelEnabled' in ui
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
final class Link { var ready=false }
final class Session {
    var active=true,authenticated=false,hasRequestedVideo=false
    var channels:[Int:Link]=[:]
// READINESS
}
// All 32 combinations of live/authenticated/streaming/control/video readiness.
for active in [false,true] {for auth in [false,true] {for streaming in [false,true] {for control in [false,true] {for video in [false,true] {
    let s=Session();s.active=active;s.authenticated=auth;s.hasRequestedVideo=streaming
    let a=Link(),b=Link();a.ready=control;b.ready=video;s.channels=[1:a,2:b]
    precondition(s.projectionReady == (active && auth && streaming && control && video))
}}}}}
let s=Session();s.authenticated=true;s.hasRequestedVideo=true;precondition(!s.projectionReady)
print("PASS: actual CarLife readiness 32 combinations; readiness no longer controls source declaration")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture.replace('// READINESS',readiness))
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(tmp)/'test')],check=True)
    subprocess.run([str(Path(tmp)/'test')],check=True)

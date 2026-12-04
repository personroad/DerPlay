"""Targeted backport from CarWithin 427c759; real Swift smoke uses production
recovery functions with a deterministic queue/socket double, not UIKit or wire."""
import unittest
from pathlib import Path
import subprocess
import tempfile
ROOT = Path(__file__).resolve().parents[2]
S = (ROOT/'App/SameDeviceProbe.swift').read_text()
M = (ROOT/'App/CarPlayMediaSession.swift').read_text()

class UpstreamStartupTests(unittest.TestCase):
    def test_identified_device_waits_for_real_availability(self):
        first = S.split('deadline: .now() + 20',1)[1].split('deadline: .now() + 45',1)[0]
        self.assertIn('self.generation == run',first)
        self.assertIn('!self.requested',first)
        self.assertLess(first.index('if self.linked && self.authenticated && self.identified { return }'),first.index('self.finish('))
        outer = S.split('deadline: .now() + 45',1)[1].split('} catch',1)[0]
        self.assertIn('self.generation == run',outer)
        self.assertIn('if !self.requested',outer)
        self.assertIn('else if self.expectsLocalControl && !self.controlConnected',outer)
        self.assertNotIn('requestSession(',first+outer)
    def test_arm_at_both_socket_arrival_points_only(self):
        self.assertIn('connection.start()\n                    self.armFirstVideoRecovery()', M)
        self.assertIn('connection.start()\n        flushNightMode()\n        armFirstVideoRecovery()', M)
        arm=M.split('private func armFirstVideoRecovery()',1)[1].split('private func recoverFirstVideoUnit',1)[0]
        for token in ('firstVideoRecoveryID == nil','videoPackets == 0','let video, let event, hasEventChannel','attempt: 1'):
            self.assertIn(token,arm)
    def test_retired_video_callbacks_cannot_mutate_successor(self):
        for token in ('self.videoListener === listener','self.video === connection','self.event === event','self.firstVideoRecoveryID == id'):
            self.assertIn(token,M)
        self.assertIn('firstVideoRecoveryID = nil\n                video?.stop()',M)
        self.assertIn('self.videoPackets += 1\n                                self.firstVideoRecoveryID = nil',M)
        self.assertIn('self.firstVideoRecoveryID = nil\n            self.event = nil',M)
        self.assertIn('if exactType == 110 { firstVideoRecoveryID = nil;',M)
        self.assertIn('func stop() {\n        firstVideoRecoveryID = nil',M)
    def test_production_recovery_with_deterministic_transport(self):
        methods=M[M.index('    private func armFirstVideoRecovery()'):M.index('    private func acceptEvent(')]
        driver=r'''
import Foundation
final class MediaTCPConnection {}
final class FakeQueue {
    var tasks:[()->Void]=[]
    func asyncAfter(deadline: DispatchTime, execute: @escaping ()->Void) { tasks.append(execute) }
    func step() { if !tasks.isEmpty { tasks.removeFirst()() } }
}
func CWL(_ s:String, _ args:[String]=[]) -> String { s }
final class Session {
    let queue=FakeQueue()
    var video: MediaTCPConnection?
    var event: MediaTCPConnection?
    var hasEventChannel: Bool { event != nil }
    var firstVideoRecoveryID: UUID?
    var videoPackets=0
    var videoBytes=0
    var sent=0
    var onLog: ((String)->Void)?
    func requestKeyFrame()->Bool { sent += 1; return true }
    func ready() { armFirstVideoRecovery() }
    // PRODUCTION
}
let s=Session()
let a=MediaTCPConnection(), b=MediaTCPConnection(), c=MediaTCPConnection()
s.video=a
s.ready(); precondition(s.queue.tasks.isEmpty)
s.event=b
s.ready(); s.ready(); precondition(s.queue.tasks.count==1)
s.queue.step(); precondition(s.sent==1 && s.queue.tasks.count==1)
s.queue.step(); precondition(s.sent==2 && s.queue.tasks.isEmpty)
s.ready(); precondition(s.queue.tasks.isEmpty)
let t=Session(); t.event=b; t.ready(); precondition(t.queue.tasks.isEmpty)
t.video=a; t.ready(); precondition(t.queue.tasks.count==1)
t.videoPackets=1; t.firstVideoRecoveryID=nil; t.queue.step()
precondition(t.sent==0 && t.queue.tasks.isEmpty)
let u=Session(); u.video=a; u.event=b; u.ready()
u.firstVideoRecoveryID=nil; u.event=c; u.ready()
u.queue.step(); precondition(u.sent==0 && u.queue.tasks.count==1)
u.queue.step(); precondition(u.sent==1)
u.firstVideoRecoveryID=nil; u.video=nil; u.queue.step(); precondition(u.sent==1)
print("R399 first-frame recovery production functions PASS")
'''
        with tempfile.TemporaryDirectory() as temp:
            path=Path(temp)/'main.swift'; exe=Path(temp)/'smoke'
            path.write_text(driver.replace('    // PRODUCTION',methods))
            subprocess.run(['swiftc','-swift-version','5',str(path),'-o',str(exe)],check=True)
            run=subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn('PASS',run.stdout)
if __name__=='__main__': unittest.main()

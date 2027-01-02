#!/usr/bin/env python3
"""Run extracted production 4.3-inch UDP recovery/control methods with actual loopback sockets.
Only media, KCP (not exercised), callbacks and scheduling are fixture endpoints.
The Apple full-media test remains required.
"""
from pathlib import Path
import subprocess, sys, tempfile
ROOT=Path(__file__).resolve().parents[1]
s=(ROOT/'App/NinebotOutput.swift').read_text()
def section(a,b): return s[s.index(a):s.index(b,s.index(a))]
methods=section('        private func openTransport(', '        private func scheduleTicks(')
methods+=section('        private func beginTransportRecovery(', '        private var active:')
methods+=section('        private func takeHeartbeat(', '        // A map update')
methods+=section('        private func tick() {','                if currentWiFiAddress != nil, let lastReply, now - lastReply >= Self.replyTimeout {')+'\n            } catch { handleTransportError(error) }\n        }\n'
methods=methods.replace('private func ', 'func ').replace('private var needsNavigationForRecovery','var needsNavigationForRecovery')
socket=(ROOT/'App/NinebotUDPSocket.swift').read_text()
if sys.platform=='linux':
    socket=socket.replace('import Darwin','import Glibc').replace('Darwin.','Glibc.').replace('SOCK_DGRAM, 0)','Int32(SOCK_DGRAM.rawValue), 0)').replace('bytes.count, MSG_DONTWAIT)','bytes.count, Int32(MSG_DONTWAIT))').replace('            var noSigPipe: Int32 = 1\n            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout.size(ofValue: noSigPipe)))\n','').replace('        value.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)\n','')
fixture=r'''import Foundation
func CWL(_ text:String,_ args:[String]=[]) -> String { text }
final class NinebotKCPVideo {
 enum Failure:Error { case noAcknowledgement }
 let conversation:UInt32
 init(socket:NinebotUDPSocket,conversation:UInt32)throws{self.conversation=conversation}
}
final class OutputPictureTelemetry { func reset(){} }
final class Session {
 let outputPictures=OutputPictureTelemetry()
 let targetAddress="127.0.0.2", mode="4.3", usesJPEG=true, sevenInch=false
 var active=true, closed=false
 var currentWiFiAddress:(()->String?)?, waitsForNavigationAfterLoss=false
 var requestNavigation:(()->Void)?, onTransportRecovered:((String)->Void)?
 var navigationRequests=0, keyframes=0, recovered=0
 var lastNavigationConfirmation = -Double.infinity
 var recoveryAt:Double?, recoveryNeedsNavigation=false, waitingForRecoveryReply=false, boundAddress:String?, recoveryAttempt=0
 var video:NinebotUDPSocket?, control:NinebotUDPSocket?, kcp:NinebotKCPVideo?
 var jpegPacketizer=NinebotJPEGPacketizer(), counter=UInt32.max
 static let replyTimeout:TimeInterval=4
 var pendingHeartbeats:[UInt32:TimeInterval]=[:], origin=ProcessInfo.processInfo.systemUptime
 var nextHeartbeat=0.0, lastReply:Double?, sentPicture=false, acknowledgedVideo=false
 var lastFrame = -Double.infinity, lastKeyframe = -Double.infinity, nextVideoFrame=0.0
 var loggedQualityAt = -Double.infinity, mismatchAt:Double?, link=NinebotLinkQuality()
 var jpegRecoveryAt:Double?, decoderRetry:DispatchWorkItem?, jpegRecoveryAttempts=0, jpegSendScheduled=false
 func onLog(_ s:String){};func report(_ s:String){};func requestKeyframe(){keyframes+=1}
 func sendJPEGFrame(to:NinebotUDPSocket,at:Double)throws{} // Media intentionally not tested.
 func close(){closed=true;video=nil;control=nil}
 func fail(_ error:Error){fatalError("Unexpected failure: \(error)")}
 METHODS
}
let local="127.0.0.1", remote="127.0.0.2", port=NinebotH264Packetizer.controlPort
let peer=try NinebotUDPSocket(localIP:remote,localPort:port,remoteIP:local,remotePort:port)
func receive()throws->Data{
 let end=ProcessInfo.processInfo.systemUptime+1
 while ProcessInfo.processInfo.systemUptime<end {if let data=try peer.receive(){return data};Thread.sleep(forTimeInterval:0.001)}
 fatalError("missing heartbeat")
}
func acknowledgement(_ data:Data)->Data{var d=Data([0x85,0xcc,0,4,0,0,0,1,0,0,0,0]);d.append(data[12..<16]);d.append(contentsOf:[2,0,0,0]);return d}
var wifi:String?=local
let session=Session();session.currentWiFiAddress={wifi};session.onTransportRecovered={_ in session.recovered+=1}
try session.openTransport(local);session.tick()
let first=try receive();precondition(first==NinebotJPEGPacketizer.heartbeat(counter:0))
try peer.send(acknowledgement(first));session.tick();precondition(session.lastReply != nil)
wifi=nil;session.nextHeartbeat=0;session.tick();precondition(session.control==nil && session.video==nil && session.recoveryAt != nil)
session.recoveryAt=0;session.tick();precondition(session.control==nil)
wifi=local;session.recoveryAt=0;session.tick()
let rebound=try receive();precondition(rebound==NinebotJPEGPacketizer.heartbeat(counter:1))
precondition(session.waitingForRecoveryReply && session.lastReply==nil && session.pendingHeartbeats.keys.sorted()==[1])
try peer.send(acknowledgement(first));session.tick();precondition(session.lastReply==nil && session.recovered==0)
try peer.send(acknowledgement(rebound));session.tick();precondition(session.lastReply != nil && session.recovered==1 && session.keyframes==1)
// A live Wi-Fi address with missing RTCP also recovers rather than closing.
session.lastReply=ProcessInfo.processInfo.systemUptime-5;session.tick();precondition(!session.closed && session.control==nil)
session.recoveryAt=0;session.tick();let retry=try receive();precondition(retry==NinebotJPEGPacketizer.heartbeat(counter:2))
session.origin=ProcessInfo.processInfo.systemUptime-5;session.tick();precondition(session.control==nil && session.recoveryAt != nil)
session.recoveryAt=0;session.tick();let retry2=try receive();precondition(retry2==NinebotJPEGPacketizer.heartbeat(counter:3))
try peer.send(acknowledgement(retry));session.tick();precondition(session.lastReply==nil && session.recovered==1)
try peer.send(acknowledgement(retry2));session.tick();precondition(session.recovered==2)
session.close()
// Existing BLE navigation confirmation and counter restart are kept.
let ble=Session();ble.currentWiFiAddress={local};ble.waitsForNavigationAfterLoss=true;ble.requestNavigation={ble.navigationRequests+=1}
try ble.openTransport(local);ble.tick();_ = try receive()
ble.beginTransportRecovery("test",needsNavigation:true);ble.recoveryAt=0;ble.tick();precondition(ble.navigationRequests==1 && ble.control==nil)
ble.recoveryNeedsNavigation=false;ble.recoveryAt=0;ble.tick();let bleReply=try receive();precondition(bleReply==NinebotJPEGPacketizer.heartbeat(counter:0));ble.close()
print("PASS: actual UDP 4.3-inch control extraction: Wi-Fi loss/rebind, no-RTCP retry, counter retention, delayed old reply rejection, BLE confirmation gate")
'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory() as td:
    p=Path(td);(p/'main.swift').write_text(fixture);(p/'Socket.swift').write_text(socket)
    wire=ROOT/'Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift'
    subprocess.run(['swiftc','-swift-version','5',str(wire),str(p/'Socket.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=60)
    subprocess.run([str(p/'test')],check=True,timeout=15)

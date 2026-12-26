#!/usr/bin/env python3
"""Actual native command and feedback serialization; recording event/cipher and audio-clock fixtures."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
command=s[s.index('    func requestKeyFrame()'):s.index('    func stop()')]
feedback=s[s.index('    func feedback()'):s.index('    /// A stream-specific teardown')]
fixture=r'''
import Foundation
struct FixtureError:Error{}
final class Event {
 var writes=[Data](),stops=0,fail=false
 func send(_ bytes:Data)throws{if fail{throw FixtureError()};writes.append(bytes)}
 func stop(){stops+=1}
}
struct Cipher{func encrypt(_ bytes:Data)throws->Data{bytes}}
struct Audio {func feedback(type:Int,ntp:UInt64)->[String:Any]{["type":type,"fixtureNTP":ntp]}}
struct Timing {func timestamp()->UInt64{12345}}
final class Host {
 var event:Event?,eventCipher:Cipher?,verifiedStreams:Int?,cseq=0,onLog:((String)->Void)?
 var audio=[Int:Audio](),timing:Timing?
 // COMMAND
 // FEEDBACK
}
let host=Host();precondition(!host.requestKeyFrame() && host.cseq==0)
let event=Event();host.event=event;host.eventCipher=Cipher();host.verifiedStreams=1
for seq in 1...2{
 precondition(host.requestKeyFrame());let bytes=event.writes.last!
 let delimiter=bytes.range(of:Data("\r\n\r\n".utf8))!;let header=String(decoding:bytes.prefix(upTo:delimiter.lowerBound),as:UTF8.self)
 let payload=Data(bytes[delimiter.upperBound...]);let body=try PropertyListSerialization.propertyList(from:payload,format:nil) as! [String:Any]
 precondition(header.hasPrefix("POST /command RTSP/1.0\r\n") && header.contains("CSeq: \(seq)") && header.contains("Content-Length: \(payload.count)"))
 precondition(body.count==1 && body["type"] as? String == "forceKeyFrame")
}
event.fail=true;precondition(!host.requestKeyFrame() && event.stops==1 && host.event==nil && host.eventCipher==nil)
let noAudio=try host.feedback();precondition(noAudio==nil)
host.audio=[100:Audio(),102:Audio()];let noClock=try host.feedback();precondition(noClock==nil)
host.timing=Timing();let data=try host.feedback()!;let plist=try PropertyListSerialization.propertyList(from:data,format:nil) as! [String:Any]
let streams=plist["streams"] as! [[String:Any]];precondition(plist.count==1 && Set(streams.map{$0["type"] as! Int})==Set([100,102]))
precondition(streams.allSatisfy{$0["fixtureNTP"] as? Int == 12345})
print("PASS native forceKeyFrame binary plist, RTSP length/CSeq, missing event and failed write retirement; /feedback only existing audio streams and clock")
'''.replace('// COMMAND',command).replace('// FEEDBACK',feedback)
with tempfile.TemporaryDirectory() as d:
 p=Path(d);(p/'main.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5',str(root/'Sources/DerPlayProtocolCore/Localization.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)

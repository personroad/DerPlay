#!/usr/bin/env python3
"""Compile actual listener with recording Network/NetService endpoints.
Test deferred publication on the real DispatchQueue.main. Not a Darwin Bonjour test.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/CarWithinControlListener.swift').read_text().replace('import Network\n','')
fixture=r'''
import Foundation
struct NWEndpoint { struct Port { let rawValue:UInt16; init?(rawValue:UInt16){self.rawValue=rawValue}; static let any=Port(rawValue:49152)! } }
struct NWParameters { static let tcp=NWParameters() }
struct NWTXTRecord { init(_ values:[String:String]) {} }
enum NWError: Error { enum Code { case EADDRINUSE }; case posix(Code), other }
public final class NWConnection { var cancelled=false; func cancel(){cancelled=true} }
final class NWListener {
    struct Service { init(name:String,type:String,txtRecord:NWTXTRecord){} }
    enum State { case ready, failed(NWError), cancelled }
    static var created:[NWListener]=[]
    var port:NWEndpoint.Port?
    var service:Service?
    var serviceRegistrationUpdateHandler:((String)->Void)?
    var stateUpdateHandler:((State)->Void)?
    var newConnectionHandler:((NWConnection)->Void)?
    var cancelled=false
    init(using:NWParameters,on:NWEndpoint.Port) throws {port=on;Self.created.append(self)}
    func start(queue:DispatchQueue){}
    func cancel(){cancelled=true}
}
final class NetService {
    static var published=0, stopped=0
    init(domain:String,type:String,name:String,port:Int32){}
    static func data(fromTXTRecord:[String:Data])->Data{Data()}
    func setTXTRecord(_ data:Data){}
    func publish(){Self.published+=1}
    func stop(){Self.stopped+=1}
}
@main struct Main {
    static func main(){
        let owner=DispatchQueue(label:"fixture.owner")
        let ad=CarWithinControlListener.Advertisement(name:"fixture",deviceID:"fixture",discoveryType:"_fixture._tcp.",airPlayTXT:[:])
        var ready:[UInt16]=[], failures=0, accepted=0
        func make()->CarWithinControlListener { CarWithinControlListener(queue:owner,advertisement:ad,isCurrent:{true},localize:{s,_ in s},log:{_ in},mainLog:{_ in},onReady:{ready.append($0)},onFailure:{_ in failures+=1},onConnection:{_ in accepted+=1}) }
        // The owner completes retirement before main drains the old ready callback.
        let old=make(), replacement=make()
        owner.sync {
            old.start(port:7000);let original=NWListener.created.last!
            original.stateUpdateHandler?(.ready)
            old.stop()
            let late=NWConnection();original.newConnectionHandler?(late);precondition(late.cancelled)
            replacement.start(port:7001);NWListener.created.last!.stateUpdateHandler?(.ready)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(ready == [7001] && NetService.published == 1 && NetService.stopped == 0 && accepted == 0)
        owner.sync {replacement.stop()}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(NetService.stopped==1)
        // Port fallback also invalidates a previously queued publication.
        let fallback=make()
        owner.sync {
            fallback.start(port:7002);let occupied=NWListener.created.last!
            occupied.stateUpdateHandler?(.ready)
            occupied.stateUpdateHandler?(.failed(.posix(.EADDRINUSE)))
            precondition(occupied.cancelled)
            NWListener.created.last!.stateUpdateHandler?(.ready)
        }
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(ready == [7001,49152] && NetService.published == 2 && failures == 0)
        owner.sync {fallback.stop()}
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        precondition(NetService.stopped==2)
        print("PASS: actual listener queued ready retirement, replacement and port fallback publication (recording platform endpoints)")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp); (p/'Listener.swift').write_text(source);(p/'Fixture.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p/'Listener.swift'),str(p/'Fixture.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)

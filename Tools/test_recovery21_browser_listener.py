#!/usr/bin/env python3
"""Actual browser listener callback ownership with recording Network endpoints.

A queued connection callback may outlive its failed listener without a generation
change. Optional identity comparison must not mistake two nils for ownership.
This is not a Darwin NWListener runtime test.
"""
from pathlib import Path
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
src=(root/'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text()
actual=src[src.index('    private func makeListener('):src.index('    private func accept(')]
fixture=r'''
import Foundation
func CWL(_ text:String,_ args:[String]=[])->String { text }
struct NWEndpoint { struct Port { init?(rawValue:UInt16){if rawValue == 0 {return nil}} } }
struct NWParameters {}
final class NWConnection { var cancelled=false; func cancel(){cancelled=true} }
final class NWListener {
    enum State { case ready, failed(NSError), cancelled }
    var stateUpdateHandler:((State)->Void)?
    var newConnectionHandler:((NWConnection)->Void)?
    var cancelled=false
    init(using:NWParameters,on:NWEndpoint.Port) throws {}
    func start(queue:DispatchQueue){}
    func cancel(){cancelled=true}
}
final class Host {
    var listener:NWListener?,secureListener:NWListener?,securePort:UInt16?,httpsRoot:Data?,hls:Int?
    var generation=UUID(),accepted:[(NWConnection,Bool)]=[]
    let queue=DispatchQueue(label:"fixture")
    func report(_ text:String){}
    func accept(_ connection:NWConnection,secure:Bool){accepted.append((connection,secure))}
    func start(secure:Bool){
        let result=makeListener(port:secure ? 8443 : 8080,parameters:NWParameters(),secure:secure,run:generation)
        if secure {secureListener=result;securePort=8443;httpsRoot=Data([1])}else{listener=result}
    }
    // ACTUAL
}
func check(_ condition:Bool,_ message:String){if !condition{print("FAIL: \(message)");exit(1)}}
@main struct Main {
    static func main(){
        var count=0
        for secure in [false,true] { for otherActive in [false,true] { for replace in [false,true] {
            let host=Host();host.start(secure:secure)
            if otherActive {host.start(secure:!secure)}
            var old:NWListener?=secure ? host.secureListener : host.listener
            weak var weakOld=old
            let callback=old!.newConnectionHandler!, state=old!.stateUpdateHandler!
            let live=NWConnection();callback(live)
            check(host.accepted.count==1 && host.accepted[0].1==secure && !live.cancelled,"current listener accepted")
            let run=host.generation
            state(.failed(NSError(domain:"fixture",code:1)))
            check(old!.cancelled && host.generation==run,"failure retires only listener")
            if secure {check(host.secureListener==nil && host.securePort==nil && host.httpsRoot==nil,"secure failure releases TLS metadata")}
            else {check(host.listener==nil,"plain failure releases listener")}
            let retained=NWConnection();callback(retained)
            check(retained.cancelled && host.accepted.count==1,"retained failed listener rejected")
            old=nil
            check(weakOld==nil,"weak listener must be released")
            if replace {host.start(secure:secure)}
            let late=NWConnection();callback(late)
            check(late.cancelled && host.accepted.count==1,"released listener callback rejected secure=\(secure) otherActive=\(otherActive) replace=\(replace)")
            if replace {
                let current=secure ? host.secureListener! : host.listener!
                let fresh=NWConnection();current.newConnectionHandler!(fresh)
                check(!fresh.cancelled && host.accepted.count==2,"replacement accepted")
            }
            if otherActive {
                let other=secure ? host.listener! : host.secureListener!
                let fresh=NWConnection();let before=host.accepted.count;other.newConnectionHandler!(fresh)
                check(!fresh.cancelled && host.accepted.count==before+1 && host.accepted.last!.1 != secure,"other listener unaffected")
            }
            count+=1
        }}}
        let host=Host();host.start(secure:false);let callback=host.listener!.newConnectionHandler!
        host.generation=UUID();let stale=NWConnection();callback(stale)
        check(stale.cancelled && host.accepted.isEmpty,"previous generation rejected")
        print("PASS: actual listener ownership \(count) failure/release/replacement combinations and previous generation; platform endpoints are fixtures")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp);(path/'Fixture.swift').write_text(fixture.replace('// ACTUAL',actual))
    subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-warnings-as-errors',str(path/'Fixture.swift'),'-o',str(path/'test')],check=True)
    subprocess.run([str(path/'test')],check=True)

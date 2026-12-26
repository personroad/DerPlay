#!/usr/bin/env python3
"""Actual native PXC loopback for QJ/UFR/Honda and Voge restart behavior.
Identity is synthetic ONLY in this fixture; no RSA/authentication or device acceptance.
Reuse the existing TCP fixture's OS socket port, actual parser and production PXC source.
"""
import pathlib, socket, struct, subprocess, tempfile, json, select
import test_derplay_automotive_tcp as tcp

DRIVER = r'''import Foundation
@main struct Driver {
    static func main() {
        let qj = CommandLine.arguments[1] != "ufr"
        let overflow = CommandLine.arguments.contains("overflow")
        let honda = CommandLine.arguments[1] == "honda"
        let voge = CommandLine.arguments[1] == "voge"
        let variant: PxcConnection.Variant = voge ? .voge250RR : honda ? .ns125la : CommandLine.arguments[1] == "heartbeat" ? .standardHeartbeat : (qj ? .qj600RS : .ufr150vvl)
        precondition(PxcConnection.Variant.qj600RS.sendsControlHeartbeat && !PxcConnection.Variant.standard.sendsControlHeartbeat)
        precondition(PxcConnection.Variant.ufr150vvl.respondsToEveryPull && !PxcConnection.Variant.standard.respondsToEveryPull)
        let conn = PxcConnection(localIP: "127.0.0.1", targetIP: "127.0.0.2",
            phone: TailingPhoneInfo(package: "fixture", versionCode: 65, model: "fixture", systemVersion: "fixture", width: 800, height: 360, rotation: 0),
            dashboard: "native fixture", identityProvider: { TailingIdentity() }, variant: variant, heartbeatInterval: 0.2, log: { print($0) })
        defer { conn.close() }
        do {
            try conn.start()
            precondition(conn.negotiatedVideoFormat == .init(width: 800, height: 360, fps: 30))
            let before = try conn.requestMirrorPage(); precondition(!before)
            FileHandle.standardOutput.write(Data("NATIVE READY\n".utf8))
            if voge {
                let old = try conn.waitForH264Request()
                let deadline = Date().addingTimeInterval(5)
                while !conn.hasQueuedVogePull(generation: old) {
                    try conn.checkHealth()
                    precondition(Date() < deadline, "second old pull not queued")
                    Thread.sleep(forTimeInterval: 0.005)
                }
                FileHandle.standardOutput.write(Data("VOGE OLD QUEUED\n".utf8))
                while conn.streamGeneration == old {
                    try conn.checkHealth()
                    precondition(Date() < deadline, "restart not received")
                    Thread.sleep(forTimeInterval: 0.005)
                }
                precondition(conn.streamGeneration == old + 1)
                precondition(!conn.hasQueuedVogePull(generation: old))
                precondition(!conn.hasQueuedVogePull(generation: old + 1))
                let stale = try conn.sendVogeVideo(Data([0,0,0,1,0x65,0x41]), keyframe: true, generation: old)
                precondition(!stale)
                FileHandle.standardOutput.write(Data("VOGE RESTARTED\n".utf8))
                let current = try conn.waitForH264Request()
                precondition(current == old + 1)
                let sent = try conn.sendVogeVideo(Data([0,0,0,1,0x65,0x42]), keyframe: true, generation: current)
                precondition(sent)
                print("VOGE RESTART PASS"); return
            }
            if overflow {
                // Let the actual input worker consume the excessive pull batch before reading health.
                while true { try conn.checkHealth(); Thread.sleep(forTimeInterval: 0.02) }
            }
            if !qj {
                for _ in 0..<3 { _ = try conn.waitForH264Request(); try conn.sendEmptyFrame() }
            }
            _ = try conn.waitForH264Request()
            try conn.sendH264(Data([0,0,0,1,0x65,0x42]), keyframe: true)
            if honda {
                let sent = try conn.requestMirrorPage(); precondition(sent)
                let repeatSent = try conn.requestMirrorPage(); precondition(!repeatSent)
                conn.close(); let after = try conn.requestMirrorPage(); precondition(!after)
                print("HONDA MANUAL PASS"); return
            }
            let other = try conn.requestMirrorPage(); precondition(!other)
            while true { try conn.checkHealth(); Thread.sleep(forTimeInterval: 0.02) }
        } catch { print("NATIVE TERMINAL \(error.localizedDescription)") }
    }
}
'''

def build(work):
    tcp.DRIVER = DRIVER
    original = tcp.STUBS
    start = original.index('struct TailingIdentity {')
    end = original.index('enum NS150LAIdentity', start)
    tcp.STUBS = original[:start]+'''struct TailingIdentity {
    var phoneID: String { "fixture-identity-not-a-real-key" }
    static func load() throws -> Self { throw TailingError.protocolFailure("no real identity in fixture") }
    func sign(_ huid: String) throws -> Data { Data([1,2,3]) }
    func publicKey() throws -> Data { Data([4,5,6]) }
}
'''+original[end:]
    return tcp.build(work)

def run(driver, variant, overflow=False):
    sockets=[]
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        probe.bind((tcp.CAR,10930));probe.listen();probe.settimeout(5)
        p=subprocess.Popen([str(driver),variant]+(['overflow'] if overflow else []),stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        try:
            with probe.accept()[0] as invite:
                invite.settimeout(4)
                cmd,token,body=tcp.readctrl(invite)
                assert cmd==0x70000010 and json.loads(body)['phoneType']=='Android'
                invite.sendall(tcp.ctrl(0x70000011,b'{"status":true}',token))
            def connect(port):
                s=tcp.connected(port);sockets.append(s);return s
            control=connect(10922);data=connect(10922)
            for s,cmd in [(control,0x10000),(data,0x20000)]:
                s.sendall(tcp.ctrl(cmd));assert tcp.readctrl(s)[0]==cmd+1
            def response(s, expected):
                for _ in range(20):
                    cmd,token,payload=tcp.readctrl(s)
                    if cmd==0x70000000:
                        s.sendall(tcp.ctrl(0x70000001,token=token));continue
                    assert cmd==expected,(cmd,expected);return payload
                raise AssertionError('expected response not received')
            control.sendall(tcp.ctrl(0x10010,b'{"HUName":"fixture","HUID":"fixture-only"}'))
            identity=json.loads(response(control,0x10011));assert identity['phoneUUID']=='fixture-identity-not-a-real-key'
            if variant in ('qj','heartbeat'):
                for s in [control,data]:
                    cmd,token,payload=tcp.readctrl(s);assert cmd==0x70000000 and payload==b''
                    s.sendall(tcp.ctrl(0x70000001,token=token))
                    s.sendall(tcp.ctrl(0x70000000,token=901));response(s,0x70000001)
                if variant=='qj':
                    control.sendall(tcp.ctrl(0x10450));assert len(response(control,0x10451))==45
            media=connect(10921)
            def media_reply(expected):
                for _ in range(20):
                    prefix=tcp.exact(media,4)
                    if prefix == struct.pack('<I',0x70000000):
                        n,xor,token=struct.unpack('<III',tcp.exact(media,12))
                        assert n==16 and xor==0x70000000^n
                        continue # Voge sends a control heartbeat on the media socket.
                    cmd,n=struct.unpack('<HH',prefix)
                    token=struct.unpack('<I',tcp.exact(media,4))[0]
                    payload=tcp.exact(media,n)
                    assert cmd==expected,(cmd,expected)
                    return token,payload
                raise AssertionError('expected media reply not received')
            media.sendall(tcp.aux(16,struct.pack('<HHII',800,360,30,2)));media_reply(17)
            media.sendall(tcp.aux(112));media_reply(113)
            video=connect(10920)
            # The unbuffered ready marker is written only after the real start() returns.
            assert select.select([p.stdout],[],[],5)[0], "native session did not become ready"
            ready=p.stdout.readline();assert ready.strip()=="NATIVE READY",ready
            if variant=='honda':
                assert tcp.readctrl(data)[0]==0x201d0
            if variant=='voge':
                media.sendall(tcp.aux(114)*2)
                assert select.select([p.stdout],[],[],5)[0], 'old Voge pull not queued'
                old=p.stdout.readline(); assert old.strip()=='VOGE OLD QUEUED',old
                media.sendall(tcp.aux(112));media_reply(113)
                assert select.select([p.stdout],[],[],5)[0], 'Voge restart not acknowledged'
                restarted=p.stdout.readline(); assert restarted.strip()=='VOGE RESTARTED',restarted
                assert not select.select([video],[],[],0.1)[0], 'stale frame reached restarted stream'
                media.sendall(tcp.aux(114))
                assert tcp.exact(video,4)==struct.pack('<I',6)
                assert tcp.exact(video,6)==b'\0\0\0\1\x65\x42'
            elif overflow:
                video.sendall(tcp.aux(114)*65)
            else:
                if variant=='ufr':
                    video.sendall(tcp.aux(114)*3)
                    assert tcp.exact(video,12)==bytes(12)
                video.sendall(tcp.aux(114));assert tcp.exact(video,4)==struct.pack('<I',6)
                assert tcp.exact(video,6)==b'\0\0\0\1\x65\x42'
                if variant=='honda':
                    assert tcp.readctrl(data)[0]==0x201d0 # first frame
                    assert tcp.readctrl(data)[0]==0x201d0 # explicit manual request
                else: video.shutdown(socket.SHUT_RDWR);video.close()
            out=ready+p.communicate(timeout=6)[0]
            assert p.returncode==0 and 'NATIVE READY' in out,out
            assert ('VOGE RESTART PASS' if variant=='voge' else 'HONDA MANUAL PASS' if variant=='honda' else 'NATIVE TERMINAL') in out,out
            if variant in ('qj','heartbeat'): assert out.count('收到该控制连接的首个保活应答')==2,out
            if overflow: assert '拉帧请求积压' in out,out
            elif variant not in ('honda','voge'): assert '距上次拉帧' in out,out
            print('PASS native PXC',variant,'overflow' if overflow else 'pull / close',flush=True)
        finally:
            for s in sockets:s.close()
            if p.poll() is None:p.kill();p.wait()
    # Verify the released listener descriptors permit immediate replacement.
    for port in [10920,10921,10922]:
        with socket.socket() as s:
            s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);s.bind((tcp.PHONE,port));s.listen()

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as tmp:
        driver=build(pathlib.Path(tmp))
        for variant,overflow in [('qj',False),('heartbeat',False),('ufr',False),('ufr',True),('honda',False),('voge',False)]:run(driver,variant,overflow)

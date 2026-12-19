#!/usr/bin/env python3
"""Local TCP peer for the actual Ford PxcConnection, no device/credentials.
Uses original TailingSocket on macOS and temporary POSIX spelling adaptations on Linux.
Discovery and signed identity are unavailable in this fixture and deliberately fail closed.
Synthetic Annex B bytes test framing only, not decoding/encoding or HID delivery.
"""
import pathlib, socket, struct, subprocess, tempfile, sys, json, time
ROOT=pathlib.Path(__file__).resolve().parents[1]
APP=ROOT/'App'
PHONE='127.0.0.1'; CAR='127.0.0.2' if sys.platform.startswith('linux') else PHONE
STUBS='''import Foundation
struct InstrumentFrameSize { let width: Int; let height: Int }
enum TailingDisplayProfile { case zeehoSEPlus, zeehoAE4i }
struct TailingIdentity {
    var phoneID: String { fatalError("signed identity unavailable in this fixture") }
    static func load() throws -> Self { throw TailingError.protocolFailure("identity unavailable in test") }
    func sign(_ huid: String) throws -> Data { throw TailingError.protocolFailure("identity unavailable in test") }
    func publicKey() throws -> Data { throw TailingError.protocolFailure("identity unavailable in test") }
}
enum NS150LAIdentity { static func fingerprint(_ identity: TailingIdentity) throws -> String { throw TailingError.protocolFailure("identity unavailable in test") } }
enum EasyConnDiscovery {
    struct Endpoint { let address: String; let port: UInt16; let package: String }
    static func find(expected: String?, decodesVogeTXT: Bool, fordLocalIP: String? = nil) -> Endpoint? { fatalError("discovery not enabled in fixture") }
}
enum TailingDiscovery { static func isOnSameSubnet(localIP: String, peerIP: String) -> Bool { localIP == "127.0.0.1" && peerIP == "127.0.0.2" } }
struct VideoCanvas { let width: Int; let height: Int }
struct EasyConnNormalizedTouch { let id: Int; let x: Double; let y: Double }
'''
DRIVER='''import Foundation
@main struct Driver {
    static func main() {
        let candidate = CommandLine.arguments.contains("candidate")
        func makeConn(_ endpoint: EasyConnDiscovery.Endpoint? = nil) -> PxcConnection {
            PxcConnection(localIP: "127.0.0.1", targetIP: "127.0.0.2",
            phone: TailingPhoneInfo(package: "com.personroad.derplay", versionCode: 24, model: "fixture", systemVersion: "fixture", width: 1280, height: 720, rotation: 0),
            dashboard: "TCP fixture", heartbeatInterval: 0.2,
            automotiveAdapter: .init(maxFPS: 60, handshake: .fordPlain),
            fordEndpoint: endpoint, onAutomotiveTouch: { event, size in
                if let event { print("TOUCH \\(event.phase) \\(event.x) \\(event.y) \\(size.width)x\\(size.height) slot=\\(event.slot)") }
                else { print("TOUCH RELEASE") }
            }, onAutomotiveButton: { action, _ in print("BUTTON \\(action)") }, log: { print($0) })
        }
        if candidate {
            let first = makeConn(.init(address: "127.0.0.2", port: 10931, package: ""))
            do { try first.start(); fatalError("unavailable first candidate unexpectedly connected") }
            catch { print("FIRST CANDIDATE FAILED") }
            first.close()
        }
        let conn = makeConn(candidate ? .init(address: "127.0.0.2", port: 10932, package: "fixture") : nil)
        precondition(conn.negotiatedCanvas == nil && conn.negotiatedVideoFormat == nil)
        defer { conn.close(); precondition(conn.negotiatedCanvas == nil) }
        if CommandLine.arguments.contains("cancelProbe") {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) { conn.close() }
        }
        do {
            try conn.start()
            precondition(conn.negotiatedVideoFormat == conn.mediaSize && conn.negotiatedCanvas == conn.mediaSize.canvas)
            if candidate { precondition(conn.automotiveResolvedEndpoint.port == 10932); print("EXPLICIT PORT ACCEPTED") }
            print("READY \\(conn.mediaSize.width)x\\(conn.mediaSize.height)@\\(conn.mediaSize.fps) bitrate=\\(conn.peerVideoBitrate ?? 0)")
            _ = try conn.waitForH264Request()
            try conn.sendEmptyFrame()
            _ = try conn.waitForH264Request()
            try conn.sendH264(Data([0,0,0,1,0x65,0x42]), keyframe: true)
            _ = try conn.waitForH264Request()
            try conn.sendEmptyFrame()
            if CommandLine.arguments.contains("rate") {
                let old = conn.automotiveMediaSnapshot
                _ = try conn.waitForH264Request()
                let current = conn.automotiveMediaSnapshot
                precondition(current.revision > old.revision && current.size.fps == 30 && current.bitrate == 4_000_000)
                let stale = try conn.sendAutomotiveH264(Data([0,0,0,1,0x65,0x41]), keyframe: true, revision: old.revision)
                let nonIDR = try conn.sendAutomotiveH264(Data([0,0,0,1,0x41,0x42]), keyframe: false, revision: current.revision)
                let idr = try conn.sendAutomotiveH264(Data([0,0,0,1,0x65,0x43]), keyframe: true, revision: current.revision)
                precondition(!stale && !nonIDR && idr)
                print("NEW RATE ACCEPTED")
            }
            while true { try conn.checkHealth(); Thread.sleep(forTimeInterval: 0.01) }
        } catch { print("TERMINAL \\(error.localizedDescription)") }
    }
}
'''

def build(work):
    source=(APP/'TailingSocket.swift').read_text()
    if sys.platform.startswith('linux'):
        source=source.replace('import Darwin','import Glibc').replace('Darwin.','Glibc.')
        source=source.replace('SOCK_STREAM, 0','Int32(SOCK_STREAM.rawValue), 0').replace('fd, SHUT_RDWR','fd, Int32(SHUT_RDWR)')
        source=source.replace('count - offset, 0)\n            }\n            if sent','count - offset, Int32(MSG_NOSIGNAL))\n            }\n            if sent')
        source=source.replace('        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))\n','')
        source=source.replace('        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)\n','').replace('fd, IPPROTO_TCP, TCP_NODELAY','fd, Int32(IPPROTO_TCP), TCP_NODELAY')
    elif sys.platform!='darwin': raise RuntimeError('requires macOS or Linux')
    (work/'Socket.swift').write_text(source)
    phone=(APP/'TailingConnection.swift').read_text().split('struct TailingPorts')[0]
    (work/'Stubs.swift').write_text(STUBS+'\n'+phone)
    (work/'Driver.swift').write_text(DRIVER.replace('127.0.0.2', CAR))
    sources = work/'Sources'
    sources.mkdir()
    for name in ('Socket.swift', 'Stubs.swift', 'Driver.swift'):
        (work/name).rename(sources/name)
    automotive = ROOT/'Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn'
    for source_path in (
        APP/'PxcConnection.swift', APP/'TailingProtocol.swift',
        ROOT/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionContracts.swift',
        automotive/'AutomotiveEasyConnAdapter.swift', automotive/'FordPlainProtocol.swift',
        automotive/'PxcSessionPolicies.swift', ROOT/'Sources/TDSCarKitCore/Localization.swift',
    ):
        (sources/source_path.name).write_bytes(source_path.read_bytes())
    core = json.dumps(str(ROOT/'Vendor/OpenCfMotoKit'))
    (work/'Package.swift').write_text(f"""// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "PxcRegression",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: {core})],
    targets: [.executableTarget(name: "PxcRegression",
        dependencies: [.product(name: "OpenCfMotoCore", package: "OpenCfMotoKit")],
        path: "Sources")]
)
""")
    # Do not name the driver main.swift: it defines its own @main entry point.
    build = ['swift', 'build', '--package-path', str(work)]
    subprocess.run(build + ['--product', 'PxcRegression'], check=True)
    binary_dir = subprocess.check_output(build + ['--show-bin-path'], text=True).strip()
    return pathlib.Path(binary_dir)/'PxcRegression'

def exact(s,n):
    result=b''
    while len(result)<n:
        chunk=s.recv(n-len(result))
        if not chunk: raise EOFError('peer closed')
        result+=chunk
    return result

def ctrl(cmd,body=b'',token=123):
    n=16+len(body);return struct.pack('<IIII',cmd,n,cmd^n,token)+body

def aux(cmd,body=b'',token=456): return struct.pack('<HHI',cmd,len(body),token)+body

def readctrl(s):
    cmd,n,xor,token=struct.unpack('<IIII',exact(s,16));assert xor==cmd^n and 16<=n<=65536
    return cmd,token,exact(s,n-16)

def readaux(s):
    cmd,n,token=struct.unpack('<HHI',exact(s,8));return cmd,token,exact(s,n)

def send_fragmented(s,data):
    for i in range(0,len(data),3):s.sendall(data[i:i+3])

def connected(port):
    s=socket.socket();s.settimeout(4);s.bind((CAR,0));s.connect((PHONE,port));return s

def capture(w=4032,h=756,rate=60,bitrate=8_000_000,encoder=2):
    b=bytearray(32);struct.pack_into('<HHII',b,0,w,h,rate,encoder);struct.pack_into('<I',b,20,bitrate);return bytes(b)

def touches(phase,x=100,y=100,slot=0,key=0):return struct.pack('<HHHHH',phase,x,y,slot,key)

def run(driver,case):
    sockets=[]
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1);probe.bind((CAR,10932 if case=='candidate' else 10930));probe.listen();probe.settimeout(5)
        p=subprocess.Popen([str(driver)]+([case] if case in ['headlink','buttons','cancelProbe','rate','candidate','mixed'] else []),stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        try:
            with probe.accept()[0] as invite:
                invite.settimeout(4);cmd,token,body=readctrl(invite);assert cmd==0x70000010 and json.loads(body)['phoneType']=='iPhone'
                if case=='cancelProbe':
                    start=time.monotonic()
                    assert invite.recv(1)==b''
                    out=p.communicate(timeout=3)[0]
                    assert time.monotonic()-start < 3 and 'TERMINAL' in out and 'READY' not in out and '探测#2' not in out
                    assert p.returncode==0
                    print('PASS TCP',case,flush=True)
                    return
                send_fragmented(invite,ctrl(0x70000011,b'{"status":true}',token))
            c=connected(10922);sockets.append(c)
            send_fragmented(c,ctrl(0x10000));assert readctrl(c)==(0x10001,123,b'')
            c.sendall(ctrl(0x10010,b'{"HUName":"fixture"}'));cmd,token,b=readctrl(c);assert cmd==0x10011 and json.loads(b)['packageName']=='com.personroad.derplay'
            if case=='auth':
                c.sendall(ctrl(0x103b0));out=p.communicate(timeout=5)[0];assert '要求身份认证' in out and 'READY' not in out
            else:
                media=connected(10921);sockets.append(media)
                video=connected(10920);sockets.append(video)
                if case=='early':
                    video.sendall(aux(114));out=p.communicate(timeout=5)[0];assert '协商顺序不匹配' in out and 'READY' not in out
                elif case=='codec':
                    media.sendall(aux(16,capture(encoder=3)));out=p.communicate(timeout=5)[0];assert 'H.264' in out and 'READY' not in out
                else:
                    media.sendall(aux(48));assert readaux(media)==(49,456,struct.pack('<II',5002,1))
                    send_fragmented(media,aux(16,capture()));assert readaux(media)==(17,456,struct.pack('<IHH',2,4032,756))
                    media.sendall(aux(112));assert readaux(media)==(113,456,b'')
                    if case=='provisional':
                        # A rejected provisional socket must not kill the real owners.
                        for _ in range(15):
                            with connected(10922) as extra:
                                extra.sendall(ctrl(0x10000)); assert extra.recv(1)==b''
                        with connected(10922) as extra:
                            extra.sendall(ctrl(0x10010,b'not-json'));assert extra.recv(1)==b''
                        push=connected(10922);sockets.append(push)
                        push.sendall(ctrl(0x20000)); assert readctrl(push)==(0x20001,123,b'')
                        c.sendall(ctrl(0x70000000));assert readctrl(c)[0]==0x70000001
                    if case=='idleProvisional':
                        # Unassigned connection cannot keep itself alive with heartbeats.
                        with connected(10922) as extra:
                            extra.sendall(ctrl(0x70000000)); assert extra.recv(1)==b''
                        # An idle or partial first header must time out without harming the session.
                        with connected(10922) as idle, connected(10922) as partial:
                            partial.sendall(ctrl(0x20000)[:3])
                            idle.settimeout(5); partial.settimeout(5)
                            assert idle.recv(1)==b'' and partial.recv(1)==b''
                        push=connected(10922);sockets.append(push)
                        push.sendall(ctrl(0x20000)); assert readctrl(push)==(0x20001,123,b'')
                        c.sendall(ctrl(0x70000000));assert readctrl(c)[0]==0x70000001
                    if case=='auxBusiness':
                        c.sendall(ctrl(0x10760,b'{"status":2}'));assert readctrl(c)==(0x10761,123,b'')
                        c.sendall(ctrl(0x10760,b'{"status":true}'));assert readctrl(c)[0]==0x80000020
                        c.sendall(ctrl(0x10600,b'123'));assert readctrl(c)[0]==0x80000020
                        c.sendall(ctrl(0x10600,bytes(16)));assert readctrl(c)==(0x80000010,123,b'')
                        c.sendall(ctrl(0x10630));assert readctrl(c)==(0x80000010,123,b'')
                        c.sendall(ctrl(0x30030));c.sendall(ctrl(0x70000000));assert readctrl(c)[0]==0x70000001
                    if case=='duplicate':
                        for port in [10921,10920]:
                            d=connected(port);sockets.append(d);assert d.recv(1)==b''
                    if case=='buttons':
                        c.sendall(ctrl(0x10350,b'{"code":4162,"type":2}'));assert readctrl(c)==(0x10351,123,b'') # no video sent yet
                    # Burst requests cannot collapse into one; first frame unavailable -> empty.
                    video.sendall(aux(114)*3)
                    assert exact(video,4)==b'\0'*4
                    assert exact(video,4)==struct.pack('<I',6) and exact(video,6)==b'\0\0\0\1\x65\x42'
                    assert exact(video,4)==b'\0'*4
                    if case=='mixed':
                        c.sendall(ctrl(0x40010,touches(0x100)));c.sendall(ctrl(0x40010,touches(2,101,102)));c.sendall(ctrl(0x40010,touches(0,200,200,5)));c.sendall(ctrl(0x40010,touches(1,200,200,5)));c.sendall(ctrl(0x40010,touches(1,101,102)))
                        c.sendall(ctrl(0x10350,b'{"code":4161,"type":2}'));assert readctrl(c)==(0x10351,123,b'')
                        media.sendall(aux(32,touches(2,200,300,17)[:8]));media.sendall(aux(32,touches(2,300,400,42,0x1234)+bytes(8)))
                        media.sendall(aux(32,touches(2,999,999,99)));media.sendall(aux(32,touches(3,303,404,42,0x9876)+bytes(8)))
                        media.sendall(aux(32,touches(1,200,300,17)[:8]));media.sendall(aux(32,touches(4,key=1042)));media.sendall(aux(32,touches(4,key=1044)))
                    elif case=='headlink':
                        media.sendall(aux(32,touches(2)));media.sendall(aux(32,touches(3,101,102)))
                        media.sendall(aux(32,touches(2,300,400,1)));media.sendall(aux(32,touches(1,100,100)))
                        media.sendall(aux(32,touches(3,303,404,1)));media.sendall(aux(32,touches(3,999,999)))
                        for key in (1042,1043,1044): media.sendall(aux(32,touches(4,key=key)))
                    else:
                        media.sendall(aux(32,touches(3,999,999))) # move without a down: ignore
                        c.sendall(ctrl(0x40010,touches(0x100)));c.sendall(ctrl(0x40010,touches(2,101,102)))
                        c.sendall(ctrl(0x10350,b'{"code":4161,"type":2,"private":"DO_NOT_LOG"}'));assert readctrl(c)==(0x10351,123,b'')
                        c.sendall(ctrl(0x10350,b'{"code":true,"type":2}'));assert readctrl(c)[0]==0x80000020
                        if case=='buttons':
                            for key,kind in [(4161,3),(4161,4),(4176,2),(4160,2),(4163,2),(4224,2),(4359,2),(4167,2)]:
                                c.sendall(ctrl(0x10350,json.dumps(dict(code=key,type=kind)).encode()));assert readctrl(c)==(0x10351,123,b'')
                    # Barrier on the same socket ensures touch callbacks are processed before close.
                    if case in ('headlink','mixed'):media.sendall(aux(64));assert readaux(media)[0]==65
                    else:c.sendall(ctrl(0x70000000));assert readctrl(c)[0]==0x70000001
                    if case=='rate':
                        media.sendall(aux(16,capture(rate=30,bitrate=4_000_000)));assert readaux(media)==(17,456,struct.pack('<IHH',2,4032,756))
                        video.sendall(aux(114));assert exact(video,4)==struct.pack('<I',6) and exact(video,6)==b'\0\0\0\1\x65\x43'
                    if case=='resize':
                        media.sendall(aux(16,capture(2016,756)));out=p.communicate(timeout=5)[0];assert '媒体参数变化' in out
                    else:
                        media.shutdown(socket.SHUT_RDWR);media.close();out=p.communicate(timeout=5)[0]
                    assert 'READY 4032x756@60 bitrate=8000000' in out
                    assert 'TOUCH down 100 100' in out and 'TOUCH move 101 102' in out and 'TOUCH RELEASE' in out
                    if case=='mixed':assert 'TOUCH down 200 200 4032x756 slot=5' in out and 'TOUCH down 200 300 4032x756 slot=17' in out and 'TOUCH down 300 400 4032x756 slot=42' in out and 'TOUCH move 303 404' in out and 'TOUCH down 999 999 4032x756 slot=99' in out
                    if case=='headlink':assert 'TOUCH down 300 400' in out and 'TOUCH move 303 404' in out and 'slot=1' in out and 'TOUCH move 999 999' not in out
                    if case=='rate':assert 'NEW RATE ACCEPTED' in out
                    if case=='candidate':assert 'FIRST CANDIDATE FAILED' in out and 'EXPLICIT PORT ACCEPTED' in out
                    if case!='headlink':assert 'code=4161 type=2' in out and 'DO_NOT_LOG' not in out
                    actions=[line.split(' ',1)[1] for line in out.splitlines() if line.startswith('BUTTON ')]
                    assert actions==(['next','play','pause','back','select','playPause'] if case=='buttons' else ['home','back'] if case=='headlink' else ['next','home','back'] if case=='mixed' else ['next']), (case,actions,out)
            assert p.returncode==0
            print('PASS TCP',case,flush=True)
        finally:
            for s in sockets:s.close()
            if p.poll() is None:p.kill();p.wait()

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as td:
        driver=build(pathlib.Path(td))
        for case in ['mixed','ford','headlink','duplicate','resize','early','codec','auth','ford','buttons','provisional','idleProvisional','cancelProbe','rate','auxBusiness']+(['candidate'] if sys.platform.startswith('linux') else []):run(driver,case)

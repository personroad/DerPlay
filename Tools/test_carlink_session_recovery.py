#!/usr/bin/env python3
"""Exercise production Swift Direct/Relay lifecycle against recorded platform/ABI mocks.
No real Apple Network/AVFoundation or Rust execution; native retirement checked structurally.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
direct = (root/'App/Protocols/CarLink/CarLinkDirect.swift').read_text()
relay = (root/'App/Protocols/CarLink/CarLinkRelay.swift').read_text()
native = (root/'App/Protocols/CarLink/Native/src/lib.rs').read_text()
start = native[native.index('fn cw_clink_open('):native.index('fn cw_clink_format(')]
close = native[native.index('fn cw_clink_close('):native.index('#[cfg(test)]\nmod picture_tests')]
assert 'static RETIRING: Mutex<Vec<Box<Session>>>' in native
assert start.index('RETIRING.lock()') < start.index('retiring.retain(') < start.index('if !retiring.is_empty()') < start.index('start(head, local,')
assert close.index('RETIRING.lock()') < close.index('Box::from_raw(session)') < close.index('session.events.cancel()') < close.index('session.output.close()') < close.index('if !session.output.await_closed(Duration::from_secs(3))') < close.index('retiring.push(session)')

# Keep both complete classes. Platform types and ABI calls are deliberately mocks;
# the actual timer, state, guards, callback routing and lifecycle methods are compiled.
fixture = r'''
import Foundation
func CWL(_ text: String, _ args: [String] = []) -> String { text }
struct ReceiverConfiguration { static func wifiIPv4Address() -> String? { "192.0.2.2" } }
struct TouchPoint { let id: Int; let x: Double; let y: Double }
enum CarPlayControl { case home, back, select, knobPrevious, knobNext, playPause, next, previous, siri, hookSwitch }
enum VideoCodec { case h264, h265
    func parameterSet(_ data: Data) -> Int? { nil }
    func isRandomAccess(_ data: Data) -> Bool { true }
}
struct VehiclePCM16 { let data = Data([0, 0]); let sampleRate: UInt32 = 8000; let channels: UInt8 = 1; let formatKey: UInt32 = 1 }
struct VideoParameterSets {
    init(codec: VideoCodec) {}
    var isComplete: Bool { true }
    mutating func absorb(_ data: Data) -> Bool { false }
    func decoderConfigurationRecord() throws -> Data { Data([1]) }
    func codecString() throws -> String { "avc1" }
    func h264PresentationDimensions() -> CGSize? { CGSize(width: 640, height: 480) }
}
enum AnnexB {
    static func units(in data: Data) throws -> [Data] { [data] }
    static func lengthPrefixed(_ data: [Data]) throws -> Data { data.reduce(Data(), +) }
}
struct OutputPictureSnapshot {
    struct Format { let codec: String; let width: Int; let height: Int }
    let sessionID: UUID; let format: Format?; let fps: Double?
}
// Every native open returns the same address: deliberate allocator-reuse stress.
var abiOpen = 0, abiClose = 0, abiPoll = 0, abiReply = 0, abiMedia = 0
var events = [[String: Any]]()
var nativeBusy = false
func cw_clink_open(_ h: String, _ l: String, _ d: String) -> OpaquePointer? {
    guard !nativeBusy else { return nil }; abiOpen += 1; return OpaquePointer(bitPattern: 1)
}
func cw_clink_close(_ s: OpaquePointer) { abiClose += 1; events.removeAll() }
func cw_clink_poll(_ s: OpaquePointer, _ p: UnsafeMutablePointer<UInt8>?, _ cap: Int) -> Int {
    abiPoll += 1
    guard !events.isEmpty else { return 0 }
    let data = try! JSONSerialization.data(withJSONObject: events.removeFirst())
    precondition(data.count <= cap)
    for (i, b) in data.enumerated() { p![i] = b }
    return data.count
}
func cw_clink_reply(_ s: OpaquePointer, _ v: String) { abiReply += 1 }
func cw_clink_format(_ s: OpaquePointer, _ p: UnsafePointer<UInt8>?, _ n: Int, _ f: UInt32) -> Bool { true }
func cw_clink_video(_ s: OpaquePointer, _ p: UnsafePointer<UInt8>?, _ n: Int, _ pts: Int64, _ key: Bool) { abiMedia += 1 }
func cw_clink_picture_snapshot(_ s: OpaquePointer, _ c: inout UInt32, _ w: inout UInt32, _ h: inout UInt32, _ f: inout Double) -> Bool { false }
func cw_clink_aac_format(_ s: OpaquePointer) {}
func cw_clink_aac(_ s: OpaquePointer, _ p: UnsafePointer<UInt8>?, _ n: Int, _ pts: Int64) { abiMedia += 1 }
func cw_clink_voice_format(_ s: OpaquePointer, _ stream: UInt32, _ rate: UInt32, _ c: UInt8, _ phone: Bool) {}
func cw_clink_voice_packet(_ s: OpaquePointer, _ stream: UInt32, _ p: UnsafePointer<UInt8>?, _ n: Int, _ pts: Int64) { abiMedia += 1 }
func cw_clink_request_mic(_ s: OpaquePointer, _ stream: UInt32, _ rate: UInt32) { abiMedia += 1 }
struct NWEndpoint {
    struct Host { init(_ s: String) {} }
    struct Port { init?(rawValue: UInt16) { if rawValue == 0 { return nil } } }
}
struct NWProtocolTCP { class Options { var noDelay = false } }
struct NWParameters { init(tls: Int?, tcp: NWProtocolTCP.Options) {} }
final class NWConnection {
    enum State { case ready, failed(NSError), cancelled }
    enum SendCompletion { case contentProcessed((NSError?) -> Void) }
    static var last: NWConnection?
    var stateUpdateHandler: ((State) -> Void)?
    var receives = [(Data?, Int?, Bool, NSError?) -> Void]()
    var sends = [(Data, (NSError?) -> Void)]()
    var cancelled = false
    init(host: NWEndpoint.Host, port: NWEndpoint.Port, using: NWParameters) { Self.last = self }
    func start(queue: DispatchQueue) {}
    func cancel() { cancelled = true }
    func receive(minimumIncompleteLength: Int, maximumLength: Int, completion: @escaping (Data?, Int?, Bool, NSError?) -> Void) { receives.append(completion) }
    func send(content: Data, completion: SendCompletion) { if case .contentProcessed(let cb) = completion { sends.append((content, cb)) } }
}
'''
checks = r'''
extension CarLinkDirect {
    var testRun: UUID { outputPictureSessionID }
    var testActive: Bool { session != nil }
    func testPoll(_ run: UUID) { poll(run: run) }
    func testAddress(_ now: Double) -> Bool { networkIsValid(now: now) }
    func forceAddressCheck() { nextNetworkCheck = 0 }
}
extension CarLinkRelay {
    var testActive: Bool { connection != nil }
    var testPending: Int { pendingBytes }
}
let queue = DispatchQueue(label: "carlink.fixture")
queue.sync {
    var ip: String? = "192.0.2.2"
    let d = CarLinkDirect(queue: queue)
    var pairing: UUID?, pairEnded = 0, keys = 0, touches = 0, keyframes = 0, states = [String]()
    d.onPairing = { _, id in pairing = id }
    d.onPairingEnded = { pairEnded += 1; precondition(!d.testActive) }
    d.onControl = { _ in keys += 1 }
    d.onTouches = { _ in touches += 1; precondition(!d.testActive) }
    d.onKeyframe = { keyframes += 1 }
    d.onState = { states.append($0) }
    func begin() { d.start(headUnit: "192.0.2.1", localIP: "192.0.2.2", fps: 30, currentAddress: { ip }) }
    ip = nil; begin(); precondition(!d.testActive && abiOpen == 0)
    ip = "192.0.2.2"; begin(); precondition(d.testActive && abiOpen == 1)
    let a = d.testRun
    events = [["type":"pin"]]; d.testPoll(a); let oldPair = pairing!
    d.stop(); precondition(abiClose == 1 && pairEnded == 1 && touches == 1)
    d.stop(); precondition(abiClose == 1)
    nativeBusy = true; begin(); precondition(!d.testActive && abiOpen == 1)
    nativeBusy = false; begin(); precondition(d.testActive && abiOpen == 2)
    let b = d.testRun; precondition(a != b)
    events = [["type":"pin"], ["type":"key", "code":0]]
    let oldPollCount = abiPoll; d.testPoll(a); precondition(abiPoll == oldPollCount)
    d.testPoll(b); precondition(keys == 1 && pairing != oldPair)
    d.reply("123456", to: oldPair); precondition(abiReply == 0)
    d.reply("123456", to: pairing!); precondition(abiReply == 1)
    // Short address outage returns to the same local address: no retirement.
    d.forceAddressCheck(); precondition(d.testAddress(100))
    ip = nil; precondition(d.testAddress(101)); precondition(d.testAddress(103))
    ip = "192.0.2.2"; precondition(d.testAddress(104))
    ip = nil; precondition(d.testAddress(105)); precondition(!d.testAddress(108))
    // Force the real poll path to inspect a changed address.
    ip = "192.0.2.3"; d.forceAddressCheck(); d.testPoll(b)
    precondition(!d.testActive && abiClose == 2)
    ip = "192.0.2.2"; begin(); let c = d.testRun
    let owner = UUID()
    d.append(Data([1]), codec: .h264); d.appendAAC(Data([2]), pts: 1)
    d.appendVoice(VehiclePCM16(), stream: 1, owner: owner, telephony: false, pts: 1)
    var mic = 0; d.requestMic(1, owner: owner, rate: 8000) { _ in mic += 1 }
    let before = abiMedia; precondition(before == 4)
    events = [["type":"error", "message":"fixture"], ["type":"key", "code":0], ["type":"keyframe"], ["type":"pin"], ["type":"mic", "stream":1, "data":Array(repeating: UInt8(0), count: 320)]]
    d.testPoll(c); precondition(keys == 1 && keyframes == 0 && mic == 0)
    d.append(Data([1]), codec: .h264); d.appendAAC(Data([2]), pts: 1)
    d.appendVoice(VehiclePCM16(), stream: 1, owner: owner, telephony: false, pts: 1)
    d.requestMic(1, owner: owner, rate: 8000) { _ in }
    precondition(abiMedia == before && d.outputPictureSnapshot() == nil)
    events = [["type":"state", "value":"Ended"]]; d.testPoll(c)
    precondition(!d.testActive && abiClose == 3)
    // Healthy reconnect restores media and rejects an old generation even when pointer reused.
    begin(); let fresh = d.testRun
    events = [["type":"state", "value":"Playing"]]
    d.testPoll(c); precondition(keyframes == 0); d.testPoll(fresh); precondition(keyframes == 1)
    d.append(Data([1]), codec: .h264); precondition(abiMedia == before + 1)
    d.stop(); precondition(abiClose == 4)
    // Repeated Network ready, stale send/receive/state callbacks and stop ordering.
    let r = CarLinkRelay(queue: queue)
    var rKeys = 0, rStates = 0, rReleases = 0
    r.onState = { _ in rStates += 1 }
    r.onKeyframe = { rKeys += 1 }
    r.onTouches = { _ in rReleases += 1; precondition(!r.testActive && r.testPending == 0) }
    r.start(host:"192.0.2.1", port:24890, fps:30); let first = NWConnection.last!
    let oldState = first.stateUpdateHandler!
    oldState(.ready); oldState(.ready)
    precondition(first.sends.count == 1 && first.receives.count == 1)
    let oldSend = first.sends[0].1, oldReceive = first.receives[0]
    r.start(host:"192.0.2.1", port:24890, fps:30); let second = NWConnection.last!
    precondition(first.cancelled && rReleases == 1)
    second.stateUpdateHandler!(.ready); let queued = r.testPending
    let error = NSError(domain:"fixture", code:1)
    oldState(.failed(error)); oldSend(error); oldReceive(nil, nil, true, error)
    precondition(r.testActive && r.testPending == queued && second.receives.count == 1)
    second.sends[0].1(nil); precondition(r.testPending == 0)
    r.stop(); precondition(second.cancelled && !r.testActive && rReleases == 2)
}
print("PASS: production Swift Direct/Relay lifecycle with mock platform and C ABI; address lease, reused pointer, pairing/media guards, stale relay callbacks, reopen and cancellation")
'''
with tempfile.TemporaryDirectory() as td:
    p = Path(td)
    # Drop only framework imports and the unrelated PCM converter; preserve both classes.
    (p/'main.swift').write_text(fixture + '\n' + direct[direct.index('final class CarLinkDirect'):]+ '\n'+relay[relay.index('final class CarLinkRelay'):]+ '\n'+checks)
    subprocess.run(['swiftc','-swift-version','5','-D','CARLINK_DIRECT',str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=90)
    subprocess.run([str(p/'test')],check=True,timeout=15)
print('PASS: native retirement ordering structural checks only; actual Rust compilation/worker teardown requires native toolchain')

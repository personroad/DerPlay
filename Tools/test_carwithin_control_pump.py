#!/usr/bin/env python3
"""Actual upstream RTSP parser + extracted pump. On macOS use actual ControlCipher;
on Linux a tagged reversible record fixture verifies byte routing only, not crypto.
"""
from pathlib import Path
import subprocess, tempfile, sys
ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / 'Sources/TDSCarKitCore'
PUMP = ROOT / 'Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/ControlMessagePump.swift'
IO = PUMP.with_name("ControlConnectionIO.swift")
fixture = r'''
import Foundation
#if canImport(CryptoKit)
import CryptoKit
private func pair() -> (ControlCipher, ControlCipher) {
    let a = SymmetricKey(size: .bits256), b = SymmetricKey(size: .bits256)
    return (ControlCipher(readKey: a, writeKey: b), ControlCipher(readKey: b, writeKey: a))
}
#else
// Deliberately not cryptography. Length-prefixed XOR verifies handoff of exact
// record bytes, partial record buffering, and encrypted response ordering only.
final class ControlCipher {
    private var pending = Data()
    func encrypt(_ bytes: Data) throws -> Data {
        precondition(bytes.count < 65536)
        return Data([UInt8(bytes.count >> 8), UInt8(truncatingIfNeeded: bytes.count)]) + Data(bytes.map { $0 ^ 0xa5 })
    }
    func receive(_ bytes: Data) throws -> Data {
        pending.append(bytes); var plain = Data()
        while pending.count >= 2 {
            let size = Int(pending[pending.startIndex]) * 256 + Int(pending[pending.startIndex + 1])
            guard pending.count >= size + 2 else { break }
            plain.append(contentsOf: pending.dropFirst(2).prefix(size).map { $0 ^ 0xa5 })
            pending = Data(pending.dropFirst(size + 2))
        }
        return plain
    }
}
private func pair() -> (ControlCipher, ControlCipher) { (ControlCipher(), ControlCipher()) }
#endif
func request(_ method: String, _ target: String, _ cseq: Int, body: Data = Data()) -> Data {
    Data("\(method) \(target) RTSP/1.0\r\nCSeq: \(cseq)\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
}
final class Harness {
    let pump = ControlMessagePump<RTSPParser, ControlCipher>(parser: RTSPParser())
    let receiver: ControlCipher, peer: ControlCipher
    var ready = false, verified = 0, negotiated = 0
    var seen: [String] = [], writes: [Data] = [], events: [String] = []
    init() { (receiver, peer) = pair() }
    func feed(_ data: Data) throws {
        try pump.receive(data, parse: { try $0.append($1, maximumRequests: 1).first },
            takeBufferedData: { $0.takeBufferedData() }, decrypt: { try $0.receive($1) }, encrypt: { try $0.encrypt($1) },
            respond: { req in
                self.seen.append(req.target); self.events.append("respond:" + req.target)
                if req.target == "/pair-verify" {
                    precondition(!self.pump.isEncrypted && req.body == Data([3]))
                    self.ready = true
                } else if req.target == "/encrypted" { precondition(self.pump.isEncrypted && self.verified == 1) }
                return RTSPResponse(body: Data(req.target.utf8)).encoded(for: req)
            }, send: { self.writes.append($0); self.events.append("send") }, negotiateCipher: {
                guard self.ready else { return nil }; self.negotiated += 1; return self.receiver
            }, onVerified: { self.verified += 1; self.events.append("verified") })
    }
}
@main struct Main {
    static func main() throws {
        // Plaintext requests in the same receive, then verify M4 followed by a
        // fragmented encrypted record in the same TCP chunk.
        let h = Harness()
        let a = request("OPTIONS", "/one", 1) + request("GET", "/two", 2)
        try h.feed(Data(a.prefix(13))); precondition(h.writes.isEmpty)
        try h.feed(Data(a.dropFirst(13))); precondition(h.seen == ["/one", "/two"] && h.writes.count == 2 && !h.pump.isEncrypted)
        let m3 = request("POST", "/pair-verify", 3, body: Data([3]))
        let encrypted = try h.peer.encrypt(request("POST", "/encrypted", 4) + request("GET", "/encrypted", 5))
        try h.feed(m3 + Data(encrypted.prefix(1)))
        precondition(h.pump.isEncrypted && h.writes.count == 3 && h.verified == 1 && h.negotiated == 1)
        precondition(String(decoding: h.writes[2], as: UTF8.self).contains("CSeq: 3"))
        precondition(h.events.suffix(3) == ["respond:/pair-verify", "send", "verified"])
        try h.feed(Data(encrypted.dropFirst(1)))
        precondition(h.seen == ["/one", "/two", "/pair-verify", "/encrypted", "/encrypted"])
        precondition(h.writes.count == 5 && h.verified == 1 && h.negotiated == 1)
        let fourth = try h.peer.receive(h.writes[3]), fifth = try h.peer.receive(h.writes[4])
        precondition(String(decoding: fourth, as: UTF8.self).contains("CSeq: 4"))
        precondition(String(decoding: fifth, as: UTF8.self).contains("CSeq: 5"))
        try h.feed(Data()); precondition(h.writes.count == 5)
        // A completely coalesced M3+encrypted request must also switch once.
        let coalesced = Harness()
        try coalesced.feed(m3 + coalesced.peer.encrypt(request("GET", "/encrypted", 4)))
        precondition(coalesced.writes.count == 2 && coalesced.verified == 1)
        // Malformed requests must not reach the responder or create a write.
        let invalid = Harness()
        do { try invalid.feed(Data("NOT A REQUEST\r\n\r\n".utf8)); preconditionFailure("accepted malformed RTSP") }
        catch { precondition(invalid.seen.isEmpty && invalid.writes.isEmpty && !invalid.pump.isEncrypted) }
        // Exercise the real network-independent receive loop with manually delivered
        // completions; only the NWConnection callback is substituted.
        final class ReadFixture {
            var pending: ControlConnectionIO.Completion?
            var reads = 0
            func read(_ completion: @escaping ControlConnectionIO.Completion) {
                precondition(pending == nil); pending = completion; reads += 1
            }
            func deliver(_ data: Data?, _ complete: Bool = false, _ error: Error? = nil) {
                let next = pending!; pending = nil; next(data, complete, error)
            }
        }
        enum ReadError: Error { case failure }
        for mode in ["eof", "error", "stale", "malformed"] {
            let reader = ReadFixture(), actual = Harness()
            var current = true, finished = 0, rejected = 0
            ControlConnectionIO.receive(read: reader.read, isCurrent: { current }, process: actual.feed,
                finish: { finished += 1 }, reject: { _ in rejected += 1 })
            let wire = request("GET", "/terminal", 1)
            reader.deliver(Data(wire.prefix(9))); precondition(reader.reads == 2 && actual.seen.isEmpty)
            if mode == "stale" { current = false; reader.deliver(Data(wire.dropFirst(9)), true); precondition(finished == 0 && actual.seen.isEmpty) }
            else if mode == "malformed" { reader.deliver(Data("!\r\n\r\n".utf8)); precondition(finished == 1 && rejected == 1 && actual.seen.isEmpty) }
            else {
                reader.deliver(Data(wire.dropFirst(9)), mode == "eof", mode == "error" ? ReadError.failure : nil)
                precondition(finished == 1 && actual.seen == ["/terminal"] && rejected == 0)
            }
            precondition(reader.reads == 2 && reader.pending == nil)
        }
        print("PASS: actual control read loop: terminal bytes before retirement, stale completion, parser rejection, one outstanding read")
        #if canImport(CryptoKit)
        print("PASS: actual RTSP parser and ControlCipher: fragmentation, coalesced encrypted transition, M4 plaintext and malformed input")
        #else
        print("PASS: actual RTSP parser and pump with tagged record fixture: fragmentation, coalesced transition, response order and malformed input; real CryptoKit not tested")
        #endif
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path/'Main.swift').write_text(fixture)
    sources = [CORE/'Binary.swift', CORE/'Localization.swift', CORE/'RTSP.swift', PUMP, IO]
    if sys.platform == 'darwin': sources.append(CORE/'Pairing.swift')
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',*map(str,sources),str(path/'Main.swift'),'-o',str(path/'test')],check=True)
    subprocess.run([str(path/'test')],check=True)

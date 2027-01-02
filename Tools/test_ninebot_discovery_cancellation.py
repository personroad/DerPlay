#!/usr/bin/env python3
"""Loopback regression: exact production probe + wire + UDP socket implementation.
On Linux only POSIX spelling and sockaddr/SO_NOSIGPIPE portability are adapted.
This is not UIKit, Apple networking or physical instrument acceptance.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
output = (ROOT/'App/NinebotOutput.swift').read_text()
probe = output[output.index('    enum Mode {'):output.index('    typealias DecoderFactory')]
ui = (ROOT/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
# Verify the actual caller owns the probe and invalidates before releasing it.
cancel = ui.split('private func cancelNinebotAutoStartProbe() {', 1)[1].split('    private func ensureInstrumentAutoStartTimer()', 1)[0]
assert cancel.index('deviceAutoStart.invalidate()') < cancel.index('probe.cancel()')
for start, end in [('private func toggleReceiver()', 'let startupAt ='), ('private func backgrounded()', 'guard running else'), ('private func stop(reason:', 'localStartupID = nil')]:
    assert 'cancelNinebotAutoStartProbe()' in ui.split(start,1)[1].split(end,1)[0], start
assert 'discovery: ninebotProbe' in ui
assert 'self.deviceAutoStart.finish(ticket)' in ui
assert 'guard verified, current,' in ui
socket = (ROOT/'App/NinebotUDPSocket.swift').read_text()
if sys.platform == 'linux':
    socket = socket.replace('import Darwin','import Glibc').replace('Darwin.', 'Glibc.')
    socket = socket.replace('SOCK_DGRAM, 0)', 'Int32(SOCK_DGRAM.rawValue), 0)')
    socket = socket.replace("bytes.count, MSG_DONTWAIT)", "bytes.count, Int32(MSG_DONTWAIT))")
    socket = socket.replace('            var noSigPipe: Int32 = 1\n            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout.size(ofValue: noSigPipe)))\n','')
    socket = socket.replace('        value.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)\n','')
else:
    assert sys.platform == 'darwin', sys.platform

fixture = r'''import Foundation
func CWL(_ s: String, _ args: [String] = []) -> String { s }
final class NinebotOutput {
PROBE
}
final class ResultBox: @unchecked Sendable {
    let lock = NSLock(); private var result: Bool?
    func set(_ value: Bool) { lock.withLock { result = value } }
    func get() -> Bool? { lock.withLock { result } }
}
let port = NinebotH264Packetizer.controlPort
let local = "127.0.0.1", remote = "127.0.0.2"
func bindLocal() throws -> NinebotUDPSocket {
    try NinebotUDPSocket(localIP: local, localPort: port, remoteIP: remote, remotePort: port)
}
let peer = try NinebotUDPSocket(localIP: remote, localPort: port, remoteIP: local, remotePort: port)
func waitPacket() throws -> Data {
    let end = ProcessInfo.processInfo.systemUptime + 2
    while ProcessInfo.processInfo.systemUptime < end {
        if let data = try peer.receive() { return data }
        Thread.sleep(forTimeInterval: 0.001)
    }
    fatalError("probe did not send")
}
func reply(_ packet: Data, wide: Bool) -> Data {
    let counter = packet[12..<16].enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) }
    var bytes = NinebotH264Packetizer.heartbeat(counter: counter); bytes[7] = 1
    if wide { bytes[3] = 5; bytes.append(contentsOf: [1,0,0,0]) }
    return bytes
}
func run(_ mode: NinebotOutput.Mode, cancel: Bool, wide: Bool, expected: Bool) throws {
    let probe = NinebotOutput.DiscoveryProbe(), result = ResultBox(), done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        result.set(NinebotOutput.verifyInstrument(localIP: local, targetIP: remote, mode: mode, discovery: probe)); done.signal()
    }
    let packet = try waitPacket()
    if cancel {
        do { let s = try bindLocal(); s.close(); fatalError("port already released") }
        catch let error as NinebotSocketError { precondition(error.isAddressInUse) }
        probe.cancel()
        let replacement = try bindLocal()
        try peer.send(reply(packet, wide: wide), retryOnBackpressure: false)
        precondition(done.wait(timeout: .now()+2) == .success && result.get() == false)
        probe.cancel() // idempotent; cannot close replacement descriptor
        let received = try replacement.receive()
        precondition(received == reply(packet, wide: wide))
        replacement.close()
    } else {
        try peer.send(reply(packet, wide: wide), retryOnBackpressure: false)
        precondition(done.wait(timeout: .now()+2) == .success && result.get() == expected)
        let replacement = try bindLocal(); replacement.close()
    }
}
let preCancelled = NinebotOutput.DiscoveryProbe(); preCancelled.cancel()
precondition(!NinebotOutput.verifyInstrument(localIP: local, targetIP: remote, mode: .fiveInch, discovery: preCancelled))
for _ in 0..<20 { try run(.fiveInch, cancel: true, wide: false, expected: false) }
try run(.fiveInch, cancel: false, wide: false, expected: true)
try run(.sevenInch, cancel: false, wide: true, expected: true)
try run(.sevenInch, cancel: false, wide: false, expected: false)
try run(.fiveInch, cancel: false, wide: true, expected: false)
try run(.fourThreeInch, cancel: false, wide: false, expected: true)
peer.close()
print("PASS: pre-cancel, 20 live cancellations with actual UDP bind contention and immediate rebind, exact-mode reply/mismatch cases")
'''.replace('PROBE',probe)
with tempfile.TemporaryDirectory() as td:
    p=Path(td)
    (p/'main.swift').write_text(fixture)
    (p/'Socket.swift').write_text(socket)
    wire=ROOT/'Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift'
    subprocess.run(['swiftc','-swift-version','5',str(p/'main.swift'),str(p/'Socket.swift'),str(wire),'-o',str(p/'test')],check=True,timeout=60)
    subprocess.run([str(p/'test')],check=True,timeout=30)

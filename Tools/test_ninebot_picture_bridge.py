#!/usr/bin/env python3
"""Compile production NinebotKCPVideo.swift with real ikcp C/header and a socket mock.
Apple socket/encoder integration still requires iOS compilation and the instrument.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as td:
    p=Path(td)
    (p/'main.swift').write_text(r'''
import Foundation
func CWL(_ s: String) -> String { s }
enum NinebotSocketError: Error { case temporary; var isTransient: Bool { true } }
final class NinebotUDPSocket {
    var written = [Data]()
    var reject = false
    func receive() throws -> Data? { nil }
    func send(_ data: Data, retryOnBackpressure: Bool) throws {
        if reject { throw NinebotSocketError.temporary }
        written.append(data)
    }
}
let socket = NinebotUDPSocket()
let link = try NinebotKCPVideo(socket: socket, conversation: 17, resumeAt: UInt32.max)
let format = OutputPictureSnapshot.Format(codec: "H.264", width: 1280, height: 720)
let offered = try link.enqueueFrame([Data(repeating: 0x55, count: 1400), Data(repeating: 0x66, count: 100)], pictureFormat: format)
precondition(offered && link.outputPictureSnapshot()?.format == nil)
let now = ProcessInfo.processInfo.systemUptime
socket.reject = true
_ = try link.poll(at: now)
precondition(link.outputPictureSnapshot()?.format == nil && socket.written.isEmpty)
socket.reject = false
_ = try link.poll(at: now + 1)
precondition(link.outputPictureSnapshot()?.format == format && !socket.written.isEmpty)
let first = link.outputPictureSnapshot()
_ = try link.poll(at: now + 2)
precondition(link.outputPictureSnapshot() == first && first?.fps == nil)
print("PASS: production Swift KCP output, real C packetizer, sequence wrap, enqueue and rejected-write exclusion, complete successful retransmission")
''')
    subprocess.run(['clang','-std=c99','-c',str(root/'App/ikcp.c'),'-o',str(p/'ikcp.o')],check=True,timeout=30)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-import-objc-header',str(root/'App/ikcp.h'),str(p/'ikcp.o'),str(root/'App/NinebotKCPVideo.swift'),str(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=90)
    subprocess.run([str(p/'test')],check=True,timeout=10)

#!/usr/bin/env python3
"""Run the actual Swift CarLife framing code across localhost TCP against a
separately supplied, unmodified carlife_pc_tool checkout. Not an app/session test.
Usage: python3 Tools/test_carlife_tcp_framing.py /path/to/carlife_pc_tool
"""
import argparse
from pathlib import Path
import socket
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('peer', type=Path)
args = parser.parse_args()
sys.path.insert(0, str(args.peer.resolve()))
from protocol import framing as peer  # external test source, not a production dependency
root = Path(__file__).resolve().parents[1]
source = (root / 'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
framing = source[source.index('struct CarLifeMessage {'):source.index('// MARK: - Protobuf subset')]
fixture = 'import Foundation\n' + framing + r'''
let channel = Int(CommandLine.arguments[1])!
var buffer = Data()
var count = 0
while count < 3 {
    // Small reads intentionally split headers and payloads; the real parser
    // must retain bytes until a complete message is available.
    let chunk = FileHandle.standardInput.readData(ofLength: 3)
    precondition(!chunk.isEmpty, "unexpected TCP EOF")
    buffer.append(chunk)
    while let message = try CarLifeFraming.take(from: &buffer, channel: channel) {
        let encoded = try CarLifeFraming.encode(message)
        FileHandle.standardOutput.write(encoded)
        count += 1
    }
}
precondition(buffer.isEmpty && count == 3)
'''
with tempfile.TemporaryDirectory() as tmp:
    t = Path(tmp)
    (t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc', '-swift-version', '5', str(t/'main.swift'), '-o', str(t/'framing')], check=True)
    for channel, message_id in [(1,0x18007),(2,0x20001),(3,0x30006),(4,0x40003),(5,0x58001),(6,0x68001),(7,0x70001)]:
        # Synthetic bytes only: exercise framing, not a valid media or session negotiation.
        frames = [peer.pack_message(channel,message_id,b'',0),
                  peer.pack_message(channel,message_id,b'\x00\x01\x02\x03',0x12345678),
                  peer.pack_message(channel,message_id,bytes(range(31)),0xffffffff)]
        with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as listener:
            listener.bind(('127.0.0.1',0));listener.listen(1)
            with socket.create_connection(listener.getsockname(),timeout=5) as client:
                server,_ = listener.accept()
                with server, subprocess.Popen([str(t/'framing'),str(channel)], stdin=server, stdout=server, stderr=subprocess.PIPE) as proc:
                    try:
                        raw=b''.join(frames)
                        for off in range(0,len(raw),5):client.sendall(raw[off:off+5])
                        client.shutdown(socket.SHUT_WR)
                        actual=bytearray()
                        while len(actual)<len(raw):
                            chunk=client.recv(len(raw)-len(actual))
                            if not chunk:break
                            actual.extend(chunk)
                        assert actual==raw,(channel,actual,raw)
                        assert proc.wait(timeout=5)==0,proc.stderr.read()
                    finally:
                        if proc.poll() is None:proc.kill();proc.wait()
        print(f'PASS channel {channel}: three frames; independent peer packer -> TCP -> actual Swift decode/encode -> TCP, exact bytes')
print('PASS: 21 messages across seven TCP channels; no app, authentication or media playback acceptance claimed')

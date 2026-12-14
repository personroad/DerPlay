#!/usr/bin/env python3
"""Exercise the real transport write queue without CoreBluetooth or a simulated device."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = root/'Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/GATTWriteQueue.swift'
with tempfile.TemporaryDirectory() as directory:
    temp = Path(directory)
    (temp/'Main.swift').write_text('''import Foundation
@main struct Main {
    static func main() {
        var queue = GATTWriteQueue()
        let bytes = Data([0, 1, 2, 3, 4, 5, 6])
        precondition(!queue.enqueue(bytes, maximum: 0))
        precondition(!queue.outstanding)
        precondition(queue.enqueue(bytes, maximum: 3))
        precondition(!queue.enqueue(Data([9]), maximum: 1))
        precondition(queue.next(withResponse: true, canSendWithoutResponse: false) == Data([0, 1, 2]))
        precondition(queue.awaitingResponse && queue.outstanding)
        precondition(queue.next(withResponse: true, canSendWithoutResponse: true) == nil)
        queue.acknowledge()
        precondition(queue.next(withResponse: true, canSendWithoutResponse: false) == Data([3, 4, 5]))
        queue.acknowledge()
        precondition(queue.next(withResponse: true, canSendWithoutResponse: false) == Data([6]))
        precondition(queue.outstanding)
        queue.acknowledge(); precondition(!queue.outstanding)
        precondition(queue.enqueue(bytes, maximum: 4))
        precondition(queue.next(withResponse: false, canSendWithoutResponse: false) == nil)
        precondition(queue.next(withResponse: false, canSendWithoutResponse: true) == Data([0, 1, 2, 3]))
        precondition(queue.next(withResponse: false, canSendWithoutResponse: false) == nil)
        precondition(queue.next(withResponse: false, canSendWithoutResponse: true) == Data([4, 5, 6]))
        precondition(!queue.outstanding)
        precondition(queue.enqueue(bytes, maximum: 1))
        _ = queue.next(withResponse: true, canSendWithoutResponse: true)
        queue.reset(); precondition(!queue.outstanding && !queue.awaitingResponse)
        precondition(queue.next(withResponse: true, canSendWithoutResponse: true) == nil)
        print("PASS: actual GATT write fragmentation, response gating, no-response backpressure, reset and busy rejection")
    }
}
''')
    subprocess.run(['swiftc', '-swift-version', '5', str(source), str(temp/'Main.swift'), '-o', str(temp/'test')], check=True)
    subprocess.run([str(temp/'test')], check=True)

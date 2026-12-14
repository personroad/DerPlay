#!/usr/bin/env python3
"""Exercise the real transport advertisement value; no CoreBluetooth substitute."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = root/'Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEAdvertisement.swift'
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    main = path/'Main.swift'
    main.write_text('''import Foundation
@main struct Main {
    static func main() {
        let bytes = Data([0xFF, 0x34, 0x12, 0xAA])
        let raw = bytes.dropFirst()
        let result = BLEAdvertisement(localName: "", serviceUUIDs: ["FFE0", "FFE0", "180F"], manufacturerData: raw, rssi: -62)
        precondition(result.manufacturerID == 0x1234)
        precondition(result.manufacturerData == raw && result.localName == "" && result.rssi == -62)
        precondition(result.serviceUUIDs == ["FFE0", "FFE0", "180F"])
        for data in [nil, Data(), Data([1])] as [Data?] {
            precondition(BLEAdvertisement(localName: nil, serviceUUIDs: [], manufacturerData: data, rssi: 0).manufacturerID == nil)
        }
        print("PASS: real BLE advertisement value, raw local name, service order, little-endian manufacturer ID and truncated data")
    }
}
''')
    subprocess.run(['swiftc','-swift-version','5',str(source),str(main),'-o',str(path/'test')],check=True)
    subprocess.run([str(path/'test')],check=True)

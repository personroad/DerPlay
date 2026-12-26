#!/usr/bin/env python3
"""Pinned Zeeho discovery and strict control framing; not Apple Bonjour/device acceptance."""
import json, pathlib, subprocess, tempfile, sys
from upstream_provenance import archive_files, digest
ROOT = pathlib.Path(__file__).resolve().parents[1]
m = json.loads((ROOT/'Upstream/manifest.json').read_text())
base, candidate = [archive_files(ROOT/m[k]['archive']) for k in ('baseline','latestReviewed')]
for p in ('App/TailingConnection.swift','App/TailingProtocol.swift','App/ZeehoDiscovery.swift','Sources/DerPlayProtocolCore/ZeehoCapabilities.swift','Tools/TailingDiscoverySmoke.swift'):
    assert base.get(p) != candidate[p] and (ROOT/p).read_bytes() == candidate[p],p
adapter=(ROOT/'App/TailingDiscovery.swift').read_text()
vc=(ROOT/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
legacy=(ROOT/'App/Zeeho62Legacy.swift').read_text()
assert 'DeviceDiscovery.prioritizedCandidates(' in adapter and 'OrderedDeviceProbe.first(' in adapter
assert 'preferBonjour: !qianjiang' in (ROOT/'App/TailingConnection.swift').read_text()
assert 'preferBonjour:' not in legacy
assert 'ZeehoDiscovery.shared.start(' in vc and 'TailingDiscovery.localDashes(' in vc and 'ZeehoCapabilities.defaultsKey' in vc
assert 'ReceiverConfiguration.wifiIPv4Address() == local' in vc
assert 'requiresXORTag: false' not in '\n'.join(p.read_text() for p in (ROOT/'App').rglob('*.swift'))
with tempfile.TemporaryDirectory() as path:
    temp=pathlib.Path(path)
    display=(ROOT/'App/TailingDisplayProfile.swift').read_text()
    if sys.platform.startswith('linux'):
        display=display.replace('import CoreGraphics\n','')
    (temp/'Display.swift').write_text(display)
    (temp/'Main.swift').write_text('''import Foundation
final class Reader {
    var bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    func read(_ count: Int) throws -> Data {
        let part = bytes.prefix(count); bytes.removeFirst(part.count); return Data(part)
    }
}
@main struct Main {
    static func main() throws {
        let payload = Data([7, 8, 9])
        let packet = try TailingProtocol.control(0x10010, identifier: 32, payload: payload)
        let good = try TailingProtocol.readControl(Reader(packet).read)
        precondition(good.command == 0x10010 && good.identifier == 32 && good.payload == payload)
        var bad = packet; bad[8] ^= 1
        do { _ = try TailingProtocol.readControl(Reader(bad).read); fatalError("default must reject XOR mismatch") } catch {}
        let optIn = try TailingProtocol.readControl(requiresXORTag: false, Reader(bad).read)
        precondition(optIn.payload == payload)
        do { _ = try TailingProtocol.readControl(maximumLength: 16, requiresXORTag: false, Reader(packet).read); fatalError("length must remain enforced") } catch {}
        do { _ = try TailingProtocol.readControl(Reader(Data(packet.dropLast())).read); fatalError("truncation must be rejected") } catch {}
        print("PASS: real control parser defaults remain strict; explicit upstream option retains length and payload checks")
    }
}
''')
    subprocess.run(['swiftc','-swift-version','5',str(ROOT/'App/TailingProtocol.swift'),str(ROOT/'Sources/DerPlayProtocolCore/Localization.swift'),str(temp/'Display.swift'),str(temp/'Main.swift'),'-o',str(temp/'test')],check=True)
    subprocess.run([str(temp/'test')],check=True)
subprocess.run(['bash',str(ROOT/'Tools/test_tailing_discovery.sh')],check=True)
print('PASS: 5 exact pinned paths, actual adapter/settings wiring, legacy path unchanged; Apple Bonjour and vehicle handshake pending')

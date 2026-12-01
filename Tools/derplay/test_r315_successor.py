"""R315 non-allocating random-access probe parity and exact source lineage."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r315_successor import ROOT, SCOPE, digest, recover_current
from r316_successor import recover_current as recover_r316

class RandomAccessProbeTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_native_receiver_uses_nonallocating_probe(self):
        source=(ROOT/"App/NativeReceiver.swift").read_text()
        start=source.index("    private static func containsRandomAccess(")
        end=source.index("    private func stopOnQueue",start)
        method=source[start:end]
        self.assertIn("AnnexB.containsRandomAccess(in: accessUnit, codec: codec)",method)
        self.assertNotIn("AnnexB.units(in:",method)
        annex=(ROOT/"Sources/TDSCarKitCore/AnnexB.swift").read_text()
        start=annex.index("    public static func containsRandomAccess(")
        end=annex.index("    private static func isRandomAccessHeader",start)
        probe=annex[start:end]
        self.assertIn("withUnsafeBytes",probe)
        self.assertNotIn("Data(",probe)
        self.assertNotIn("map {",probe)

    @unittest.skipUnless(shutil.which("swiftc"),"Swift compiler required")
    def test_executed_probe_parity(self):
        smoke=r'''
import Foundation
@main struct Smoke {
    static func check(_ data: Data, _ codec: VideoCodec) {
        let reference = (try? AnnexB.units(in: data))?.contains { codec.isRandomAccess($0) } ?? false
        let actual = AnnexB.containsRandomAccess(in: data, codec: codec)
        precondition(reference == actual, "probe mismatch codec=\\(codec) bytes=\\(data.count)")
    }
    static func main() {
        for codec in VideoCodec.allCases {
            let types: [UInt8] = codec == .h264 ? [1,5,7,8,0x41,0x65] : [0,16,17,18,19,20,21,22,32,33,34,0x26,0x2a]
            for type in types {
                let header: UInt8 = codec == .h264 ? type : (type << 1) | 1
                check(Data([0,0,0,1,header,0x80,0,0,1,header,0x40]), codec)
            }
        }
        var state: UInt64 = 0x12345678
        func next() -> UInt8 { state = state &* 6364136223846793005 &+ 1442695040888963407; return UInt8(truncatingIfNeeded: state >> 32) }
        for i in 0..<10000 {
            var data = Data()
            for _ in 0..<(i % 128) { data.append(next()) }
            if i % 3 == 0 { data.append(contentsOf: [0,0,1,0x65,0x80]) }
            if i % 7 == 0 { data.append(contentsOf: [0,0,0,1,0x26,0x01]) }
            let view = Data([0x55,0x66]) + data + Data([0x77])
            check(view.dropFirst(2).dropLast(), .h264)
            check(view.dropFirst(2).dropLast(), .h265)
        }
        check(Data(), .h264); check(Data([0,0,1]), .h264)
        check(Data([0,0,1,0x65,0,0,1]), .h264)
        check(Data([1,0,0,1,0x65]), .h264)
        check(Data(repeating: 0xff, count: 8*1024*1024+1), .h265)
        print("R315 random-access scan parity PASS: 10000 generated cases + codec/type/boundary cases")
    }
}
'''
        with tempfile.TemporaryDirectory() as temp:
            temp=Path(temp); smoke_path=temp/"Smoke.swift"; exe=temp/"smoke"; smoke_path.write_text(smoke)
            sources=[ROOT/"Sources/TDSCarKitCore"/name for name in ("Binary.swift","Localization.swift","VideoCodec.swift","AnnexB.swift")]
            subprocess.run(["swiftc","-swift-version","5",*map(str,sources),str(smoke_path),"-o",str(exe)],check=True,capture_output=True)
            result=subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn("R315 random-access scan parity PASS",result.stdout)
            print(result.stdout.strip())

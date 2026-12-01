"""Exact lineage and actual Swift NAL writer parity (not CoreMedia SDK evidence)."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r312_successor import ROOT, SCOPE, digest, recover_r312 as recover_current
from r313_successor import recover_current as recover_r313
from test_glass_ui import method

class DirectBufferTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_direct_coremedia_path(self):
        source=(ROOT/'App/H264Surface.swift').read_text()
        enqueue=method(source,'enqueue')
        self.assertNotIn('AnnexB.lengthPrefixed(picture)',enqueue)
        self.assertIn('try Self.prefixedByteCount(picture)',enqueue)
        self.assertIn('try Self.writePrefixedUnits(picture)',enqueue)
        self.assertIn('offsetIntoDestination: offset, dataLength: bytes.count',enqueue)
        self.assertIn('var size = byteCount',enqueue)
        self.assertIn('pending.append((sample, byteCount)); pendingBytes += byteCount',enqueue)
        self.assertLess(enqueue.index('try Self.prefixedByteCount'),enqueue.index('CMBlockBufferCreateWithMemoryBlock'))

    @unittest.skipUnless(shutil.which('swiftc'),'Swift compiler required')
    def test_executed_byte_parity(self):
        from r317_successor import recover_current as recover_r317
        src=recover_r317('App/H264Surface.swift',(ROOT/'App/H264Surface.swift').read_bytes()).decode()
        helpers=src.split('    // Keep validation identical to AnnexB.lengthPrefixed',1)[1].split('    func enqueue(accessUnit:',1)[0]
        helpers=helpers[helpers.index('    private static func'):].replace('private static func','static func')
        binary=(ROOT/'Sources/TDSCarKitCore/Binary.swift').read_text()
        codec=(ROOT/'Sources/TDSCarKitCore/VideoCodec.swift').read_text()
        annex=(ROOT/'Sources/TDSCarKitCore/AnnexB.swift').read_text()
        smoke='''
@main struct Smoke {
    static func check(_ units: [Data]) throws {
        let expected = try AnnexB.lengthPrefixed(units)
        let size = try Writer.prefixedByteCount(units)
        var actual = Data(repeating: 0xFF, count: size)
        var position = 0
        try Writer.writePrefixedUnits(units) { bytes, offset in
            precondition(offset == position && offset + bytes.count <= size)
            actual.replaceSubrange(offset..<offset+bytes.count, with: bytes)
            position += bytes.count
        }
        precondition(position == size && actual == expected)
    }
    static func main() throws {
        try check([])
        try check([Data([0x65]), Data([0x41,0,0,3,1]), Data([0x26,0x01,0x80])])
        for n in [1, 255, 256, 65535, 65536, 8*1024*1024] {
            try check([Data(repeating: 0xA5, count:n)])
        }
        for n in 1...64 {
            try check((1...n).map { i in Data((0..<(i*13)).map { UInt8(truncatingIfNeeded: $0*17+i) }) })
        }
        for bad in [[Data()], [Data([1]), Data()], [Data(repeating: 0,count:8*1024*1024+1)]] {
            do { _ = try Writer.prefixedByteCount(bad); fatalError("accepted malformed") }
            catch ProtocolError.malformed(_) {}
            do { _ = try AnnexB.lengthPrefixed(bad); fatalError("legacy accepted malformed") }
            catch ProtocolError.malformed(_) {}
        }
        enum Failure: Error { case write }
        do { try Writer.writePrefixedUnits([Data([1,2])]) { _,_ in throw Failure.write }; fatalError("swallowed write failure") }
        catch Failure.write {}
        print("R312 NAL writer parity PASS: 72 valid cases, 3 malformed cases, write failure propagation")
    }
}
'''
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'Smoke.swift'; exe=Path(tmp)/'smoke'
            path.write_text(binary+'\n'+codec+'\n'+annex+'\nfunc CWL(_ value: String, _ args: [String] = []) -> String { value }\nstruct Writer {\n'+helpers+'}\n'+smoke)
            subprocess.run(['swiftc','-parse-as-library','-swift-version','5',str(path),'-o',str(exe)],check=True,capture_output=True)
            result=subprocess.run([str(exe)],check=True,capture_output=True,text=True)
            self.assertIn('R312 NAL writer parity PASS',result.stdout)
            print(result.stdout.strip())

"""Current Annex-B parser contract smoke; no Apple SDK performance claim."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r314_successor import ROOT, SCOPE, digest, recover_r314
from r315_successor import SCOPE as R315_SCOPE, recover_current as recover_r315

class AnnexBParsingTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_executed_parser_contract(self):
        smoke = r"""
import Foundation
@main struct Smoke {
    static func main() throws {
        let h264 = try AnnexB.units(in: Data([0,0,0,1,0x65,0x80,0,0,1,0x41,0x80]))
        precondition(h264 == [Data([0x65,0x80]), Data([0x41,0x80])])
        let h265 = try AnnexB.units(in: Data([0,0,1,0x26,0x01,0x80,0,0,1,0x02,0x01,0x80]))
        precondition(h265 == [Data([0x26,0x01,0x80]), Data([0x02,0x01,0x80])])
        do { _ = try AnnexB.units(in: Data()); fatalError("empty access unit accepted") }
        catch ProtocolError.malformed(_) {}
        let prefixed = try AnnexB.units(in: Data([0,0,0,1,0x65,0x80]))
        precondition(prefixed.count == 1)
        do { _ = try AnnexB.units(in: Data(repeating: 0xff, count: 8*1024*1024+1)); fatalError("oversize accepted") }
        catch ProtocolError.limitExceeded(_) {}
        print("R314 AnnexB parser contract PASS")
    }
}
"""
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp); path = temp/'Smoke.swift'; exe = temp/'smoke'
            path.write_text(smoke)
            sources = [ROOT/'Sources/TDSCarKitCore'/name for name in ('Binary.swift','Localization.swift','VideoCodec.swift','AnnexB.swift')]
            subprocess.run(['swiftc','-swift-version','5',*map(str,sources),str(path),'-o',str(exe)],check=True,capture_output=True)
            result = subprocess.run([str(exe)],capture_output=True,text=True)
            self.assertEqual(result.returncode, 0, result.stderr or result.stdout)
            self.assertIn('R314 AnnexB parser contract PASS',result.stdout)
            print(result.stdout.strip())

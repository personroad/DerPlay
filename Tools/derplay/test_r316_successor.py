"""R316 shared local parsing: exact lineage and actual Swift result parity."""
import json, shutil, subprocess, tempfile, unittest
from pathlib import Path
from r316_successor import ROOT, SCOPE, digest, recover_current

from r317_successor import recover_current as recover_r317

class SharedParsingTests(unittest.TestCase):
    def test_exact_replay_and_tamper(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_local_path_and_external_backpressure(self):
        receiver=(ROOT/'App/NativeReceiver.swift').read_text()
        body=receiver.split('media.onVideo =',1)[1].split('state.media = media',1)[0]
        for output in ('self.videoOutput.append','self.zeeho62.append','self.zeeho.append','self.ninebot.append','output.append','self.tailing.append','self.carLife.append','self.carLink.append'):
            self.assertIn(output,body)
        self.assertLess(body.index('self.videoOutput.append'),body.index('guard self.localVideoEnabled else { return }'))
        self.assertIn('self.localDeliveryBudget.canAdmit(deliveryBytes)',body)
        self.assertIn('self.localDeliveryBudget.canResume(deliveryBytes, keyframe: keyframe)',body)
        self.assertIn('self.requestKeyFrameOnQueue(reason: CWL("本机显示积压"))',body)
        self.assertLess(body.index('self.localDeliveryBudget.reserve(deliveryBytes)'),body.index('DispatchQueue.main.async'))
        self.assertLess(body.index('self.isCurrentGeneration(deliveryGeneration)'),body.index('self.onVideo?(localUnits, codec)'))
        controller=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('try self.videoSurface.enqueue(accessUnit: units, codec: codec)',controller)
        surface=(ROOT/'App/H264Surface.swift').read_text()
        enqueue=surface.split('func enqueue(accessUnit:',1)[1].split('func suspendForExternalOutput',1)[0]
        self.assertIn('let units = try accessUnit.get()',enqueue)
        self.assertIn('CMBlockBufferCreateWithMemoryBlock',enqueue)
        self.assertNotIn('AnnexB.units(',enqueue)

    @unittest.skipUnless(shutil.which('swiftc'),'Swift compiler required')
    def test_executed_prepared_result_parity(self):
        smoke=r'''
import Foundation
@main struct Smoke {
    static func check(_ data: Data, _ codec: VideoCodec) throws {
        let prepared: Result<[Data], Error> = Result { try AnnexB.units(in: data) }
        let keyframe = (try? prepared.get())?.contains { codec.isRandomAccess($0) } ?? false
        precondition(keyframe == AnnexB.containsRandomAccess(in: data, codec: codec))
        let expected = Result { try AnnexB.units(in: data) }.mapError { $0 as! ProtocolError }
        precondition(prepared.mapError { $0 as! ProtocolError } == expected)
    }
    static func main() throws {
        var state: UInt64 = 19
        for i in 0..<3000 {
            var bytes = Data()
            for _ in 0..<(i % 64) {
                state = state &* 6364136223846793005 &+ 1
                bytes.append(UInt8(truncatingIfNeeded: state >> 32) % 9)
            }
            if i % 2 == 0 { bytes.insert(contentsOf: [0,0,1,0x65], at: 0) }
            let slice = (Data([0xff,0xff]) + bytes).dropFirst(2)
            for codec in VideoCodec.allCases { try check(slice, codec) }
        }
        for codec in VideoCodec.allCases {
            try check(Data(), codec)
            try check(Data([0,0,1]), codec)
            try check(Data([0,0,1,0x65,0,0,1]), codec)
            try check(Data(repeating:0xff,count:8*1024*1024+1), codec)
        }
        print("R316 prepared-result PASS: 6008 codec/input combinations")
    }
}
'''
        with tempfile.TemporaryDirectory() as t:
            t=Path(t); (t/'Smoke.swift').write_text(smoke)
            sources=[ROOT/'Sources/TDSCarKitCore'/f for f in ('Binary.swift','Localization.swift','VideoCodec.swift','AnnexB.swift')]
            subprocess.run(['swiftc','-swift-version','5',*map(str,sources),str(t/'Smoke.swift'),'-o',str(t/'smoke')],check=True,capture_output=True)
            r=subprocess.run([str(t/'smoke')],check=True,capture_output=True,text=True)
            self.assertIn('R316 prepared-result PASS',r.stdout); print(r.stdout.strip())

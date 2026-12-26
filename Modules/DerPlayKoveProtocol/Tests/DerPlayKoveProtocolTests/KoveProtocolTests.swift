import Foundation
import XCTest
import DerPlayKoveProtocol

final class KoveProtocolTests: XCTestCase {
    func testExistingRasterAndInsets() {
        let p = Kove800XProfile(topPadding: 110)
        XCTAssertEqual(p.width, 600); XCTAssertEqual(p.height, 1024)
        XCTAssertEqual(p.sourceHeight, 914); XCTAssertEqual(p.fps, 30)
        XCTAssertEqual(p.bitrate, 600 * 1024 * 3)
        let layout = p.contentLayout(sourceWidth: 600, sourceHeight: 914)
        XCTAssertEqual(layout.scale, 1); XCTAssertEqual(layout.x, 0); XCTAssertEqual(layout.y, 0)
        XCTAssertEqual(layout.width, 600); XCTAssertEqual(layout.height, 914)
        let clamped = Kove800XProfile(topPadding: 900, bottomPadding: -1)
        XCTAssertEqual(clamped.topPadding, 300); XCTAssertEqual(clamped.bottomPadding, 0)
        XCTAssertEqual(clamped.sourceHeight, 724)
    }
    func testWireHeaderAndHandshake() {
        let header = KoveProtocol.videoSizeHeader()
        XCTAssertEqual(header.count, 69)
        XCTAssertEqual(header[1..<8], Data("android".utf8))
        XCTAssertEqual(header.suffix(4), Data([0x02, 0x58, 0x04, 0x00]))
        XCTAssertEqual(KoveProtocol.initialControlSequence().count, 6)
        XCTAssertEqual(KoveProtocol.controlHandshakeSequence().count, 3)
        XCTAssertEqual(KoveProtocol.initialBLEMessages(time: "2026-01-01 00:00:00").count, 7)
        XCTAssertEqual(KoveProtocol.mirrorMessages(active: true).count, 2)
        XCTAssertTrue(KoveProtocol.mirrorMessages(active: false).allSatisfy { $0.contains("\"status\":0") })
    }
    func testFragmentedAndCoalescedControl() {
        let message = "{\"msg_id\":25}", raw = "{\"key\":1}"
        let wire = KoveProtocol.tcpHeartbeat + KoveProtocol.framedControlJSON(message) + Data(raw.utf8)
        for split in 0...wire.count {
            var parser = KoveControlParser()
            let first = parser.append(Data(wire.prefix(split)))
            let second = parser.append(Data(wire.dropFirst(split)))
            XCTAssertEqual(first + second, [.heartbeat, .json(message), .json(raw)], "split \(split)")
        }
        var parser = KoveControlParser()
        let events = wire.flatMap { parser.append(Data([$0])) }
        XCTAssertEqual(events, [.heartbeat, .json(message), .json(raw)])
    }
    func testOversizeControlRecovers() {
        var parser = KoveControlParser()
        XCTAssertEqual(parser.append(Data([0xee, 0xfd, 0, 2, 0, 1])), [])
        XCTAssertEqual(parser.append(KoveProtocol.tcpHeartbeat), [.heartbeat])
        XCTAssertEqual(parser.append(Data(repeating: 0, count: 256 * 1024 + 1)), [])
        XCTAssertEqual(parser.append(KoveProtocol.tcpHeartbeat), [.heartbeat])
    }
    func testBLEFramingAndSequenceWrap() {
        let json = String(repeating: "a", count: 101)
        var sequence: UInt16 = .max
        let frames = KoveProtocol.bleFrames(for: json, sequence: &sequence)
        XCTAssertEqual(frames.count, 2); XCTAssertEqual(frames[0].count, 104); XCTAssertEqual(frames[1].count, 104)
        XCTAssertEqual(frames[0].prefix(3), Data([0xfe, 0xff, 0xff])); XCTAssertEqual(frames[1].prefix(3), Data([0xfe, 0, 0]))
        XCTAssertEqual(sequence, 1)
        let checksum = (101 * 97) & 0xff
        XCTAssertEqual(frames[1][3..<8], Data([97, UInt8(0x80 | (checksum >> 4)), UInt8(0x80 | (checksum & 15)), 0, 0xff]))
        XCTAssertEqual(KoveProtocol.bleFrames(for: "", sequence: &sequence), []); XCTAssertEqual(sequence, 1)
    }
}

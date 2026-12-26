import Foundation
import XCTest
import DerPlayNinebotProtocol

final class NinebotWireTests: XCTestCase {
    func testH264ChunkingAndRepeatedKeyframe() {
        let data = Data((0..<2761).map { UInt8(truncatingIfNeeded: $0) })
        let packets = NinebotH264Packetizer().packets(for: data, timestampMilliseconds: 0x01020304, isKeyframe: true, repeatKeyframe: true)
        XCTAssertEqual(packets.map(\.count), [1400,1400,21,1400,1400,21])
        for i in 0..<packets.count {
            let p = [UInt8](packets[i]); XCTAssertEqual(Array(p[4..<8]), [1,2,3,4]); XCTAssertEqual(p[17], [0x11,0x01,0x09][i % 3]); XCTAssertEqual(p[1], i % 3 == 2 ? 0xa0 : 0x20)
            if i > 0 { let prev = [UInt8](packets[i-1]); XCTAssertEqual(UInt16(p[2]) << 8 | UInt16(p[3]), (UInt16(prev[2]) << 8 | UInt16(prev[3])) &+ 1) }
        }
        for start in [0,3] { XCTAssertEqual(packets[start..<(start+3)].reduce(into: Data()) { $0.append($1.dropFirst(20)) }, data) }
        XCTAssertTrue(NinebotH264Packetizer().packets(for: Data(), timestampMilliseconds: 0, isKeyframe: false, repeatKeyframe: false).isEmpty)
    }
    func testH264PacketizesNonZeroBasedDataSlice() {
        let payload = Data((0..<2761).map { UInt8(truncatingIfNeeded: $0) })
        let framed = Data(repeating: 0xee, count: 13) + payload
        let slice = framed.dropFirst(13)
        XCTAssertEqual(slice.startIndex, 13)
        let packets = NinebotH264Packetizer().packets(for: slice, timestampMilliseconds: 7, isKeyframe: true, repeatKeyframe: true)
        XCTAssertEqual(packets.map(\.count), [1400, 1400, 21, 1400, 1400, 21])
        for start in [0, 3] {
            XCTAssertEqual(packets[start..<(start + 3)].reduce(into: Data()) { $0.append($1.dropFirst(20)) }, payload)
        }
    }
    func testJPEGPacketizesNonZeroBasedDataSlice() throws {
        let jpeg = Data([0xff, 0xd8]) + Data(repeating: 0x20, count: 1400) + Data([0xff, 0xd9])
        let slice = (Data(repeating: 0xee, count: 9) + jpeg).dropFirst(9)
        XCTAssertEqual(slice.startIndex, 9)
        let packetizer = NinebotJPEGPacketizer(ssrc: 42)
        let packets = try packetizer.packets(for: slice, timestamp: 7)
        XCTAssertEqual(packets.map(\.count), [1420, 24])
        XCTAssertEqual(packets.reduce(into: Data()) { $0.append($1.dropFirst(20)) }, jpeg)
        XCTAssertEqual(packetizer.sequence, 2)
        XCTAssertEqual(Array(packetizer.bye(timestamp: 7, unixMilliseconds: 0)[20..<28]), [0,0,0,2,0,0,5,124])
    }
    func testHeartbeatReplyStrictness() {
        var reply = NinebotH264Packetizer.heartbeat(counter: 0x12345678); reply[7] = 1
        XCTAssertEqual(NinebotH264Packetizer.heartbeatReplyCounter(reply), 0x12345678)
        for index in [0,1,2,3,4,5,6,7,8,9,10,11,16,17,18,19] { var bad = reply; bad[index] ^= 1; XCTAssertNil(NinebotH264Packetizer.heartbeatReplyCounter(bad)) }
        reply[3] = 5; reply.append(contentsOf: [0x34,0x12,0,0])
        let decoded = NinebotH264Packetizer.sevenInchHeartbeatReply(reply)
        XCTAssertEqual(decoded?.counter, 0x12345678); XCTAssertEqual(decoded?.conversation, 0x1234)
        XCTAssertNil(NinebotH264Packetizer.sevenInchHeartbeatReply(reply.dropLast()))
    }
    func testJPEGPacketizationAndByeCounters() throws {
        let p = NinebotJPEGPacketizer(ssrc: 0x01020304)
        let jpeg = Data([0xff,0xd8]) + Data(repeating: 0x20, count: 1400) + Data([0xff,0xd9])
        let packets = try p.packets(for: jpeg, timestamp: 7)
        XCTAssertEqual(packets.map(\.count), [1420,24]); XCTAssertEqual(p.sequence, 2)
        XCTAssertEqual(packets.reduce(into: Data()) { $0.append($1.dropFirst(20)) }, jpeg)
        XCTAssertEqual(Array(packets[0][8..<12]), [1,2,3,4]); XCTAssertEqual(packets[1][1], 0xa0)
        let bye = p.bye(timestamp: 7, unixMilliseconds: 0)
        XCTAssertEqual(Array(bye[20..<28]), [0,0,0,2,0,0,5,124]); XCTAssertEqual(bye.count, 72)
        XCTAssertThrowsError(try p.packets(for: Data([0xff,0xd8,0,0]), timestamp: 0)) { XCTAssertEqual($0 as? NinebotProtocolError, .invalidJPEG) }
    }
    func testAVCCLengthThatLooksLikeStartCode() throws {
        let nal = Data([0x65]) + Data(repeating: 0x55, count: 255)
        let avcc = Data([0,0,1,0]) + nal
        let converted = try H264AnnexB.convertFromAVCC(avcc)
        XCTAssertEqual(converted, Data([0,0,0,1]) + nal)
        XCTAssertTrue(H264AnnexB.containsNAL(type: 5, in: converted))
        XCTAssertFalse(H264AnnexB.containsNAL(type: 7, in: converted))
        XCTAssertThrowsError(try H264AnnexB.convertFromAVCC(Data([0,0,0,0])))
        XCTAssertThrowsError(try H264AnnexB.convertFromAVCC(Data([0,0,0])))
        XCTAssertThrowsError(try H264AnnexB.convertFromAVCC(Data([0,0,0,2,0x65])))
    }
    func testAdaptiveLinkQualityLossAndRecovery() {
        var quality = NinebotLinkQuality()
        XCTAssertEqual(quality.bitrate, 1_500_000)
        quality.reply(after: 0.16, at: 0)
        quality.reply(after: 0.16, at: 1)
        XCTAssertEqual(quality.level, 1)
        XCTAssertTrue(quality.loss(at: 3))
        XCTAssertFalse(quality.loss(at: 3.5))
        XCTAssertEqual(quality.level, 2)
        XCTAssertEqual(quality.reports, 1)
        for now in 6...11 { quality.reply(after: 0.05, at: Double(now)) }
        XCTAssertEqual(quality.level, 1)
        XCTAssertEqual(quality.jpegQuality, 0.70)
        var feedback = Data(repeating: 0, count: 32)
        feedback[0] = 0x81; feedback[1] = 201; feedback[3] = 7
        feedback[11] = 7; feedback[12] = 13
        XCTAssertTrue(NinebotLinkQuality.indicatesLoss(feedback, videoSSRC: 7))
        XCTAssertFalse(NinebotLinkQuality.indicatesLoss(feedback, videoSSRC: 8))
        XCTAssertFalse(NinebotLinkQuality.indicatesLoss(feedback.dropLast(), videoSSRC: 7))
    }
}

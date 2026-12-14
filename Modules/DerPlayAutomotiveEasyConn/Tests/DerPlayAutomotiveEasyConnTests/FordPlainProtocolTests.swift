import XCTest
import DerPlayAutomotiveEasyConn

final class FordPlainProtocolTests: XCTestCase {
    func testServiceNamesAreMatchedConservatively() {
        XCTAssertTrue(FordPlainProtocol.isServiceName("EasyConn"))
        XCTAssertTrue(FordPlainProtocol.isServiceName("EasyConn (2)"))
        XCTAssertTrue(FordPlainProtocol.isServiceName("EC_MIRROR_123"))
        XCTAssertFalse(FordPlainProtocol.isServiceName("EasyConnFake"))
        XCTAssertFalse(FordPlainProtocol.isServiceName("_airplay._tcp"))
    }

    func testClientInfoDoesNotClaimSecureIdentity() {
        let info = FordPlainProtocol.clientInfo(package: "com.personroad.derplay")
        XCTAssertEqual(info["phoneType"] as? String, "iPhone")
        XCTAssertEqual(info["packageName"] as? String, "com.personroad.derplay")
        XCTAssertNil(info["pubkey"])
        XCTAssertNil(info["encryptedHUID"])
    }

    func testButtonMappingOnlyAcceptsDocumentedSingleClick() {
        XCTAssertEqual(FordPlainProtocol.buttonAction(code: 4161, type: 2), "next")
        XCTAssertNil(FordPlainProtocol.buttonAction(code: 4161, type: 1))
        XCTAssertNil(FordPlainProtocol.buttonAction(code: 9999, type: 2))
    }

    func testOrdinaryCaptureRejectsMalformedOrExtendedLayout() {
        var bytes = Data(repeating: 0, count: 32)
        bytes.replaceSubrange(8..<12, with: withUnsafeBytes(of: UInt32(2).littleEndian) { Data($0) })
        XCTAssertTrue(FordPlainProtocol.isOrdinaryCapture(bytes))
        bytes[28] = 1
        XCTAssertFalse(FordPlainProtocol.isOrdinaryCapture(bytes))
        XCTAssertFalse(FordPlainProtocol.isOrdinaryCapture(Data([1, 2, 3])))
    }


    func testAuxiliaryBusinessCommandsFailClosed() {
        let invalid = FordPlainProtocol.auxiliaryBusinessReply(command: 0x10760, payload: Data("{\"status\":true}".utf8))
        XCTAssertEqual(invalid?.command, 0x80000020)
        XCTAssertEqual(invalid?.invalid, true)
        let valid = FordPlainProtocol.auxiliaryBusinessReply(command: 0x10760, payload: Data("{\"status\":2}".utf8))
        XCTAssertEqual(valid?.command, 0x10761)
        XCTAssertEqual(valid?.invalid, false)
    }

    func testAuthenticationChallengeFailsClosed() {
        XCTAssertEqual(FordPlainProtocol.ConnectionError.authenticationRequired.errorDescription,
                       "车机要求身份认证；Ford 普通兼容握手不支持认证挑战。")
    }
}

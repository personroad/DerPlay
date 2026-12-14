import XCTest
@testable import DerPlayReceiverSupport

final class ReceiverOutputRegistryTests: XCTestCase {
    func testStartupOrderMatchesBuild63() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.zeeho, .cfmoto, .motorcycle, .eylink, .ninebot, .declaredJPEG,
                             .tailingSeven, .tailing, .zxmoto, .carLife, .carLinkDirect, .carLinkRelay, .browser]
        XCTAssertEqual(ReceiverOutputRegistry.startupOrder, expected)
    }

    func testShutdownIncludesInactiveOutputsAndInvalidatesLeaseBeforeMotorcycle() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.browser, .carLife, .zeeho, .zeeho62, .ninebot, .kove24, .kove800XEY,
                             .koveVideoLease, .motorcycle, .motorcyclePXC, .cfmoto5, .cfmoto62, .eylink,
                             .tailing, .tailingSeven, .declaredJPEG, .zxmoto, .carLinkDirect, .carLinkRelay]
        XCTAssertEqual(ReceiverOutputRegistry.shutdownOrder, expected)
    }
}

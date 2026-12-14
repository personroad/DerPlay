import XCTest
@testable import DerPlayReceiverSupport

final class ReceiverOutputRegistryTests: XCTestCase {
    func testStartupOrderMatchesBuild63() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.zeeho, .cfmoto, .motorcycle, .eylink, .ninebot, .declaredJPEG,
                             .tailingSeven, .tailing, .zxmoto, .carLife, .carLinkDirect, .carLinkRelay, .browser]
        var calls: [P] = []
        let providers: [P: () -> Void] = Dictionary(uniqueKeysWithValues: expected.reversed().map { id in (id, { calls.append(id) }) })
        ReceiverOutputRegistry.start(providers)
        XCTAssertEqual(calls, expected)
    }

    func testShutdownIncludesInactiveOutputsAndInvalidatesLeaseBeforeMotorcycle() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.browser, .carLife, .zeeho, .zeeho62, .ninebot, .kove24, .kove800XEY,
                             .koveVideoLease, .motorcycle, .motorcyclePXC, .cfmoto5, .cfmoto62, .eylink,
                             .tailing, .tailingSeven, .declaredJPEG, .zxmoto, .carLinkDirect, .carLinkRelay]
        var calls: [P] = []
        let providers: [P: () -> Void] = Dictionary(uniqueKeysWithValues: expected.reversed().map { id in (id, { calls.append(id) }) })
        ReceiverOutputRegistry.stop(providers)
        ReceiverOutputRegistry.stop(providers)
        XCTAssertEqual(calls, expected + expected)
    }
}

import XCTest
@testable import DerPlayReceiverSupport

final class ReceiverOutputRegistryTests: XCTestCase {
    func testStartupOrderMatchesBuild63() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.zeeho, .cfmoto, .motorcycle, .eylink, .ninebot, .declaredJPEG,
                             .tailingSeven, .tailing, .zxmoto, .carLife, .carLinkDirect, .carLinkRelay, .browser]
        XCTAssertEqual(ReceiverOutputRegistry.startupOrder, expected)
    }

    func testSelectionReturnsOnlyConfiguredProvidersInCompatibilityOrder() {
        let selection = ReceiverOutputRegistry.Selection(
            zeeho: true, cfmoto: false, motorcycle: true, eylink: false, ninebot: true,
            declaredJPEG: false, tailingSeven: true, tailing: false, zxmoto: true,
            carLife: false, carLinkDirect: true, carLinkRelay: false, browser: true)
        XCTAssertEqual(selection.providers, [.zeeho, .motorcycle, .ninebot, .tailingSeven, .zxmoto, .carLinkDirect, .browser])
    }

    func testSelectionAllEnabledMatchesHistoricalStartupPlan() {
        let selection = ReceiverOutputRegistry.Selection(
            zeeho: true, cfmoto: true, motorcycle: true, eylink: true, ninebot: true,
            declaredJPEG: true, tailingSeven: true, tailing: true, zxmoto: true,
            carLife: true, carLinkDirect: true, carLinkRelay: true, browser: true)
        XCTAssertEqual(selection.providers, ReceiverOutputRegistry.startupOrder)
    }

    func testSelectionDoesNotActivateShutdownOnlyResources() {
        let selection = ReceiverOutputRegistry.Selection(
            zeeho: false, cfmoto: false, motorcycle: false, eylink: false, ninebot: false,
            declaredJPEG: false, tailingSeven: false, tailing: false, zxmoto: false,
            carLife: false, carLinkDirect: false, carLinkRelay: false, browser: false)
        XCTAssertTrue(selection.providers.isEmpty)
        XCTAssertFalse(selection.providers.contains(.zeeho62))
        XCTAssertFalse(selection.providers.contains(.koveVideoLease))
        XCTAssertFalse(selection.providers.contains(.motorcyclePXC))
    }

    func testShutdownIncludesInactiveOutputsAndInvalidatesLeaseBeforeMotorcycle() {
        typealias P = ReceiverOutputRegistry.Provider
        let expected: [P] = [.browser, .carLife, .zeeho, .zeeho62, .ninebot, .kove24, .kove800XEY,
                             .koveVideoLease, .motorcycle, .motorcyclePXC, .cfmoto5, .cfmoto62, .eylink,
                             .tailing, .tailingSeven, .declaredJPEG, .zxmoto, .carLinkDirect, .carLinkRelay]
        XCTAssertEqual(ReceiverOutputRegistry.shutdownOrder, expected)
    }
}

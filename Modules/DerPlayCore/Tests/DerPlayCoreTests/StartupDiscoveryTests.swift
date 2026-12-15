import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class StartupDiscoveryTests: XCTestCase {
    func testBonjourHintDoesNotOverrideSavedAddressOrChangeFallbackSet() throws {
        let ip = "10.0.0.6", mask = "255.255.255.248"
        let normal = DeviceDiscovery.candidates(localIP: ip, netmask: mask, previousIP: nil)
        var browses = 0
        func priority(saved: String?, enabled: Bool, hint: String?) -> [String] {
            DeviceDiscovery.prioritizedCandidates(localIP: ip, netmask: mask, savedIP: saved, preferDiscovery: enabled) {
                browses += 1; return hint
            }
        }
        XCTAssertEqual(priority(saved: "10.0.0.3", enabled: true, hint: "10.0.0.4").first, "10.0.0.3")
        XCTAssertEqual(browses, 0)
        XCTAssertEqual(priority(saved: nil, enabled: false, hint: "10.0.0.4"), normal)
        XCTAssertEqual(browses, 0)
        XCTAssertEqual(priority(saved: "10.0.1.3", enabled: true, hint: "10.0.0.4").first, "10.0.0.4")
        XCTAssertEqual(browses, 1)
        XCTAssertEqual(Set(priority(saved: nil, enabled: true, hint: "10.0.0.4")), Set(normal))
        for hint in [nil, "bad", "10.0.0.0", "10.0.0.6", "10.0.0.7", "10.0.1.4"] {
            XCTAssertEqual(priority(saved: nil, enabled: true, hint: hint), normal)
        }
        let wide = DeviceDiscovery.prioritizedCandidates(localIP: "10.20.3.12", netmask: "255.255.0.0", savedIP: nil, preferDiscovery: true) { "10.20.8.40" }
        XCTAssertEqual(wide.first, "10.20.8.40")
        XCTAssertTrue(Set(DeviceDiscovery.candidates(localIP: "10.20.3.12", netmask: "255.255.0.0", previousIP: nil)).isSubset(of: Set(wide)))
        enum Cancel: Error { case stopped }
        XCTAssertThrowsError(try DeviceDiscovery.prioritizedCandidates(localIP: ip, netmask: mask, savedIP: nil, preferDiscovery: true) { throw Cancel.stopped })
    }

    func testProgressDistinguishesTCPFromAuthenticationAndFirstPicture() {
        var progress = ProjectionStartupProgress()
        func failure(_ requested: Bool = true, _ local: Bool = true, _ tracked: Bool = true, _ newer: Bool = false) -> ProjectionStartupProgress.DeadlineFailure? {
            progress.deadlineFailure(requested: requested, expectsLocalControl: local, tracksOpeningPicture: tracked, allowsLongVideoWait: newer)
        }
        XCTAssertEqual(failure(false), .notAuthorized)
        XCTAssertNil(failure(true, false))
        XCTAssertEqual(failure(), .noControlTCP)
        XCTAssertEqual(failure(true, true, false), .notVerified)
        progress.note(.controlTCP, expectsLocalControl: false)
        XCTAssertNil(progress.milestone)
        progress.note(.controlTCP, expectsLocalControl: true)
        XCTAssertEqual(failure(), .notVerified)
        XCTAssertFalse(progress.controlVerified)
        XCTAssertFalse(progress.receivedVideo)
        XCTAssertTrue(progress.markVerified()); XCTAssertFalse(progress.markVerified())
        XCTAssertEqual(failure(), .noFirstFrame)
        progress.note(.record, expectsLocalControl: true)
        XCTAssertEqual(failure(), .noVideoSetup)
        progress.note(.screenSetup, expectsLocalControl: true)
        progress.note(.record, expectsLocalControl: true)
        XCTAssertEqual(failure(), .noVideoTCP)
        progress.note(.videoTCP, expectsLocalControl: true)
        XCTAssertEqual(failure(), .noKeyFrame)
        XCTAssertNil(failure(true, true, true, true))
        XCTAssertFalse(progress.receivedVideo)
        progress.markVideo()
        XCTAssertNil(failure())
        progress.reset()
        XCTAssertNil(progress.milestone)
        XCTAssertFalse(progress.controlVerified)
        XCTAssertFalse(progress.receivedVideo)
        XCTAssertEqual(failure(), .noControlTCP)
    }
}

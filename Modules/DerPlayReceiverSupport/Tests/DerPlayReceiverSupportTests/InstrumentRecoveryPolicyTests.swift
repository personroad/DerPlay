import XCTest
@testable import DerPlayReceiverSupport

final class InstrumentRecoveryPolicyTests: XCTestCase {
    func testStaleVideoRequiresSameProbeGenerationAddressAndNoFreshFrame() {
        let generation = UUID()
        let probe = InstrumentRecoveryProbe(
            instrument: .cfmoto,
            address: "192.168.1.10",
            receiverGeneration: generation,
            reconnectStartedAt: 100
        )
        XCTAssertTrue(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: probe, currentGeneration: generation,
            currentAddress: "192.168.1.10", lastInstrumentVideoAt: nil
        ))
        XCTAssertFalse(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: probe, currentGeneration: generation,
            currentAddress: "192.168.1.10", lastInstrumentVideoAt: 100
        ))
        XCTAssertFalse(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: probe, currentGeneration: generation,
            currentAddress: "192.168.1.10", lastInstrumentVideoAt: 101
        ))
    }

    func testNewAttemptGenerationOrNetworkInvalidatesOldProbe() {
        let generation = UUID()
        let probe = InstrumentRecoveryProbe(instrument: .ninebot, address: "10.0.0.1",
                                             receiverGeneration: generation, reconnectStartedAt: 20)
        let newerProbe = InstrumentRecoveryProbe(instrument: .ninebot, address: "10.0.0.1",
                                                 receiverGeneration: generation, reconnectStartedAt: 21)
        XCTAssertFalse(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: newerProbe, currentGeneration: generation,
            currentAddress: "10.0.0.1", lastInstrumentVideoAt: nil
        ))
        XCTAssertFalse(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: probe, currentGeneration: UUID(),
            currentAddress: "10.0.0.1", lastInstrumentVideoAt: nil
        ))
        XCTAssertFalse(InstrumentRecoveryPolicy.shouldReportStale(
            probe: probe, activeProbe: probe, currentGeneration: generation,
            currentAddress: "10.0.0.2", lastInstrumentVideoAt: nil
        ))
    }

    func testDisplayNamesRemainStable() {
        XCTAssertEqual(ReconnectingInstrument.allCases.map(\.displayName), ["九号", "极核 6.2 寸", "春风"])
    }
}

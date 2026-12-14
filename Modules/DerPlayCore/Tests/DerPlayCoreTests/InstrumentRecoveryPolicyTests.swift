import XCTest
@testable import DerPlayCore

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

extension InstrumentRecoveryPolicyTests {
    func testStateOwnsReconnectVideoAndReset() {
        let generation = UUID()
        var state = InstrumentRecoveryState()
        XCTAssertFalse(state.observeVideo(isKeyFrame: false, now: 1))
        XCTAssertNil(state.lastVideoAt)
        XCTAssertTrue(state.observeVideo(isKeyFrame: true, now: 2))
        XCTAssertFalse(state.observeVideo(isKeyFrame: false, now: 3))
        let old = state.begin(instrument: .cfmoto, address: "a", generation: generation, now: 4)
        let current = state.begin(instrument: .cfmoto, address: "a", generation: generation, now: 5)
        XCTAssertFalse(state.reportStale(old, generation: generation, address: "a"))
        XCTAssertFalse(state.reportStale(current, generation: UUID(), address: "a"))
        XCTAssertFalse(state.reportStale(current, generation: generation, address: "b"))
        XCTAssertTrue(state.reportStale(current, generation: generation, address: "a"))
        XCTAssertTrue(state.observeVideo(isKeyFrame: false, now: 6))
        XCTAssertFalse(state.reportStale(current, generation: generation, address: "a"))
        let ninebot = state.begin(instrument: .ninebot, address: "a", generation: generation, now: 7)
        XCTAssertTrue(state.reportStale(ninebot, generation: generation, address: "a"))
        XCTAssertFalse(state.observeVideo(isKeyFrame: false, now: 8))
        state.reset()
        XCTAssertNil(state.lastVideoAt)
        XCTAssertFalse(state.reportStale(ninebot, generation: generation, address: "a"))
    }
}

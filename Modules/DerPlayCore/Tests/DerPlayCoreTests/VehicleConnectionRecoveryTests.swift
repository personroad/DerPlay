import Foundation
import XCTest
@testable import DerPlayCore

final class VehicleConnectionRecoveryTests: XCTestCase {
    func testTimeoutOrderChannelFamiliesAndReadingRecovery() {
        var recovery = VehicleConnectionRecovery()
        recovery.beginConnect(now: 1)
        XCTAssertNil(recovery.timeout(now: 16, writeOutstanding: false, firstDataTimeout: 12))
        XCTAssertEqual(recovery.timeout(now: 16.1, writeOutstanding: false, firstDataTimeout: 12), .connect)
        recovery.beginChannel(now: 20)
        XCTAssertNil(recovery.timeout(now: 45, writeOutstanding: false, firstDataTimeout: 25))
        XCTAssertEqual(recovery.timeout(now: 45.1, writeOutstanding: false, firstDataTimeout: 25), .firstData)
        recovery.queuedWrite(now: 35)
        XCTAssertEqual(recovery.timeout(now: 46, writeOutstanding: true, firstDataTimeout: 25), .write)
        recovery.recordReading(now: 46, channelData: true)
        XCTAssertTrue(recovery.hasValidChannelData)
        XCTAssertNil(recovery.timeout(now: 58, writeOutstanding: false, firstDataTimeout: 30))
        XCTAssertEqual(recovery.timeout(now: 58.1, writeOutstanding: false, firstDataTimeout: 30), .interruptedData)
        recovery.resetConnection()
        XCTAssertFalse(recovery.hasValidChannelData)
        XCTAssertNil(recovery.timeout(now: 100, writeOutstanding: false, firstDataTimeout: 12))
        XCTAssertEqual(recovery.lastReadingUptime, 46)
        recovery.recordReading(now: 101, channelData: false)
        XCTAssertFalse(recovery.hasValidChannelData)
        XCTAssertEqual(recovery.lastReadingUptime, 101)
        recovery.clearReadingHistory(); XCTAssertNil(recovery.lastReadingUptime)
    }
    func testReconnectBackoffAndDisconnectExceptions() {
        var recovery = VehicleConnectionRecovery()
        XCTAssertEqual((0..<7).map { _ in recovery.nextRetryDelay() }, [2,4,8,16,30,30,30])
        recovery.recordReading(now: 1, channelData: false)
        XCTAssertEqual(recovery.nextRetryDelay(), 2)
        let ant = UUID(), other = UUID()
        recovery.markDisconnecting(ant, now: 10); recovery.markDisconnecting(other, now: 10)
        XCTAssertTrue(recovery.shouldWaitForDisconnect(ant, now: 12.99, allowsTimeout: true))
        XCTAssertFalse(recovery.shouldWaitForDisconnect(ant, now: 13, allowsTimeout: true))
        XCTAssertFalse(recovery.consumeDisconnect(ant))
        XCTAssertTrue(recovery.shouldWaitForDisconnect(other, now: 100, allowsTimeout: false))
        XCTAssertTrue(recovery.consumeDisconnect(other))
        XCTAssertFalse(recovery.consumeDisconnect(other))
        recovery.markDisconnecting(ant, now: 100); recovery.clearDisconnects()
        XCTAssertFalse(recovery.shouldWaitForDisconnect(ant, now: 100, allowsTimeout: false))
    }
}

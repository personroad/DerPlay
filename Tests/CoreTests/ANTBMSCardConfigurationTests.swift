#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import XCTest
@testable import DerPlayProtocolCore

final class ANTBMSCardConfigurationTests: XCTestCase {
    private func reading(cells: [Double?] = [4.1, nil, 4.106], temperatures: [Double?] = [nil, 14],
                         protection: UInt64 = 0) -> ANTBMSReading {
        ANTBMSReading(voltage: 82.78, current: -12.3, power: -1018, stateOfCharge: 78,
            stateOfHealth: 100, stateCode: 4, capacityAh: 170, remainingAh: 131.92,
            cells: cells, temperatures: temperatures, mosTemperature: 15,
            protectionBits: protection, warningBits: 0)
    }

    func testReservedStatusEvidence() {
        XCTAssertEqual(ANTBMSStatusPanel(reading: nil).state, .unavailable)
        var r = reading()
        XCTAssertEqual(ANTBMSStatusPanel(reading: r).state, .reportedClear)
        r.available.remove("warnings")
        XCTAssertEqual(ANTBMSStatusPanel(reading: r).state, .unknown)
        XCTAssertTrue(ANTBMSStatusPanel(reading: r).lines.contains("告警 --"))
        r = reading(protection: 1)
        XCTAssertEqual(ANTBMSStatusPanel(reading: r).state, .reportedAlarm)
        r.available.remove("protection")
        XCTAssertEqual(ANTBMSStatusPanel(reading: r).state, .unknown)
        XCTAssertTrue(ANTBMSStatusPanel(reading: r).lines.contains("保护 --"))
    }

    func testLocalDetailsPreserveCompactFieldsAndMissingValues() {
        let card = ANTBMSCardConfiguration(savedFields: ["charge", "cellDelta"])
        var value = reading(protection: 1)
        value.available.remove("capacity"); value.available.remove("remaining")
        let compact = card.localRows(for: value), expanded = card.localRows(for: value, details: true)
        XCTAssertEqual(compact.count, 3)
        XCTAssertEqual(expanded.count, ANTBMSCardConfiguration.Field.allCases.count + 1)
        XCTAssertTrue(compact[0].contains("告警")); XCTAssertTrue(expanded[0].contains("告警")); XCTAssertTrue(expanded[0].contains("详情"))
        XCTAssertTrue(expanded.contains { $0.contains("--Ah") })
        XCTAssertEqual(compact[2], ANTBMSCardConfiguration.Field.cellDelta.text(value))
        XCTAssertEqual(card.fields, [.charge, .cellDelta])
        XCTAssertEqual(card.localRows(for: value), compact)
    }

    func testExistingUsersKeepAllMetricsInTwoLines() {
        let card = ANTBMSCardConfiguration()
        XCTAssertEqual(card.lines(for: reading()),
                       ["蚂蚁  78%  82.78V  14°C", "-12.3A  -1018W  压差 6mV"])
    }

    func testCompactCardPreservesExistingFields() {
        let card = ANTBMSCardConfiguration(savedFields: ANTBMSCardConfiguration.compactFields.map(\.rawValue))
        XCTAssertEqual(card.lines(for: reading()), ["蚂蚁  78%  82.78V  压差 6mV"])
    }

    func testLegacySixFieldPreferencesRemainUnchanged() {
        let legacy = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "temperature",
                                                           "current", "power", "cellDelta"])
        XCTAssertEqual(legacy.fields, [.charge, .voltage, .temperature, .current, .power, .cellDelta])
    }

    func testCapacityFieldShowsRemainingOverTotalAndNeverFakesMissingValues() {
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacitySummary.text(reading()), "131.92/170.0Ah")
        var missing = reading()
        missing.available.remove("remaining")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacitySummary.text(missing), "--/--Ah")
    }

    func testSavedFieldsNormalizeDuplicatesAndUnknownValues() {
        let card = ANTBMSCardConfiguration(savedFields: ["cellDelta", "unknown", "voltage", "cellDelta"])
        XCTAssertEqual(card.fields, [.cellDelta, .voltage])
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: []).fields, ANTBMSCardConfiguration().fields)
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: ["unknown"]).fields, ANTBMSCardConfiguration().fields)
    }

    func testLastMetricCannotBeHiddenAndSelectionCanBeSavedAndRestored() {
        var card = ANTBMSCardConfiguration(savedFields: ["cellDelta"])
        XCTAssertFalse(card.set(.cellDelta, visible: false))
        XCTAssertTrue(card.set(.voltage, visible: true))
        XCTAssertTrue(card.set(.cellDelta, visible: false))
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue))
        XCTAssertEqual(restored, card)
        XCTAssertEqual(restored.fields, [.voltage])
    }

    func testMissingSensorsAreUnknownAndAlarmSurvivesFieldSelection() {
        let card = ANTBMSCardConfiguration(savedFields: ["temperature", "cellDelta"])
        XCTAssertEqual(card.lines(for: reading(cells: [nil, nil], temperatures: [], protection: 1)),
            ["蚂蚁  --°C  压差 --mV · 告警"])
    }

    func testCustomOrderIsRenderedAndSurvivesTogglingAndRestoring() {
        var card = ANTBMSCardConfiguration(savedFields: ["cellDelta", "voltage", "charge"])
        XCTAssertEqual(card.lines(for: reading()), ["蚂蚁  压差 6mV  82.78V  78%"])
        card.move(.charge, to: 0)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .voltage])
        card.set(.current, visible: true)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .voltage, .current])
        card.set(.voltage, visible: false)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .current])
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue))
        XCTAssertEqual(restored, card)
        let previous = card
        card.move(.temperature, to: 0)
        card.move(.charge, to: -1)
        card.move(.charge, to: 99)
        XCTAssertEqual(card, previous)
    }

    func testCapacityFieldsPreserveRealZeroAndExplicitMissingAvailability() {
        var value = reading()
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacity.text(value), "170.00Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(value), "131.92Ah")
        var zero = ANTBMSReading(voltage: 0, current: 0, power: 0, stateOfCharge: 0, stateOfHealth: nil, stateCode: 1,
            capacityAh: 0, remainingAh: 0, cells: [], temperatures: [], mosTemperature: nil, protectionBits: 0, warningBits: 0)
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(zero), "0.00Ah")
        zero.available = []; value.available.remove("capacity"); value.available.remove("remaining")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(zero), "--Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacity.text(value), "--Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(value), "--Ah")
        XCTAssertTrue(ANTBMSCardConfiguration.Scene.charging.fields.contains(.capacity))
        XCTAssertTrue(ANTBMSCardConfiguration.Scene.charging.fields.contains(.remaining))
    }

    func testScenesPreserveDataAvailabilityAndExplicitSelection() {
        for scene in ANTBMSCardConfiguration.Scene.allCases {
            var config = ANTBMSCardConfiguration()
            config.apply(scene)
            XCTAssertEqual(config.fields, scene.fields)
            XCTAssertEqual(config.mode, .custom)
            XCTAssertEqual(config.fields.first, .charge)
            let previous = config
            _ = config.lines(for: reading(cells: [], temperatures: []))
            XCTAssertEqual(config, previous)
        }
    }
}

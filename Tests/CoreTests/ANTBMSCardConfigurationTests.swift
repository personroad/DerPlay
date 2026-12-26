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

    func testReservedStatusPartitionsAndLegacyFallback() {
        typealias C = ANTBMSCardConfiguration
        var checks = 0
        for vertical in [false, true] {
            for length in 44...500 {
                for thickness in [44, 65, 100, 180] {
                    let strip = CGRect(x: 7, y: 13, width: vertical ? thickness : length, height: vertical ? length : thickness)
                    let old = C(customSizeSaved: [55, 80], reservedAnchorSaved: [0.2, 0.8])
                    var enabled = old; enabled.reservedStatusEnabled = true
                    XCTAssertEqual(old.reservedRegions(in: strip, vertical: vertical)?.battery, strip)
                    XCTAssertNil(old.reservedRegions(in: strip, vertical: vertical)?.status)
                    let regions = enabled.reservedRegions(in: strip, vertical: vertical)!
                    XCTAssertTrue(strip.contains(regions.battery))
                    if length >= 88 {
                        let status = regions.status!
                        XCTAssertTrue(strip.contains(status))
                        XCTAssertEqual(regions.battery.union(status), strip)
                        XCTAssertTrue(regions.battery.intersection(status).isEmpty)
                        XCTAssertGreaterThanOrEqual(min(status.width, status.height), 44)
                    } else { XCTAssertNil(regions.status); XCTAssertEqual(regions.battery, strip) }
                    XCTAssertTrue(regions.battery.contains(enabled.reservedPanelFrame(in: regions.battery)!))
                    XCTAssertEqual(old.overlayFrame(in: strip, imageSize: CGSize(width: 640, height: 122)), enabled.overlayFrame(in: strip, imageSize: CGSize(width: 640, height: 122)))
                    checks += 1
                }
            }
        }
        XCTAssertEqual(checks, 3656)
        XCTAssertNil(C(reservedStatusEnabled: true).reservedRegions(in: CGRect(x: 0, y: 0, width: 43, height: 300), vertical: true))
        print("PASS \(checks) reserved status partitions")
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

    func testCustomSizeValidationAndLegacyFallback() {
        typealias C = ANTBMSCardConfiguration
        for saved in [[], [20], [20, 100, 20], [0, 100], [20, 105], [23, 100], [Int.max, 50]] {
            XCTAssertNil(C(customSizeSaved: saved).customSize)
        }
        let old = C(sizeRawValue: 2, anchorX: 0.2, anchorY: 0.7)
        XCTAssertNil(old.customSize)
        let restored = C(sizeRawValue: 2, anchorX: 0.2, anchorY: 0.7, customSizeSaved: [55, 80])
        XCTAssertEqual(restored.customSize?.saved, [55, 80])
        XCTAssertEqual(restored.anchor, old.anchor)
        var reset = restored; reset.customSize = nil
        XCTAssertEqual(reset, old)
    }

    func testCustomSizeAllCombinationsAcrossOutputsAndReservedStrips() {
        typealias C = ANTBMSCardConfiguration
        let canvases = [CGRect(x: 0, y: 0, width: 480, height: 272), CGRect(x: 7, y: 13, width: 848, height: 480),
                        CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 300, height: 600)]
        let strips = [CGRect(x: 16, y: 10, width: 80, height: 300), CGRect(x: 280, y: 10, width: 90, height: 300),
                      CGRect(x: 0, y: 0, width: 500, height: 64), CGRect(x: 0, y: 350, width: 500, height: 70),
                      CGRect(x: 0, y: 0, width: 44, height: 44)]
        let images = [CGSize(width: 640, height: 64), CGSize(width: 640, height: 122), CGSize(width: 640, height: 328)]
        var checks = 0
        for w in C.CustomSize.percentages {
            for h in C.CustomSize.percentages {
                for xy in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0), (0.3, 0.7)] {
                    let c = C(anchorX: xy.0, anchorY: xy.1, customSizeSaved: [w, h])
                    for bounds in canvases { for image in images {
                        let r = c.overlayFrame(in: bounds, imageSize: image)
                        XCTAssertGreaterThan(r.width, 0)
                        XCTAssertTrue(bounds.insetBy(dx: -0.000001, dy: -0.000001).contains(r))
                        XCTAssertLessThanOrEqual(r.width, bounds.width * CGFloat(w) / 100 + 0.000001)
                        XCTAssertLessThanOrEqual(r.height, bounds.height * CGFloat(h) / 100 + 0.000001)
                        XCTAssertEqual(r.width / r.height, image.width / image.height, accuracy: 0.000001)
                        checks += 1
                    } }
                    for strip in strips {
                        guard let r = c.reservedPanelFrame(in: strip) else { XCTFail("Valid strip rejected"); continue }
                        XCTAssertTrue(strip.insetBy(dx: -0.000001, dy: -0.000001).contains(r))
                        XCTAssertEqual(r.midX, strip.midX, accuracy: 0.000001)
                        XCTAssertEqual(r.midY, strip.midY, accuracy: 0.000001)
                        XCTAssertEqual(r.width, max(44, strip.width * CGFloat(w) / 100), accuracy: 0.000001)
                        XCTAssertEqual(r.height, max(44, strip.height * CGFloat(h) / 100), accuracy: 0.000001)
                        checks += 1
                    }
                }
            }
        }
        XCTAssertEqual(checks, 24565)
        print("PASS: \(checks) custom BMS overlay/reserved rectangle cases")
        XCTAssertNil(C().reservedPanelFrame(in: .zero))
        XCTAssertNil(C().reservedPanelFrame(in: .null))
        XCTAssertNil(C(customSizeSaved: [50, 50]).reservedPanelFrame(in: CGRect(x: 0, y: 0, width: 43, height: 100)))
        for strip in strips { XCTAssertEqual(C().reservedPanelFrame(in: strip), strip) }
    }

    func testReservedPositionsStayIndependentAcrossSizesAndStrips() {
        typealias C = ANTBMSCardConfiguration
        let strips = [CGRect(x: 12, y: 8, width: 80, height: 300), CGRect(x: 300, y: 11, width: 90, height: 300),
                      CGRect(x: 9, y: 0, width: 480, height: 64), CGRect(x: 9, y: 400, width: 480, height: 70),
                      CGRect(x: 3, y: 5, width: 44, height: 44)]
        let canvas = CGRect(x: 0, y: 0, width: 848, height: 480), image = CGSize(width: 640, height: 120)
        var checks = 0
        for w in C.CustomSize.percentages { for h in C.CustomSize.percentages {
            let baseline = C(anchorX: 0.3, anchorY: 0.7, customSizeSaved: [w, h])
            for position in C.ReservedPosition.allCases {
                var card = baseline; card.reservedPosition = position
                XCTAssertEqual(card.overlayFrame(in: canvas, imageSize: image), baseline.overlayFrame(in: canvas, imageSize: image))
                for strip in strips {
                    guard let frame = card.reservedPanelFrame(in: strip) else { XCTFail("Valid strip rejected"); continue }
                    XCTAssertTrue(strip.insetBy(dx: -0.000001, dy: -0.000001).contains(frame))
                    XCTAssertEqual(frame.minX, strip.minX + (strip.width - frame.width) * CGFloat(position.anchor.x), accuracy: 0.000001)
                    XCTAssertEqual(frame.minY, strip.minY + (strip.height - frame.height) * CGFloat(position.anchor.y), accuracy: 0.000001)
                    checks += 1
                }
                card.customSize = nil
                XCTAssertEqual(card.reservedPanelFrame(in: strips[0]), strips[0])
            }
        } }
        XCTAssertEqual(checks, 7225)
        print("PASS: \(checks) independent reserved BMS placement cases")
        XCTAssertEqual(C(reservedPositionRawValue: 4).reservedPosition, .bottomRight)
        for invalid in [-1, 5, Int.max] { XCTAssertEqual(C(reservedPositionRawValue: invalid).reservedPosition, .center) }
        XCTAssertEqual(C().reservedPosition, .center)
    }

    func testFreeReservedPlacementRoundTripAndIsolation() {
        typealias C = ANTBMSCardConfiguration
        let strips = [CGRect(x: 12, y: 8, width: 80, height: 300), CGRect(x: 300, y: 11, width: 90, height: 300),
                      CGRect(x: 9, y: 0, width: 480, height: 64), CGRect(x: 9, y: 400, width: 480, height: 70),
                      CGRect(x: 3, y: 5, width: 44, height: 44)]
        let canvas = CGRect(x: 0, y: 0, width: 848, height: 480), image = CGSize(width: 640, height: 120)
        var checks = 0
        for w in C.CustomSize.percentages { for h in C.CustomSize.percentages {
            let base = C(anchorX: 0.3, anchorY: 0.7, customSizeSaved: [w,h])
            for strip in strips { for x in [-1.0, 0, 0.25, 0.5, 0.75, 1, 2] { for y in [-1.0, 0, 0.25, 0.5, 0.75, 1, 2] {
                var card = base
                let initial = card.reservedPanelFrame(in: strip)!
                let dx = strip.width - initial.width, dy = strip.height - initial.height
                let origin = CGPoint(x: strip.minX + dx * CGFloat(x), y: strip.minY + dy * CGFloat(y))
                guard let anchor = card.reservedAnchor(in: strip, proposedOrigin: origin) else { XCTFail("valid drag rejected"); continue }
                card.reservedCustomAnchor = anchor
                let frame = card.reservedPanelFrame(in: strip)!
                XCTAssertTrue(strip.insetBy(dx: -0.000001, dy: -0.000001).contains(frame))
                XCTAssertEqual(anchor.x, dx > 0 ? min(1,max(0,x)) : 0.5, accuracy: 0.000001)
                XCTAssertEqual(anchor.y, dy > 0 ? min(1,max(0,y)) : 0.5, accuracy: 0.000001)
                XCTAssertEqual(frame.minX, strip.minX + dx * CGFloat(anchor.x), accuracy: 0.000001)
                XCTAssertEqual(frame.minY, strip.minY + dy * CGFloat(anchor.y), accuracy: 0.000001)
                XCTAssertEqual(card.overlayFrame(in: canvas, imageSize: image), base.overlayFrame(in: canvas, imageSize: image))
                checks += 1
            } } }
        } }
        XCTAssertEqual(checks, 70805)
        print("PASS: \(checks) free reserved BMS drag cases")
    }

    func testFreeReservedPersistenceAndInvalidGeometry() {
        typealias C = ANTBMSCardConfiguration
        var card = C(customSizeSaved: [50,50], reservedPositionRawValue: 4, reservedAnchorSaved: [0.25,0.75])
        XCTAssertEqual(card.reservedAnchor, .init(x: 0.25,y: 0.75))
        for values: [Double] in [[], [0.2], [0.2,0.4,0.5], [-0.1,0], [1.1,0], [.nan,0], [0,.infinity]] {
            XCTAssertNil(C(reservedPositionRawValue: 4, reservedAnchorSaved: values).reservedCustomAnchor)
            XCTAssertEqual(C(reservedPositionRawValue: 4, reservedAnchorSaved: values).reservedAnchor, .init(x: 1,y: 1))
        }
        let strip = CGRect(x: 10,y: 20,width: 44,height: 100)
        XCTAssertEqual(card.reservedAnchor(in: strip, proposedOrigin: CGPoint(x: 100,y: 20)), .init(x: 0.25,y: 0))
        XCTAssertNil(card.reservedAnchor(in: .null, proposedOrigin: .zero))
        XCTAssertNil(card.reservedAnchor(in: strip, proposedOrigin: CGPoint(x: CGFloat.nan,y: 0)))
        card.snapReserved(to: .topRight)
        XCTAssertNil(card.reservedCustomAnchor)
        XCTAssertEqual(card.reservedAnchor, .init(x: 1,y: 0))
        card.customSize = nil
        XCTAssertNil(card.reservedAnchor(in: strip, proposedOrigin: .zero))
        XCTAssertEqual(card.reservedPanelFrame(in: strip), strip)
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
        XCTAssertEqual(card.size, .medium)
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
        let card = ANTBMSCardConfiguration(savedFields: ["cellDelta", "unknown", "voltage", "cellDelta"], sizeRawValue: 99)
        XCTAssertEqual(card.fields, [.cellDelta, .voltage])
        XCTAssertEqual(card.size, .medium)
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: []).fields, ANTBMSCardConfiguration().fields)
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: ["unknown"]).fields, ANTBMSCardConfiguration().fields)
    }

    func testLastMetricCannotBeHiddenAndSelectionCanBeSavedAndRestored() {
        var card = ANTBMSCardConfiguration(savedFields: ["cellDelta"], sizeRawValue: 2)
        XCTAssertFalse(card.set(.cellDelta, visible: false))
        XCTAssertTrue(card.set(.voltage, visible: true))
        XCTAssertTrue(card.set(.cellDelta, visible: false))
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue), sizeRawValue: card.size.rawValue)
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
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue),
            sizeRawValue: card.size.rawValue, positionRawValue: card.position.rawValue,
            backgroundRawValue: card.background.rawValue)
        XCTAssertEqual(restored, card)
        let previous = card
        card.move(.temperature, to: 0)
        card.move(.charge, to: -1)
        card.move(.charge, to: 99)
        XCTAssertEqual(card, previous)
    }

    func testExistingPositionsAndBackgroundSurviveUpgrade() {
        XCTAssertEqual(ANTBMSCardConfiguration(positionRawValue: 0).position, .topRight)
        XCTAssertEqual(ANTBMSCardConfiguration(positionRawValue: 1).position, .bottomRight)
        let card = ANTBMSCardConfiguration(positionRawValue: 2, backgroundRawValue: 0)
        XCTAssertEqual(card.position, .topLeft)
        XCTAssertTrue(card.position.isAtTop)
        XCTAssertFalse(card.position.isAtRight)
        XCTAssertEqual(card.background.opacity, 0.45)
        let fallback = ANTBMSCardConfiguration(positionRawValue: 99, backgroundRawValue: 99)
        XCTAssertEqual(fallback.position, .topRight)
        XCTAssertEqual(fallback.background.opacity, 0.86)
        XCTAssertFalse(ANTBMSCardConfiguration.Position.bottomLeft.isAtTop)
        XCTAssertFalse(ANTBMSCardConfiguration.Position.bottomLeft.isAtRight)
    }

    func testNewPreferencesPreserveLegacyDefaultsAndInvalidValues() {
        let legacy = ANTBMSCardConfiguration()
        XCTAssertEqual(legacy.style, .classic); XCTAssertEqual(legacy.lossDisplay, .legacy)
        XCTAssertNil(legacy.customAnchor)
        let invalid = ANTBMSCardConfiguration(styleRawValue: 99, lossDisplayRawValue: 99, anchorX: .nan, anchorY: 0.5)
        XCTAssertEqual(invalid, legacy)
        XCTAssertNil(ANTBMSCardConfiguration(anchorX: 0.4).customAnchor)
    }
    func testScenesAreExplicitStableAndKeepPlacementAndAppearance() {
        for scene in ANTBMSCardConfiguration.Scene.allCases {
            var card = ANTBMSCardConfiguration(sizeRawValue: 2, positionRawValue: 3, backgroundRawValue: 0,
                lossDisplayRawValue: 1, anchorX: 0.2, anchorY: 0.6)
            card.apply(scene)
            XCTAssertEqual(card.fields, scene.fields); XCTAssertEqual(card.fields.first, .charge)
            XCTAssertEqual(card.style, .prominent); XCTAssertEqual(card.mode, .custom)
            XCTAssertEqual(card.size, .large); XCTAssertEqual(card.background, .light); XCTAssertEqual(card.lossDisplay, .hidden)
            XCTAssertEqual(card.customAnchor, .init(x: 0.2, y: 0.6))
            let before = card
            _ = card.lines(for: reading()); _ = card.lines(for: reading(cells: [], temperatures: []))
            XCTAssertEqual(card, before)
        }
    }
    func testCustomPositionClampsAndCornerSelectionResetsIt() {
        var card = ANTBMSCardConfiguration(anchorX: -9, anchorY: 10)
        XCTAssertEqual(card.anchor, .init(x: 0, y: 1))
        card.snap(to: .topRight)
        XCTAssertNil(card.customAnchor); XCTAssertEqual(card.anchor, .init(x: 1, y: 0))
        XCTAssertEqual(ANTBMSCardConfiguration.Anchor(x: .infinity, y: .nan), .init(x: 0.5, y: 0.5))
    }
    func testPlacementStaysInsideEveryCanvasWithTallCardsAndPortraitOutput() {
        for size in ANTBMSCardConfiguration.Size.allCases {
            for position in ANTBMSCardConfiguration.Position.allCases {
                var card = ANTBMSCardConfiguration(sizeRawValue: size.rawValue, positionRawValue: position.rawValue)
                for dimensions in [(480,272),(848,480),(1024,600),(800,480),(1600,770),(1024,484),(2048,968),(480,800),(20,12)] {
                    let bounds = CGRect(x: 13, y: 17, width: dimensions.0, height: dimensions.1)
                    for height in [64,72,122,176,252,1800] {
                        let image = CGSize(width: 640, height: height)
                        let rect = card.overlayFrame(in: bounds, imageSize: image)
                        XCTAssertTrue(bounds.contains(rect), "\(bounds) \(rect)")
                        XCTAssertEqual(rect.width / rect.height, image.width / image.height, accuracy: 0.0001)
                    }
                    card.customAnchor = .init(x: 0.3, y: 0.7)
                    let rect = card.overlayFrame(in: bounds, imageSize: CGSize(width: 640, height: 252))
                    XCTAssertTrue(bounds.contains(rect))
                    card.customAnchor = nil
                }
            }
        }
    }
    func testNormalizedTravelRemainsStableAcrossResolutions() {
        let card = ANTBMSCardConfiguration(anchorX: 0.3, anchorY: 0.7)
        for dimensions in [(480,272),(848,480),(1024,600),(2048,968)] {
            let bounds = CGRect(x: 0, y: 0, width: dimensions.0, height: dimensions.1)
            let frame = card.overlayFrame(in: bounds, imageSize: CGSize(width: 640, height: 186))
            let margin = max(6, bounds.width * 0.007)
            XCTAssertEqual((frame.minX - margin) / (bounds.width - margin * 2 - frame.width), 0.3, accuracy: 0.0001)
            XCTAssertEqual((frame.minY - margin) / (bounds.height - margin * 2 - frame.height), 0.7, accuracy: 0.0001)
        }
        XCTAssertEqual(card.overlayFrame(in: .zero, imageSize: CGSize(width: 640, height: 176)), .zero)
    }
    func testProminentFieldsCanBeReorderedWithoutLosingPlacement() {
        var card = ANTBMSCardConfiguration(anchorX: 0.2, anchorY: 0.4)
        card.apply(.monitoring); card.move(.cellDelta, to: 0)
        XCTAssertEqual(card.fields.first, .cellDelta)
        XCTAssertEqual(card.style, .prominent); XCTAssertEqual(card.anchor, .init(x: 0.2, y: 0.4))
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue), sizeRawValue: card.size.rawValue,
            positionRawValue: card.position.rawValue, backgroundRawValue: card.background.rawValue, modeRawValue: card.mode.rawValue,
            styleRawValue: card.style.rawValue, lossDisplayRawValue: card.lossDisplay.rawValue, anchorX: card.anchor.x, anchorY: card.anchor.y)
        XCTAssertEqual(restored, card)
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

}

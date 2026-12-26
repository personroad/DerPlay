import XCTest
import DerPlayCore

final class TouchSlotsSnapshotTests: XCTestCase {
    func testDuplicateIDSnapshotIsRejectedWithoutReleasingHeldContacts() {
        var slots = TouchSlots(count: 3)
        let first = TouchPoint(id: 1, x: 0.2, y: 0.3)
        let second = TouchPoint(id: 2, x: 0.7, y: 0.8)

        let initial = slots.update(source: "browser", points: [first, second])
        XCTAssertEqual(initial.count, 1)
        XCTAssertEqual(initial[0].count, 2)

        let duplicate = TouchPoint(id: 1, x: 0.9, y: 0.9)
        XCTAssertTrue(slots.update(source: "browser", points: [first, duplicate]).isEmpty)
        XCTAssertFalse(slots.isEmpty)

        let next = TouchPoint(id: 2, x: 0.75, y: 0.85)
        let recovered = slots.update(source: "browser", points: [first, next])
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered[0].count, 2)
        XCTAssertTrue(recovered[0].allSatisfy(\.down))
        XCTAssertEqual(recovered[0].map(\.slot), [0, 1])
    }

    func testSameNumericIDFromDifferentSourcesRemainsIndependent() {
        var slots = TouchSlots(count: 2)
        let point = TouchPoint(id: 7, x: 0.5, y: 0.5)

        XCTAssertEqual(slots.update(source: "local", points: [point]).count, 1)
        XCTAssertEqual(slots.update(source: "browser", points: [point]).count, 1)
    }

    func testEmptySnapshotStillReleasesOnlyItsOwnSource() {
        var slots = TouchSlots(count: 2)
        let local = TouchPoint(id: 1, x: 0.1, y: 0.1)
        let browser = TouchPoint(id: 1, x: 0.9, y: 0.9)
        _ = slots.update(source: "local", points: [local])
        _ = slots.update(source: "browser", points: [browser])

        let release = slots.update(source: "local", points: [])
        XCTAssertEqual(release.count, 1)
        XCTAssertEqual(release[0].count, 2)
        XCTAssertEqual(release[0].filter { !$0.down }.count, 1)
        XCTAssertFalse(slots.isEmpty)
    }
    func testReplacementReleasesBeforeReusingSlot() {
        var slots = TouchSlots(count: 2)
        _ = slots.update(source: "vehicle", points: [.init(id: 1, x: 0.2, y: 0.3)])
        _ = slots.update(source: "local", points: [.init(id: 1, x: 0.8, y: 0.9)])
        let reports = slots.update(source: "vehicle", points: [.init(id: 2, x: 0.6, y: 0.7)])
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports[0].first(where: { $0.slot == 0 })?.down, false)
        XCTAssertEqual(reports[0].first(where: { $0.slot == 0 })?.x, 0.2)
        XCTAssertEqual(reports[1].first(where: { $0.slot == 0 })?.down, true)
        XCTAssertEqual(reports[1].first(where: { $0.slot == 0 })?.x, 0.6)
        XCTAssertTrue(reports.allSatisfy { $0.contains { $0.slot == 1 && $0.down } })
    }
    func testDuplicateSnapshotPreservesOtherSourceAndLastReleaseCoordinates() {
        var slots = TouchSlots(count: 2)
        _ = slots.update(source: "local", points: [.init(id: 1, x: 0.2, y: 0.3)])
        _ = slots.update(source: "browser", points: [.init(id: 1, x: 0.8, y: 0.9)])
        XCTAssertTrue(slots.update(source: "local", points: [
            .init(id: 1, x: 0.4, y: 0.5), .init(id: 1, x: 0.6, y: 0.7)
        ]).isEmpty)
        let reports = slots.update(source: "local", points: [])
        XCTAssertEqual(reports.count, 1)
        let released = reports.first?.first(where: { !$0.down })
        XCTAssertEqual(released?.slot, 0)
        XCTAssertEqual(released?.x, 0.2)
        XCTAssertEqual(released?.y, 0.3)
        XCTAssertTrue(reports.first?.contains { $0.slot == 1 && $0.down && $0.x == 0.8 && $0.y == 0.9 } ?? false)
    }
}

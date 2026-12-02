import Foundation
@main struct Smoke {
    static func main() {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { count += 1; precondition(condition(), "assertion \(count)") }
        typealias M = CarPlayNavigationMetadata
        func make(_ direction: M.Maneuver? = nil, _ distance: Double? = nil, _ road: String? = nil, _ arrival: Date? = nil) -> M {
            M(maneuver: direction, distanceMeters: distance, roadName: road, arrivalTime: arrival)
        }
        var session = CarPlayNavigationSession()
        let fake = UUID(), value = make(.left, 0, "测试道路", Date(timeIntervalSince1970: 1800000000))
        check(!session.replace(value, generation: fake))
        let token = session.start()
        check(session.snapshot == nil)
        check(session.replace(make(), generation: token))
        check(CarPlayNavigationCardState.resolve(session, generation: token) == nil)
        check(session.replace(value, generation: token))
        check(CarPlayNavigationCardState.resolve(session, generation: token)?.metadata == value)
        for distance in [-1.0, -Double.infinity, Double.infinity, Double.nan] {
            check(!session.replace(make(nil, distance), generation: token)); check(session.snapshot == value)
        }
        for interval in [Double.nan, Double.infinity, -Double.infinity] {
            check(!session.replace(make(nil, nil, nil, Date(timeIntervalSinceReferenceDate: interval)), generation: token)); check(session.snapshot == value)
        }
        for road in ["", "  ", "a\nb", "a\0b", String(repeating: "中", count: 1366)] {
            check(!session.replace(make(nil, nil, road), generation: token)); check(session.snapshot == value)
        }
        for direction in M.Maneuver.allCases {
            check(session.replace(make(direction), generation: token))
            check(CarPlayNavigationCardState.resolve(session, generation: token)?.metadata.maneuver == direction)
            check(session.snapshot?.distanceMeters == nil)
        }
        for single in [make(nil, 0), make(nil, 1234.5), make(nil, nil, "路"), make(nil, nil, nil, Date(timeIntervalSince1970: 0))] {
            check(session.replace(single, generation: token)); check(CarPlayNavigationCardState.resolve(session, generation: token)?.metadata == single)
        }
        for _ in 0..<100 {
            let old = session.generation!, next = session.start()
            check(old != next); check(session.snapshot == nil)
            check(!session.replace(value, generation: old)); check(session.replace(value, generation: next))
            check(!session.replace(nil, generation: old)); check(session.snapshot == value)
            check(CarPlayNavigationCardState.resolve(session, generation: old) == nil)
            check(session.replace(nil, generation: next)); check(CarPlayNavigationCardState.resolve(session, generation: next) == nil)
        }
        let last = session.generation!
        check(session.replace(value, generation: last)); session.stop()
        check(session.generation == nil && session.snapshot == nil)
        check(!session.replace(value, generation: last)); check(CarPlayNavigationCardState.resolve(session, generation: last) == nil)
        print("PASS \(count) assertions")
    }
}

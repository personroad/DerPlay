import Foundation

@main struct Smoke {
    static func main() {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { count += 1; precondition(condition(), "assertion \(count)") }
        typealias M = CarPlayPhoneMetadata
        var session = CarPlayPhoneSession()
        let unknown = M(displayName: nil, number: nil, status: nil)
        let call = M(displayName: "Test caller", number: "+1 555 0100", status: .incoming)
        let fake = UUID()
        check(!session.replace(call, generation: fake))
        let first = session.start()
        check(session.snapshot == nil)
        check(session.replace(unknown, generation: first))
        check(CarPlayPhoneCardState.resolve(session, generation: first) == nil)
        check(session.replace(call, generation: first))
        check(CarPlayPhoneCardState.resolve(session, generation: first)?.number == nil)
        check(CarPlayPhoneCardState.resolve(session, generation: first, showNumber: true)?.number == call.number)
        check(CarPlayPhoneCardState.resolve(session, generation: fake) == nil)
        for bad in ["", "   ", "a\0b", "a\nb", String(repeating: "a", count: 4097), String(repeating: "中", count: 1366)] {
            check(!session.replace(M(displayName: bad, number: nil, status: nil), generation: first))
            check(!session.replace(M(displayName: nil, number: bad, status: nil), generation: first))
            check(session.snapshot == call)
        }
        check(M(displayName: String(repeating: "a", count: 4096), number: nil, status: nil).isValid)
        for status in [M.Status.incoming, .outgoing, .connected, .held] {
            check(session.replace(M(displayName: nil, number: nil, status: status), generation: first))
            check(CarPlayPhoneCardState.resolve(session, generation: first)?.status == status)
        }
        check(session.replace(M(displayName: nil, number: "123", status: nil), generation: first))
        check(CarPlayPhoneCardState.resolve(session, generation: first) == nil)
        check(CarPlayPhoneCardState.resolve(session, generation: first, showNumber: true)?.number == "123")
        check(session.replace(M(displayName: "Caller", number: "123", status: .ended), generation: first))
        check(session.snapshot == nil)
        check(CarPlayPhoneCardState.resolve(session, generation: first) == nil)
        for _ in 0..<100 {
            let old = session.generation!
            let next = session.start()
            check(next != old)
            check(session.snapshot == nil)
            check(!session.replace(call, generation: old))
            check(session.replace(call, generation: next))
            check(!session.replace(nil, generation: old))
            check(session.snapshot == call)
            check(CarPlayPhoneCardState.resolve(session, generation: old) == nil)
            check(session.replace(nil, generation: next))
            check(CarPlayPhoneCardState.resolve(session, generation: next) == nil)
        }
        let last = session.generation!
        check(session.replace(call, generation: last))
        session.stop()
        check(session.generation == nil && session.snapshot == nil)
        check(!session.replace(call, generation: last))
        check(CarPlayPhoneCardState.resolve(session, generation: last) == nil)
        print("PASS \(count) assertions")
    }
}

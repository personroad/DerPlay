import Foundation
@main struct Smoke {
    static func main() {
        var n = 0
        func check(_ v: @autoclosure () -> Bool) { precondition(v(), "assertion \(n+1)"); n += 1 }
        var e = CarPlayMediaEvidence()
        let m = IAP2Message(id: 0x7000, parameters: [.init(id: 5, value: Data("private".utf8))])
        check(e.report() == nil)
        e.start(now: 100); let a = e.captureID!
        e.observe(m, now: 100); e.observe(m, now: 219.999)
        check(e.enabled); check(e.shapes.first?.count == 2)
        e.observe(m, now: 220); check(!e.enabled); check(e.shapes.first?.count == 2)
        check(e.report()?.contains("7000 count=2 fields=[0005:7]") == true)
        check(e.report()?.contains("private") == false); check(e.report()?.contains(a.uuidString) == false)
        e.start(now: 300); let b = e.captureID!; check(a != b); check(e.shapes.isEmpty)
        e.freeze(a); check(e.enabled); e.observe(m, now: 301); e.freeze(b); check(!e.enabled)
        e.observe(m, now: 302); check(e.shapes.first?.count == 1)
        check(e.report()?.contains("Not a verified metadata schema") == true)
        e.reset(); check(e.report() == nil); check(!e.enabled); check(e.captureID == nil)
        e.freeze(b); check(e.report() == nil)
        // Authentication, identification and session setup are never inventoried.
        e.start(now: 400)
        for id: UInt16 in [0xaa00, 0x1d00, 0x4300] {
            e.observe(.init(id: id, parameters: [.init(id: 0, value: Data("credential".utf8))]), now: 401)
        }
        check(e.shapes.isEmpty); check(e.report()?.contains("credential") == false)
        e.observe(m, now: 402); e.observe(m, now: 401)
        check(!e.enabled); check(e.shapes.first?.count == 1)
        e.start(now: 500)
        for id in 0..<129 { e.observe(.init(id: UInt16(0x7000 + id), parameters: []), now: 501) }
        check(e.shapes.count == 128); check(e.dropped == 1)
        e.observe(.init(id: 0x7000, parameters: Array(repeating: .init(id: 1, value: Data()), count: 65)), now: 502)
        check(e.dropped == 2)
        e.reset(); e.start(now: .nan); check(e.report() == nil)
        print("PASS \(n) assertions")
    }
}

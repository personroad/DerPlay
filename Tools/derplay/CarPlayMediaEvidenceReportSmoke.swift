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
        print("PASS \(n) assertions")
    }
}

import Foundation
struct Old { static let touchContacts = 2
    struct TouchContact { let slot: Int; let x: UInt16; let y: UInt16; let down: Bool }
    /// 6 bytes per slot: [slot, tip, xL, xH, yL, yH]. Slots without a contact report up.
    static func touchReport(_ contacts: [TouchContact]) -> Data {
        var report = Data(count: 6 * touchContacts)
        for slot in 0..<touchContacts {
            let offset = slot * 6
            report[offset] = UInt8(slot)
            guard let contact = contacts.first(where: { $0.slot == slot }) else { continue }
            report[offset + 1] = contact.down ? 1 : 0
            report[offset + 2] = UInt8(truncatingIfNeeded: contact.x); report[offset + 3] = UInt8(truncatingIfNeeded: contact.x >> 8)
            report[offset + 4] = UInt8(truncatingIfNeeded: contact.y); report[offset + 5] = UInt8(truncatingIfNeeded: contact.y >> 8)
        }
        return report
    }
}
struct New { static let touchContacts = 2
    struct TouchContact { let slot: Int; let x: UInt16; let y: UInt16; let down: Bool }
    /// 6 bytes per slot: [slot, tip, xL, xH, yL, yH]. Slots without a contact report up.
    static func touchReport(_ contacts: [TouchContact]) -> Data {
        var report = Data(count: 6 * touchContacts)
        for slot in 0..<touchContacts {
            report[slot * 6] = UInt8(slot)
        }
        // Reverse traversal preserves the original first-contact-wins rule.
        for contact in contacts.reversed() {
            guard (0..<touchContacts).contains(contact.slot) else { continue }
            let offset = contact.slot * 6
            report[offset + 1] = contact.down ? 1 : 0
            report[offset + 2] = UInt8(truncatingIfNeeded: contact.x); report[offset + 3] = UInt8(truncatingIfNeeded: contact.x >> 8)
            report[offset + 4] = UInt8(truncatingIfNeeded: contact.y); report[offset + 5] = UInt8(truncatingIfNeeded: contact.y >> 8)
        }
        return report
    }
}

let cases: [[Old.TouchContact]] = [[], [.init(slot:0,x:123,y:456,down:true)], [.init(slot:0,x:123,y:456,down:true),.init(slot:1,x:321,y:654,down:true)], [.init(slot:1,x:321,y:654,down:false)]]
let newer = cases.map { $0.map { New.TouchContact(slot:$0.slot,x:$0.x,y:$0.y,down:$0.down) } }
let n = 1000000
@inline(never) func oldRun() -> UInt64 { var sum: UInt64 = 0; for i in 0..<n { let d = Old.touchReport(cases[i & 3]); sum += UInt64(d[i % 12]) }; return sum }
@inline(never) func newRun() -> UInt64 { var sum: UInt64 = 0; for i in 0..<n { let d = New.touchReport(newer[i & 3]); sum += UInt64(d[i % 12]) }; return sum }
func measure(_ name: String, _ run: () -> UInt64) { let start = DispatchTime.now().uptimeNanoseconds; let sum = run(); let elapsed = DispatchTime.now().uptimeNanoseconds - start; print("\(name): \(Double(elapsed)/Double(n)) ns/report checksum=\(sum)") }
precondition(oldRun() == newRun())
for i in 0..<6 { if i % 2 == 0 { measure("old",oldRun); measure("new",newRun) } else { measure("new",newRun); measure("old",oldRun) } }

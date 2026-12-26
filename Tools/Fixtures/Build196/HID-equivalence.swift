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
var rng = SystemRandomNumberGenerator()
for _ in 0..<10000 {
 let c = (0..<Int.random(in: 0...20, using: &rng)).map { _ in Old.TouchContact(slot: Int.random(in: -2...7, using: &rng), x: UInt16.random(in: 0...65535, using: &rng), y: UInt16.random(in: 0...65535, using: &rng), down: Bool.random(using: &rng)) }
 precondition(Old.touchReport(c) == New.touchReport(c.map { New.TouchContact(slot: $0.slot, x: $0.x, y: $0.y, down: $0.down) }))
}
print("10000 byte-equivalence cases passed")

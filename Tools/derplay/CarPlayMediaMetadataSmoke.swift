import Foundation
@main struct Smoke {
    static func main() throws {
        var n = 0
        func check(_ condition: @autoclosure () -> Bool) { precondition(condition(), "assertion \(n+1)"); n += 1 }
        var session = CarPlayMediaMetadataSession()
        let a = session.start()
        let song = CarPlayMediaMetadata(title: "测试", artist: nil, album: nil, playback: .playing, artwork: nil)
        check(session.snapshot == nil); check(session.replace(song, generation: a)); check(session.snapshot == song)
        let bad = CarPlayMediaMetadata(title: "\0", artist: nil, album: nil, playback: nil, artwork: nil)
        check(!session.replace(bad, generation: a)); check(session.snapshot == song)
        let b = session.start(); check(a != b); check(session.snapshot == nil); check(!session.replace(song, generation: a))
        check(session.replace(song, generation: b)); check(session.replace(nil, generation: b)); check(session.snapshot == nil)
        session.stop(); check(!session.replace(song, generation: b)); check(session.generation == nil)
        for size in [0,1,4096,4097] {
            let value = CarPlayMediaMetadata(title: String(repeating: "a", count: size), artist: nil, album: nil, playback: nil, artwork: nil)
            check(value.isValid == (size > 0 && size <= 4096))
        }
        for size in [0,1,2_097_152,2_097_153] {
            let value = CarPlayMediaMetadata(title: nil, artist: nil, album: nil, playback: nil, artwork: Data(repeating: 0, count: size))
            check(value.isValid == (size > 0 && size <= 2_097_152))
        }
        var evidence = CarPlayMediaEvidence()
        // Synthetic identifiers solely for exercising shape collection; no protocol mapping.
        let message = IAP2Message(id: 0x7000, parameters: [.init(id: 5, value: Data("secret".utf8))])
        evidence.observe(message); check(evidence.shapes.isEmpty)
        evidence.start(); check(evidence.enabled)
        evidence.observe(try IAP2Message.parse(message.encoded())); check(evidence.shapes.count == 1)
        evidence.observe(.init(id: 0x7000, parameters: [.init(id: 5, value: Data("hidden".utf8))])); check(evidence.shapes[0].count == 2)
        check(evidence.shapes[0].fields == [.init(id: 5, length: 6)])
        for id: UInt16 in [0xaa00,0x1d03,0x4300] { evidence.observe(.init(id: id)); check(evidence.shapes.count == 1) }
        evidence.observe(.init(id: 0x7001, parameters: Array(repeating: .init(id: 0, value: Data()), count: 65))); check(evidence.dropped == 1)
        for i in 1...200 { evidence.observe(.init(id: UInt16(0x7000+i))); check(evidence.shapes.count == min(128,i+1)) }
        check(evidence.dropped == 74); evidence.observe(message); check(evidence.shapes[0].count == 3)
        evidence.reset(); check(!evidence.enabled); check(evidence.shapes.isEmpty); check(evidence.dropped == 0)
        print("PASS \(n) assertions")
    }
}

import Foundation
@main struct Smoke {
    static func main() {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { precondition(condition(), "assertion \(count+1)"); count += 1 }
        var session = CarPlayMediaMetadataSession()
        let a = session.start()
        check(CarPlayMusicCardState.resolve(session, generation: a) == nil)
        for mask in 0..<32 {
            let value = CarPlayMediaMetadata(title: mask & 1 != 0 ? "Song" : nil, artist: mask & 2 != 0 ? "Artist" : nil, album: mask & 4 != 0 ? "Album" : nil, playback: mask & 8 != 0 ? .paused : nil, artwork: mask & 16 != 0 ? Data([1]) : nil)
            check(session.replace(value, generation: a))
            let card = CarPlayMusicCardState.resolve(session, generation: a)
            check((card == nil) == (mask == 0))
            if let card { check(card.title == value.title); check(card.artist == value.artist); check(card.album == value.album); check(card.playback == value.playback); check(card.artwork == value.artwork) }
            check(CarPlayMusicCardState.resolve(session, generation: UUID()) == nil)
        }
        let b = session.start()
        check(CarPlayMusicCardState.resolve(session, generation: a) == nil)
        check(CarPlayMusicCardState.resolve(session, generation: b) == nil)
        session.stop(); check(CarPlayMusicCardState.resolve(session, generation: b) == nil)
        for w in [Int.min, -1, 0, 1, 2048, 4096, 4097, Int.max] {
            for h in [Int.min, -1, 0, 1, 2048, 4096, 4097, Int.max] {
                let expected = w > 0 && h > 0 && w <= 4096 && h <= 4096 && w*h <= 8_388_608
                check(CarPlayMusicCardState.acceptsArtworkDimensions(width: w, height: h) == expected)
            }
        }
        print("PASS \(count) assertions")
    }
}

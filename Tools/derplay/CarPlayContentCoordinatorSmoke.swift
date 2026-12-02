import Foundation
@main struct Smoke {
    static func main() {
        typealias C = CarPlayContentCoordinator
        typealias G = CarPlayGeometrySession
        typealias P = G.PaneItem
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { count += 1; precondition(condition(), "assertion \(count)") }
        let rect = G.G.Rect(x: 0, y: 0, width: 800, height: 400)
        func item(_ content: P.Content, _ source: P.Source, _ renderer: P.Renderer, _ z: Int, _ touch: P.Layer.Touch = .passthrough) -> P {
            .init(content: content, source: source, renderer: renderer, role: .auxiliary, region: rect, layer: .init(z: z, touch: touch))
        }
        let items = [item(.music,.phoneMetadata,.receiver,3),item(.phone,.phoneMetadata,.receiver,4),item(.navigationGuidance,.phoneMetadata,.receiver,2),item(.batteryBMS,.vehicle,.receiver,1),item(.carPlayMain,.phoneMainVideo,.phone,0,.receive),item(.navigationMap,.phoneNavigationVideo,.phone,5)]
        let song = CarPlayMediaMetadata(title: "Track", artist: nil, album: nil, playback: nil, artwork: nil)
        let call = CarPlayPhoneMetadata(displayName: "Caller", number: "123", status: .incoming)
        let nav = CarPlayNavigationMetadata(maneuver: .left, distanceMeters: 20, roadName: nil, arrivalTime: nil)
        var c = C()
        for mask in 0..<32 {
            let token = c.start(display: rect, panes: .init(items: items))
            check(c.visiblePanes(generation: token).isEmpty)
            check(c.replaceSurfaceReadiness(main: mask & 1 != 0, battery: mask & 2 != 0, generation: token, revision: 0))
            check(c.replaceMusic(mask & 4 != 0 ? song : nil, generation: token, revision: 0))
            check(c.replacePhone(mask & 8 != 0 ? call : nil, generation: token, revision: 0))
            check(c.replaceNavigation(mask & 16 != 0 ? nav : nil, generation: token, revision: 0))
            let expected: [P.Content] = [(1,P.Content.carPlayMain),(2,.batteryBMS),(16,.navigationGuidance),(4,.music),(8,.phone)].filter { mask & $0.0 != 0 }.map { $0.1 }
            check(c.visiblePanes(generation: token).map { $0.entry.content } == expected)
            for pane in c.visiblePanes(generation: token) { if case let .phone(state) = pane.payload { check(state.number == nil) } }
            check(!c.replaceMusic(song, generation: token, revision: 0))
            check(c.replaceMusic(nil, generation: token, revision: 1))
            check(!c.visiblePanes(generation: token).contains { $0.entry.content == .music })
            let next = c.start(display: rect, panes: .init(items: items))
            check(!c.replaceMusic(song, generation: token, revision: 99))
            check(!c.replacePhone(call, generation: token, revision: 99))
            check(!c.replaceNavigation(nav, generation: token, revision: 99))
            check(!c.replaceSurfaceReadiness(main: true,battery: true,generation: token,revision: 99))
            check(c.visiblePanes(generation: next).isEmpty)
            c.stop(); check(c.visiblePanes(generation: next).isEmpty)
        }
        let token = c.start(display: rect, panes: .init(items: [item(.music,.phoneMetadata,.receiver,0,.block)]))
        check(c.replaceMusic(song,generation: token,revision: 1)); check(c.visiblePanes(generation: token).isEmpty)
        let absent = c.start(display: rect, panes: nil)
        check(c.replaceMusic(song,generation: absent,revision: 0)); check(c.visiblePanes(generation: absent).isEmpty)
        let invalid = c.start(display: rect, panes: .init(items: [items[0],items[0]]))
        check(c.replaceMusic(song,generation: invalid,revision: 0)); check(c.visiblePanes(generation: invalid).isEmpty)
        let live = c.start(display: rect, panes: .init(items: items))
        check(c.replacePhone(call,generation: live,revision: 2))
        check(!c.replacePhone(nil,generation: live,revision: 1))
        check(c.replacePhone(.init(displayName: nil,number: nil,status: .ended),generation: live,revision: 3))
        check(c.visiblePanes(generation: live).isEmpty)
        check(c.replaceNavigation(nav,generation: live,revision: 2))
        check(!c.replaceNavigation(.init(maneuver: nil,distanceMeters: -1,roadName: nil,arrivalTime: nil),generation: live,revision: 3))
        check(c.visiblePanes(generation: live).count == 1)
        check(c.replaceNavigation(nil,generation: live,revision: 3))
        check(c.visiblePanes(generation: live).isEmpty)
        check(c.replaceSurfaceReadiness(main: true,battery: true,generation: live,revision: 5))
        check(!c.replaceSurfaceReadiness(main: false,battery: false,generation: live,revision: 4))
        check(c.visiblePanes(generation: live).count == 2)
        check(c.replaceSurfaceReadiness(main: false,battery: false,generation: live,revision: 6))
        check(c.visiblePanes(generation: live).isEmpty)
        print("PASS \(count) assertions")
    }
}

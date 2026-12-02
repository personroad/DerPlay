import Foundation
@main struct Smoke {
    static func main() {
        typealias C = CarPlayContentCoordinator
        typealias G = CarPlayGeometrySession
        typealias P = G.PaneItem
        typealias M = CarPlayCardMountPlan
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { count += 1; precondition(condition(), "assertion \(count)") }
        let canvas = G.G.Rect(x: 0,y: 0,width: 900,height: 600)
        let region = G.G.Rect(x: 30,y: 60,width: 300,height: 150)
        func item(_ content: P.Content, _ source: P.Source, _ renderer: P.Renderer, _ z: Int, _ touch: P.Layer.Touch = .passthrough) -> P {
            .init(content: content, source: source, renderer: renderer, role: .auxiliary, region: region, layer: .init(z: z,touch: touch))
        }
        let song = CarPlayMediaMetadata(title: "Track",artist: nil,album: nil,playback: nil,artwork: nil)
        let phone = CarPlayPhoneMetadata(displayName: "Caller",number: "123",status: .incoming)
        let nav = CarPlayNavigationMetadata(maneuver: .left,distanceMeters: 20,roadName: nil,arrivalTime: nil)
        var c = C()
        for z in -5...5 {
            let panes = G.PanePreferences(items: [item(.music,.phoneMetadata,.receiver,10),item(.phone,.phoneMetadata,.receiver,8),item(.navigationGuidance,.phoneMetadata,.receiver,0),item(.carPlayMain,.phoneMainVideo,.phone,z == 0 ? 1 : z,.receive)])
            let token = c.start(display: canvas,panes: panes)
            check(M.make(c,generation: token,width: 300,height: 200,scale: 3).isEmpty)
            check(c.replaceMusic(song,generation: token,revision: 0)); check(c.replacePhone(phone,generation: token,revision: 0)); check(c.replaceNavigation(nav,generation: token,revision: 0))
            for scale in [1.0,2.0,3.0,4.0] {
                let p = M.make(c,generation: token,width: 900/scale,height: 600/scale,scale: scale)
                let expected: [P.Content] = z < 0 ? [.navigationGuidance,.phone,.music] : [.phone,.music]
                check(p.map { $0.pane.entry.content } == expected)
                for entry in p {
                    check(entry.x == 30/scale); check(entry.y == 60/scale); check(entry.width == 300/scale); check(entry.height == 150/scale)
                    if case let .phone(state) = entry.pane.payload { check(state.number == nil) }
                }
                check(M.make(c,generation: token,width: 900/scale+1,height: 600/scale,scale: scale).isEmpty)
                check(M.make(c,generation: UUID(),width: 900/scale,height: 600/scale,scale: scale).isEmpty)
            }
            for invalid in [0.0,-1,.infinity,.nan,Double.leastNonzeroMagnitude,Double.greatestFiniteMagnitude] {
                check(M.make(c,generation: token,width: 300,height: 200,scale: invalid).isEmpty)
                check(M.make(c,generation: token,width: invalid,height: 200,scale: 3).isEmpty)
            }
            check(c.replaceMusic(nil,generation: token,revision: 1))
            check(!M.make(c,generation: token,width: 300,height: 200,scale: 3).contains { $0.pane.entry.content == .music })
            c.stop(); check(M.make(c,generation: token,width: 300,height: 200,scale: 3).isEmpty)
        }
        let token = c.start(display: canvas,panes: .init(items: [item(.music,.phoneMetadata,.receiver,1),item(.navigationMap,.phoneNavigationVideo,.phone,2)]))
        check(c.replaceMusic(song,generation: token,revision: 0)); check(M.make(c,generation: token,width: 300,height: 200,scale: 3).isEmpty)
        let blocked = c.start(display: canvas,panes: .init(items: [item(.music,.phoneMetadata,.receiver,1,.block)]))
        check(c.replaceMusic(song,generation: blocked,revision: 0)); check(M.make(c,generation: blocked,width: 300,height: 200,scale: 3).isEmpty)
        print("PASS \(count) assertions")
    }
}

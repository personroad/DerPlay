import Foundation
@main struct Smoke {
    static func main() throws {
        typealias G = CarPlayDisplayGeometry
        typealias R = G.Rect
        var count = 0
        func check(_ condition: Bool) { precondition(condition, "assertion \(count + 1)"); count += 1 }
        let d = R(x: 0,y: 0,width: 1920,height: 720)
        let v = R(x: 320,y: 0,width: 1600,height: 720)
        let s = R(x: 350,y: 20,width: 1540,height: 680)
        let observed = G.Geometry(display: .init(region:d,origin:.measured),viewArea:.init(region:v,origin:.negotiated),safeArea:.init(region:s,origin:.negotiated))
        check(observed.valid)
        check(G.Geometry().valid)
        check(!G.Geometry(viewArea: observed.viewArea).valid)
        check(!G.Geometry(display: observed.display,safeArea: observed.safeArea).valid)
        check(!G.Geometry(display: observed.display,viewArea: observed.viewArea,safeArea: observed.display).valid)
        check(G.Policy().resolve(observed) == observed)
        check(G.Policy(viewArea:d).resolve(observed)?.viewArea?.origin == .configured)
        check(G.Policy(viewArea:R(x:0,y:0,width:100,height:100)).resolve(observed) == nil)
        check(G.Policy().resolve(.init()) == .init())
        let decoded = try JSONDecoder().decode(G.Geometry.self, from: JSONEncoder().encode(observed))
        check(decoded == observed)
        let legacy = ModeRegionGeometry.Definitions(protocolPolicy:.init(canvas:d,safe:s,operation:v))
        let review = G.LegacyReview(original:legacy)
        let restored = try JSONDecoder().decode(G.LegacyReview.self, from:JSONEncoder().encode(review))
        check(restored.original == legacy)
        for layout in [G.Layout.localLeft,.localRight,.localTop,.localBottom] {
            let p = G.Composition.plan(display:d,layout:layout,localPixels:200)!
            let l = p.local!
            check(d.contains(p.carPlay)); check(d.contains(l))
            check(p.carPlay.width*p.carPlay.height+l.width*l.height == d.width*d.height)
            check(p.destination(x:l.x,y:l.y) == .local)
            check(p.destination(x:p.carPlay.x,y:p.carPlay.y) == .carPlay)
            check(p.carPlayPoint(x:l.x,y:l.y) == nil)
            let point = p.carPlayPoint(x:p.carPlay.x,y:p.carPlay.y)!
            check(point.0 == 0 && point.1 == 0)
            check(p.destination(x:1920,y:0) == .outside)
            check(p.destination(x:-1,y:0) == .outside)
            check(G.Composition.plan(display:d,layout:layout,localPixels:0) == nil)
            check(G.Composition.plan(display:d,layout:layout,localPixels:1920) == nil)
        }
        check(G.Composition.plan(display:d,layout:.full)?.carPlay == d)
        check(G.Composition.plan(display:d,layout:.full,localPixels:1) == nil)
        print("PASS \(count) assertions")
    }
}

import Foundation

@main struct LocalPhoneGeometrySmoke {
    static func main() throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) {
            precondition(condition(), reason)
            count += 1
        }
        typealias E = LocalPhoneGeometryEvidence
        typealias S = E.ScreenSignature
        let sig = S(logicalShortSide: 402, logicalLongSide: 874, nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "fixture-os")
        let e = E(signature: sig, width: 780, height: 360, containerWidth: 874, containerHeight: 402)
        check(e.ratio(for: sig)?.width == 13 && e.ratio(for: sig)?.height == 6, "actual safe area, not physical screen")
        check(e.canvasRatio(for: sig)?.width == 437 && e.canvasRatio(for: sig)?.height == 201, "full canvas ratio comes from screen signature")
        check(e.canvasRatio(for: sig)?.width != e.ratio(for: sig)?.width, "canvas and safe content ratios stay independent")
        let encoded = try JSONEncoder().encode(e)
        let decoded = try JSONDecoder().decode(E.self, from: encoded)
        check(decoded == e, "cache round trip")
        check(decoded.ratio(for: sig)?.width == 13, "restored valid evidence")
        let other = S(logicalShortSide: 402, logicalLongSide: 874, nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3, systemVersion: "changed-os")
        check(e.ratio(for: other) == nil, "OS changes invalidate cache")
        let zoom = S(logicalShortSide: 360, logicalLongSide: 780, nativeShortSide: 1206, nativeLongSide: 2622, scale: 3, nativeScale: 3.35, systemVersion: "fixture-os")
        check(e.ratio(for: zoom) == nil, "display geometry changes invalidate cache")
        let wrong = E(signature: sig, width: 780, height: 360, containerWidth: 800, containerHeight: 402)
        check(wrong.ratio(for: sig) == nil, "partial window must not count as fullscreen")
        for (w,h,cw,ch) in [(0.0,360.0,874.0,402.0),(.nan,360,874,402),(780,.infinity,874,402),(900,360,874,402),(780,403,874,402),(360,780,402,874),(360,360,874,402),(0.003,0.001,874,402),(16385,360,16385,402)] {
            check(E.ratio(width:w,height:h,containerWidth:cw,containerHeight:ch) == nil, "reject invalid/portrait geometry")
        }
        let tiers: [DisplayGeometry.Size] = [.init(width:800,height:480),.init(width:1280,height:720),.init(width:1920,height:1080)]
        for (w,h) in [(780.0,360.0),(780.25,360.0),(779.37,359.13),(800,400),(600,400),(873.97,401.13)] {
            guard let r = E.ratio(width:w,height:h,containerWidth:874,containerHeight:402) else { fatalError("missing valid ratio") }
            check(r.width <= 16384 && r.height <= 16384 && abs(Double(r.width)/Double(r.height)-w/h)<0.001, "bounded ratio precision")
            guard let fit = DisplayGeometry.fitPreservingRatio(ratioWidth:r.width,ratioHeight:r.height,landscapeBounds:tiers) else { fatalError("valid safe ratio must fit") }
            check(fit.size.width % 2 == 0 && fit.size.height % 2 == 0 && fit.size.height >= 320 && fit.size.width <= 1920 && fit.size.height <= 1080, "encoder limits preserved")
        }
        let extreme = E.ratio(width:874,height:1,containerWidth:874,containerHeight:402)!
        check(DisplayGeometry.fitPreservingRatio(ratioWidth:extreme.width,ratioHeight:extreme.height,landscapeBounds:tiers) == nil, "unusable evidence does not fit; caller falls back")
        print("R241 local geometry smoke: \(count)/\(count) PASS")
    }
}

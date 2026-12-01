import Foundation
import CoreGraphics

@main struct FullscreenSafeAreaGeometrySmoke {
    static func main() {
        typealias G = FullscreenSafeAreaGeometry
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) {
            precondition(condition(), reason)
        }

        let portraitBounds = CGRect(x: 0, y: 0, width: 402, height: 874)
        let portrait = G.plan(bounds: portraitBounds,
            safeAreaInsets: .init(top: 62, left: 0, bottom: 34, right: 0), orientation: .portrait)!
        check(portrait.edge == .top, "portrait cutout edge")
        check(portrait.contentRect == CGRect(x: 0, y: 62, width: 402, height: 812), "portrait avoids top cutout only")
        check(portrait.contentRect.maxY == portraitBounds.maxY, "home-indicator area remains visible")

        let landscapeBounds = CGRect(x: 0, y: 0, width: 874, height: 402)
        let leftNotch = G.plan(bounds: landscapeBounds,
            safeAreaInsets: .init(top: 0, left: 59, bottom: 21, right: 21), orientation: .landscape)!
        check(leftNotch.edge == .left && leftNotch.confidence == .directionalInset, "left cutout inferred from asymmetric insets")
        check(leftNotch.contentRect == CGRect(x: 59, y: 0, width: 815, height: 402), "left notch only; opposite side and bottom stay visible")

        let rightNotch = G.plan(bounds: landscapeBounds,
            safeAreaInsets: .init(top: 0, left: 21, bottom: 21, right: 59), orientation: .landscape)!
        check(rightNotch.edge == .right, "right cutout inferred after orientation changes")
        check(rightNotch.contentRect == CGRect(x: 0, y: 0, width: 815, height: 402), "right notch only; left side remains visible")

        let symmetric = G.plan(bounds: landscapeBounds,
            safeAreaInsets: .init(top: 0, left: 59, bottom: 21, right: 59), orientation: .landscape)!
        check(symmetric.edge == .bothSides && symmetric.confidence == .conservativeSymmetricInsets,
              "symmetric system insets remain conservative")
        check(symmetric.contentRect == CGRect(x: 59, y: 0, width: 756, height: 402),
              "ambiguous symmetric cutout does not guess the notch side")
        check(symmetric.contentRect.maxY == landscapeBounds.maxY, "landscape home-indicator band remains visible")

        let noCutout = G.plan(bounds: portraitBounds,
            safeAreaInsets: .init(top: 20, left: 0, bottom: 34, right: 0), orientation: .portrait)!
        check(noCutout.edge == .none && noCutout.contentRect == portraitBounds, "notchless device uses full canvas")
        let noLandscapeCutout = G.plan(bounds: landscapeBounds,
            safeAreaInsets: .init(top: 0, left: 0, bottom: 21, right: 0), orientation: .landscape)!
        check(noLandscapeCutout.edge == .none && noLandscapeCutout.contentRect == landscapeBounds,
              "landscape without side cutout uses full canvas")

        check(G.plan(bounds: .zero, safeAreaInsets: .zero, orientation: .portrait) == nil, "zero canvas rejected")
        check(G.plan(bounds: portraitBounds, safeAreaInsets: .init(top: -1, left: 0, bottom: 0, right: 0), orientation: .portrait) == nil,
              "negative insets rejected")
        check(G.plan(bounds: portraitBounds, safeAreaInsets: .init(top: .nan, left: 0, bottom: 0, right: 0), orientation: .portrait) == nil,
              "non-finite insets rejected")
        check(G.plan(bounds: landscapeBounds, safeAreaInsets: .init(top: 0, left: 500, bottom: 0, right: 500), orientation: .landscape) == nil,
              "insets consuming the full width rejected")

        let wideVideo = CGSize(width: 1920, height: 1080)
        let fit = G.aspectFitRect(videoSize: wideVideo, in: CGRect(x: 0, y: 0, width: 800, height: 600))!
        check(abs(fit.width - 800) < 0.001 && abs(fit.height - 450) < 0.001 && abs(fit.minY - 75) < 0.001,
              "centered aspect-fit matches video renderer")
        let centerTouch = G.normalizedTouch(CGPoint(x: 400, y: 300), videoSize: wideVideo,
                                             in: CGRect(x: 0, y: 0, width: 800, height: 600))!
        check(abs(centerTouch.x - 0.5) < 0.001 && abs(centerTouch.y - 0.5) < 0.001,
              "center touch maps to center of video")
        let topLetterboxTouch = G.normalizedTouch(CGPoint(x: 400, y: 0), videoSize: wideVideo,
                                                  in: CGRect(x: 0, y: 0, width: 800, height: 600))!
        check(topLetterboxTouch.y == 0, "letterbox touch preserves legacy edge clamping")

        let contentViewport = CGRect(x: 59, y: 0, width: 815, height: 402)
        let contentTouch = G.normalizedTouch(CGPoint(x: contentViewport.width / 2, y: contentViewport.height / 2),
            videoSize: wideVideo, in: CGRect(origin: .zero, size: contentViewport.size))!
        check(abs(contentTouch.x - 0.5) < 0.001 && abs(contentTouch.y - 0.5) < 0.001,
              "touch mapping follows the actual safe-area-sized surface")
        let ratioWidth = Int(contentViewport.width.rounded()), ratioHeight = Int(contentViewport.height.rounded())
        let fitted = DisplayGeometry.fitPreservingRatio(ratioWidth: ratioWidth, ratioHeight: ratioHeight,
            landscapeBounds: [.init(width: 800, height: 480), .init(width: 1280, height: 720), .init(width: 1920, height: 1080)])
        check(fitted != nil && fitted!.size.width % 2 == 0 && fitted!.size.height % 2 == 0,
              "safe-area ratio fits existing encoder planner")

        print("R253 fullscreen geometry smoke: 21/21 PASS")
    }
}

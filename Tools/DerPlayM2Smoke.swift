import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct DerPlayM2Smoke {
    static var count = 0
    static func check(_ ok: @autoclosure () -> Bool, _ label: String) {
        guard ok() else { fatalError(label) }; count += 1
    }
    static func main() throws {
        let suite = "DerPlayM2Smoke-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for width in [100.0, 375.0, 844.0, 1024.0] { for height in [100.0, 390.0, 844.0] {
            for fx in [-1.0, -0.25, 0, 0.125, 1] { for fy in [-1.0, -0.25, 0, 0.125, 1] {
                let d = DerPlayLocalDragDelta(translationX: fx * width, translationY: fy * height, width: width, height: height)
                check(d?.x == Int(fx * 1000) && d?.y == Int(fy * 1000), "normalized drag")
            } }
        } }
        for width in [100.0, 375.0, 844.0] { for height in [100.0, 390.0, 844.0] {
            for fx in [-5.0, -1.1, -1, 0, 1, 1.1, 5] { for fy in [-5.0, -1.1, -1, 0, 1, 1.1, 5] {
                let d = DerPlayLocalDragDelta(translationX: fx * width, translationY: fy * height,
                    width: width, height: height, clampingToCanvas: true)
                check(d?.x == Int(min(1, max(-1, fx)) * 1000) && d?.y == Int(min(1, max(-1, fy)) * 1000), "drag beyond canvas stays bounded")
            } }
        } }
        for invalid in [Double.nan, .infinity, -.infinity] {
            check(DerPlayLocalDragDelta(translationX: invalid, translationY: 0, width: 100, height: 100,
                clampingToCanvas: true) == nil, "nonfinite clamped drag rejected")
        }
        for invalid in [Double.nan, .infinity, -.infinity, 0, -1] {
            check(DerPlayLocalDragDelta(translationX: 1, translationY: 1, width: invalid, height: 200) == nil, "bad drag width")
            check(DerPlayLocalDragDelta(translationX: 1, translationY: 1, width: 200, height: invalid) == nil, "bad drag height")
        }
        for invalid in [Double.nan, .infinity, -.infinity, 101, -101] {
            check(DerPlayLocalDragDelta(translationX: invalid, translationY: 0, width: 100, height: 100) == nil, "bad drag x")
            check(DerPlayLocalDragDelta(translationX: 0, translationY: invalid, width: 100, height: 100) == nil, "bad drag y")
        }
        for mask in 0..<256 {
            let fields = (0..<8).reversed().filter { mask & (1 << $0) != 0 }
            let expected = fields.isEmpty ? [0, 1, 5] : Array(fields.prefix(6))
            check(DerPlayBatterySummaryLayout.fields(configured: fields + fields, fallback: [0, 1, 5],
                charge: 0, chargeOnly: false) == expected, "BMS unique configured fields in order")
            check(DerPlayBatterySummaryLayout.fields(configured: fields, fallback: [0, 1, 5],
                charge: 0, chargeOnly: true) == [0], "charge-only BMS even when charge not configured")
        }
        for bad in [CGRect.null, .infinite, CGRect(x: 0, y: 0, width: -100, height: 100),
                    CGRect(x: 0, y: 0, width: 100, height: -100), CGRect(x: 0, y: 0, width: 0, height: 100)] {
            for width in [1, 320, 16384] {
                for height in [1, 240, 16384] {
                    check(DerPlayDisplayPreviewGeometry(canvasWidth: width, canvasHeight: height, bounds: bad) == nil,
                          "invalid preview rectangle rejected")
                }
            }
        }
        for invalid in [Int.min, -1, 0, 16385, Int.max] {
            let bounds = CGRect(x: 0, y: 0, width: 320, height: 200)
            check(DerPlayDisplayPreviewGeometry(canvasWidth: invalid, canvasHeight: 240, bounds: bounds) == nil, "invalid canvas width")
            check(DerPlayDisplayPreviewGeometry(canvasWidth: 320, canvasHeight: invalid, bounds: bounds) == nil, "invalid canvas height")
        }
        let initial = DerPlayLocalLayoutProfile.load(defaults: defaults)
        check(initial == .defaultProfile, "new installs preserve old fullscreen")
        check(initial.layout(width: 844, height: 390) == nil, "disabled")
        var profile = initial; profile.enabled = true
        for placement in DerPlayLocalLayoutProfile.Placement.allCases {
            profile.placement = placement
            for percent in 60...80 {
                profile.carPlayPercent = percent
                check(profile.save(defaults: defaults), "valid save")
                check(DerPlayLocalLayoutProfile.load(defaults: defaults) == profile, "roundtrip")
                for (w,h) in [(844,390),(390,844),(1024,768),(768,1024),(1440,900)] {
                    let (side, reversed) = profile.divider(width: w, height: h)
                    let split = (side ? w : h) * percent / 100
                    let expected = side ? (split >= 160 && h >= 100 && w-split >= 96 && h >= 64) : (w >= 160 && split >= 100 && w >= 96 && h-split >= 64)
                    let layout = profile.layout(width:w,height:h)
                    check((layout != nil) == expected, "size gate")
                    guard let layout else { continue }
                    let car = layout.regions[0], battery = layout.regions[1]
                    check(car.role == .carPlay && battery.role == .battery, "role")
                    check(car.id == "carPlay" && battery.id == "battery", "stable identity")
                    check(car.width*car.height + battery.width*battery.height == w*h, "cover usable canvas exactly")
                    check(side ? (reversed ? battery.x + battery.width == car.x : car.x + car.width == battery.x) && car.height == battery.height : (reversed ? battery.y + battery.height == car.y : car.y + car.height == battery.y) && car.width == battery.width, "adjacent")
                    check(side ? car.width == split : car.height == split, "correct split")
                    let decoded = try JSONDecoder().decode(DerPlayDisplayLayout.self, from: JSONEncoder().encode(layout))
                    check(decoded == layout, "model validated roundtrip")
                }
            }
        }
        for placement in DerPlayLocalLayoutProfile.Placement.allCases {
            profile.placement = placement
            for (w,h) in [(844,390),(390,844)] {
                let reversed = placement == .left || placement == .top
                profile.setDividerPosition(fraction: reversed ? 0.28 : 0.72, width:w,height:h)
                check(profile.carPlayPercent == 72, "divider direction")
                profile.setDividerPosition(fraction: .nan, width:w,height:h)
                check(profile.carPlayPercent == 72, "nonfinite divider")
            }
        }
        let priorJSON = Data("{\"enabled\":true,\"placement\":\"right\",\"carPlayPercent\":70}".utf8)
        let prior = try JSONDecoder().decode(DerPlayLocalLayoutProfile.self, from: priorJSON)
        check(prior.placement == .right && prior.carPlayPercent == 70, "M2-A persisted profile compatible")
        profile.placement = .automatic
        check(profile.resolvedPlacement(width: 844,height:390) == .right, "landscape")
        check(profile.resolvedPlacement(width:390,height:844) == .bottom, "portrait")
        for (w,h) in [(0,100),(-1,400),(Int.max,Int.max),(100,100),(16385,844)] {
            check(profile.layout(width:w,height:h) == nil, "bad/small size falls back")
        }
        for (input,expected) in [(-Double.greatestFiniteMagnitude,60),(0.6,60),(0.714,71),(0.718,72),(0.8,80),(Double.greatestFiniteMagnitude,80)] {
            profile.setSplit(fraction: input); check(profile.carPlayPercent == expected, "drag clamp and quantize")
        }
        for invalid in [Double.nan, .infinity, -.infinity] {
            let old = profile; profile.setSplit(fraction:invalid); check(profile == old, "nonfinite drag")
        }
        let old = DerPlayLocalLayoutProfile.load(defaults:defaults)
        for invalid in [59,81,Int.max,Int.min] {
            profile.carPlayPercent = invalid
            check(!profile.save(defaults:defaults), "reject invalid save")
            check(DerPlayLocalLayoutProfile.load(defaults:defaults) == old, "do not overwrite")
            check(profile.layout(width:844,height:390) == nil, "reject invalid geometry")
        }
        for bad in ["{}", "not json", "{\"enabled\":true,\"placement\":\"invalid\",\"carPlayPercent\":70}", "{\"enabled\":true,\"placement\":\"right\",\"carPlayPercent\":100}"] {
            defaults.set(Data(bad.utf8),forKey:DerPlayLocalLayoutProfile.preferenceKey)
            check(DerPlayLocalLayoutProfile.load(defaults:defaults) == .defaultProfile, "corrupt preference safely falls back")
        }
        defaults.set([12,16,8,0], forKey: "carPlayViewArea.46")
        check(DerPlayLocalLayoutProfile.defaultProfile.save(defaults:defaults), "reset")
        check(DisplayViewArea.load(output:46,defaults:defaults) == DisplayViewArea(left:12,right:16,top:8,bottom:0), "preserve instrument margins")
        for preset in DerPlayLocalLayoutProfile.Preset.allCases {
            let value = preset.profile
            check(value.isValid, "valid preset")
            check(value.save(defaults: defaults), "preset saved")
            check(DerPlayLocalLayoutProfile.load(defaults: defaults) == value, "preset roundtrip")
        }
        check(DerPlayLocalLayoutProfile.Preset.fullscreen.profile == .defaultProfile, "fullscreen preset keeps defaults")
        check(DerPlayLocalLayoutProfile.Preset.navigation.profile.carPlayPercent == 80, "navigation preset")
        check(DerPlayLocalLayoutProfile.Preset.battery.profile.carPlayPercent == 60, "battery preset")
        let zoomFrom = CGRect(x: 12, y: 24, width: 320, height: 180)
        let zoomTo = CGRect(x: 0, y: 0, width: 844, height: 390)
        check(DerPlayFullscreenZoomPlan(from: zoomFrom, to: zoomTo, duration: 0.34) != nil, "valid fullscreen zoom plan")
        check(DerPlayFullscreenZoomPlan(from: .zero, to: zoomTo, duration: 0.34) == nil, "reject zero source frame")
        check(DerPlayFullscreenZoomPlan(from: zoomFrom, to: .zero, duration: 0.34) == nil, "reject zero destination frame")
        check(DerPlayFullscreenZoomPlan(from: zoomFrom, to: zoomTo, duration: .nan) == nil, "reject nonfinite duration")
        check(DerPlayFullscreenZoomPlan(from: zoomFrom, to: zoomTo, duration: 2) == nil, "reject excessive duration")
        let hostBounds = CGRect(x: 0, y: 0, width: 844, height: 390)
        for invalid in [CGRect.null, CGRect.infinite, CGRect(x: 0, y: 0, width: -1, height: 10),
                        CGRect(x: 0, y: 0, width: 10, height: -1), CGRect(x: 0, y: 0, width: 16385, height: 10),
                        CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)] {
            check(DerPlayFullscreenZoomPlan(from: invalid, to: zoomTo, duration: 0.34) == nil, "invalid zoom source")
            check(DerPlayFullscreenZoomPlan(from: zoomFrom, to: invalid, duration: 0.34) == nil, "invalid zoom destination")
            check(DerPlayFullscreenZoomTransform(sourceFrame: zoomFrom, destinationFrame: zoomTo, hostBounds: invalid) == nil, "invalid zoom host bounds")
        }
        let zoomIn = DerPlayFullscreenZoomTransform(sourceFrame: zoomTo, destinationFrame: zoomFrom, hostBounds: hostBounds)
        check(zoomIn != nil, "valid zoom-in transform")
        if let zoomIn {
            check(abs(zoomIn.center.x + (zoomTo.midX - hostBounds.midX) * zoomIn.scaleX - zoomFrom.midX) < 0.001, "zoom-in horizontal mapping")
            check(abs(zoomIn.center.y + (zoomTo.midY - hostBounds.midY) * zoomIn.scaleY - zoomFrom.midY) < 0.001, "zoom-in vertical mapping")
        }
        let zoomOut = DerPlayFullscreenZoomTransform(sourceFrame: zoomFrom, destinationFrame: zoomTo, hostBounds: hostBounds)
        check(zoomOut != nil, "valid zoom-out transform")
        if let zoomOut {
            check(abs(zoomOut.center.x + (zoomFrom.midX - hostBounds.midX) * zoomOut.scaleX - zoomTo.midX) < 0.001, "zoom-out horizontal mapping")
            check(abs(zoomOut.center.y + (zoomFrom.midY - hostBounds.midY) * zoomOut.scaleY - zoomTo.midY) < 0.001, "zoom-out vertical mapping")
        }
        check(DerPlayFullscreenZoomTransform(sourceFrame: zoomFrom, destinationFrame: zoomTo,
            hostBounds: .zero) == nil, "reject invalid zoom host")
        let persisted = DerPlayLocalLayoutProfile.defaultProfile
        check(persisted.save(defaults: defaults), "draft initial fixture")
        var draft = DerPlayLocalLayoutDraft(profile: persisted)
        check(!draft.hasUnsavedChanges && !draft.showsSaved, "initial editor state")
        draft.profile = DerPlayLocalLayoutProfile.Preset.balanced.profile
        check(draft.hasUnsavedChanges && !draft.showsSaved, "draft stays unsaved")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == persisted, "no implicit write")
        check(draft.save(defaults: defaults), "explicit editor save")
        check(!draft.hasUnsavedChanges && draft.showsSaved, "saved state")
        var history = DerPlayLocalLayoutDraft(profile: .defaultProfile)
        let historyOriginal = history.profile
        check(!history.undo() && !history.redo(), "empty history")
        history.profile = .defaultProfile
        check(!history.canUndo, "no-op edit")
        history.profile = DerPlayLocalLayoutProfile.Preset.balanced.profile
        let firstEdit = history.profile
        history.profile.carPlayPercent = 75
        let secondEdit = history.profile
        check(history.undo() && history.profile == firstEdit && history.canRedo, "undo single edit")
        check(history.undo() && history.profile == historyOriginal && !history.canUndo, "undo to initial")
        check(history.redo() && history.profile == firstEdit, "redo first")
        check(history.redo() && history.profile == secondEdit && !history.canRedo, "redo second")
        check(history.undo(), "undo before branch")
        history.profile.carPlayPercent = 77
        check(!history.canRedo, "new edit clears redo")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == draft.profile, "history never writes preferences")
        history.discardChanges()
        check(history.profile == historyOriginal && !history.canUndo && !history.canRedo, "discard clears history")
        for i in 0..<80 { history.profile.carPlayPercent = i.isMultiple(of: 2) ? 71 : 72 }
        for _ in 0..<64 { check(history.undo(), "bounded history retained") }
        check(!history.undo(), "bounded history drops oldest")
        check(history.redo(), "redo after bounded undo")
        history.profile.carPlayPercent = 81
        check(!history.save(defaults: defaults) && history.canUndo, "failed save retains history")
        history.discardChanges()
        history.profile = draft.profile
        check(history.save(defaults: defaults) && !history.canUndo && !history.canRedo, "successful save clears history")
        let lastSaved = draft.profile
        draft.profile.carPlayPercent = 81
        check(!draft.save(defaults: defaults), "invalid editor save")
        check(draft.hasUnsavedChanges && !draft.showsSaved, "failure is not success")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == lastSaved, "failed save preserves data")
        draft.profile = lastSaved
        check(!draft.hasUnsavedChanges && draft.showsSaved, "restore saved draft")
        for (w,h) in [(390.0,844.0),(1024,768),(1366,1024),(320,480)] {
            let canvas = DerPlayLocalPreviewCanvas(width: w, height: h)
            let p = canvas.dimensions(portrait: true), l = canvas.dimensions(portrait: false)
            check(p.width == Int(min(w,h)) && p.height == Int(max(w,h)), "actual portrait preview")
            check(l.width == p.height && l.height == p.width, "actual landscape preview")
        }
        for (w,h) in [(Double.nan,844),(390,Double.infinity),(0,100),(Double.greatestFiniteMagnitude,390)] {
            check(DerPlayLocalPreviewCanvas(width: w, height: h) == .init(width:390,height:844), "invalid canvas fallback")
        }
        for width in [Double.nan, -.infinity, -1, 0, 96, 219.9, 220, 440, 1024, .infinity] {
            check(DerPlayBatterySummaryLayout.columns(width: width, accessibility: false) == (width.isFinite && width >= 220 ? 2 : 1), "responsive summary")
            check(DerPlayBatterySummaryLayout.columns(width: width, accessibility: true) == 1, "accessible summary")
        }
        // All supported roles use one mapping, including future media regions.
        let three = try DerPlayDisplayLayout(canvas: .init(width: 800, height: 400), regions: [
            .init(id: "cp", role: .carPlay, x: 0, y: 0, width: 600, height: 400),
            .init(id: "b", role: .battery, x: 600, y: 0, width: 200, height: 200),
            .init(id: "m", role: .media, x: 600, y: 200, width: 200, height: 200)])
        for bounds in [CGRect(x: 0, y: 0, width: 800, height: 400),
                       CGRect(x: 11, y: 29, width: 401, height: 301),
                       CGRect(x: 50, y: 20, width: 1600, height: 900)] {
            let frames = DerPlayRegionFrames(layout: three, bounds: bounds)!
            for region in three.regions {
                let rect = frames.frame(for: region)
                check(frames.frame(for: region.role) == rect, "role lookup")
                check(frames.region(at: CGPoint(x: rect.midX, y: rect.midY)) == region, "region center lookup")
                check(bounds.contains(rect), "region fits bounds")
            }
            let cp = frames.frame(for: .carPlay)!, b = frames.frame(for: .battery)!, m = frames.frame(for: .media)!
            check(abs(cp.maxX - b.minX) < 0.001 && abs(b.maxY - m.minY) < 0.001, "shared edge")
            check(frames.region(at: CGPoint(x: b.midX, y: b.maxY))?.role == .media, "edge ownership")
            check(frames.region(at: CGPoint(x: frames.geometry.outer.maxX, y: frames.geometry.outer.midY)) == nil, "outside canvas")
            check(frames.region(at: CGPoint(x: CGFloat.nan, y: 0)) == nil, "invalid point")
        }
        check(DerPlayRegionFrames(layout: three, bounds: .zero) == nil, "invalid frame bounds")
        for placement in DerPlayLocalLayoutProfile.Placement.allCases {
            for size in [(844,390),(390,844),(1024,768)] {
                let profile = DerPlayLocalLayoutProfile(enabled: true, placement: placement, carPlayPercent: 70)
                guard let model = profile.layout(width: size.0, height: size.1) else { continue }
                let bounds = CGRect(x: 13, y: 27, width: size.0, height: size.1)
                let frames = DerPlayRegionFrames(layout: model, bounds: bounds)!
                for region in model.regions {
                    check(frames.frame(for: region) == CGRect(x: 13 + region.x, y: 27 + region.y,
                        width: region.width, height: region.height), "unchanged local point geometry")
                }
            }
        }
        // A newly enabled free layout inherits the selected four-way split for both orientations.
        for placement in DerPlayLocalLayoutProfile.Placement.allCases {
            for percent in 60...80 {
                var profile = DerPlayLocalLayoutProfile(enabled: true, placement: placement, carPlayPercent: percent)
                let landscape = profile.layout(width: 1000, height: 700)
                let portrait = profile.layout(width: 700, height: 1000)
                profile.setFreeLayout(true)
                check(profile.isValid, "valid selected direction seed")
                check(profile.layout(width: 1000, height: 700) == landscape, "landscape seed preserves split")
                check(profile.layout(width: 700, height: 1000) == portrait, "portrait seed preserves split")
                let saved = profile
                profile.setFreeLayout(false); profile.setFreeLayout(true)
                check(profile == saved, "toggle preserves seed")
            }
        }
        // Free layout stays opt-in, with independent orientation drafts and old JSON compatibility.
        var custom = prior
        check(!custom.usesFreeLayout && custom.customPortrait == nil, "old profile no custom layout")
        let original = custom.layout(width: 844, height: 390)
        custom.setFreeLayout(true)
        check(custom.isValid && custom.usesFreeLayout, "valid custom seed")
        check(custom.layout(width: 844, height: 390) == original, "default landscape geometry unchanged")
        let originalPortrait = custom.customPortrait
        check(custom.editCustom(portrait: false, role: .carPlay, dw: -100, dh: -100, width: 844, height: 390), "shrink car pane")
        check(custom.editCustom(portrait: false, role: .carPlay, dx: 50, dy: 50, width: 844, height: 390), "move car pane")
        check(custom.editCustom(portrait: false, role: .battery, dx: -30, dw: -20, width: 844, height: 390), "independent battery pane")
        check(custom.customPortrait == originalPortrait, "landscape edits keep portrait")
        let before = custom
        for (dx,dy,dw,dh) in [(500,0,0,0),(-100,0,0,0),(0,0,1000,0),(0,0,-600,0),(Int.max,0,0,0),(0,0,0,Int.min)] {
            check(!custom.editCustom(portrait: false, role: .carPlay, dx: dx, dy: dy, dw: dw, dh: dh, width: 844, height: 390), "reject invalid free edit")
            check(custom == before, "invalid edit preserves draft")
        }
        check(!custom.editCustom(portrait: false, role: .media, dx: 10, width: 844, height: 390), "no fabricated media region")
        check(custom.editCustom(portrait: true, role: .carPlay, dw: -100, dh: -100, width: 390, height: 844), "portrait free edit")
        check(custom.customLandscape == before.customLandscape, "portrait edits keep landscape")
        check(custom.save(defaults: defaults), "custom saved")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == custom, "custom persisted roundtrip")
        for (width, height) in [(844,390),(845,391),(390,844),(391,845),(1024,768),(768,1024),(16384,16384)] {
            let layout = custom.layout(width: width, height: height)
            check(layout != nil, "custom mapped across devices")
            if let layout {
                check(layout.canvas == .init(width: width, height: height), "device canvas")
                check(layout.regions.count == 2, "two real panes")
                let frames = DerPlayRegionFrames(layout: layout, bounds: CGRect(x: 0, y: 0, width: width, height: height))!
                for region in layout.regions {
                    let rect = frames.frame(for: region)
                    check(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= CGFloat(width) && rect.maxY <= CGFloat(height), "mapped bounds")
                    check(frames.region(at: CGPoint(x: rect.midX, y: rect.midY)) == region, "mapped region hit")
                }
            }
        }
        check(custom.layout(width: 100, height: 100) == nil, "small area fallback")
        check(custom.layout(width: Int.max, height: 100) == nil, "huge area fallback")
        custom.setFreeLayout(false)
        check(custom.layout(width: 844, height: 390) == original, "switch back to original split")
        custom.setFreeLayout(true)
        check(custom.customLandscape == before.customLandscape, "toggle preserves edited layout")
        let beforeReset = custom
        var transaction = DerPlayLocalLayoutDraft(profile: beforeReset)
        check(transaction.profile.resetCustom(portrait: false), "reset landscape")
        check(transaction.profile.customPortrait == beforeReset.customPortrait, "reset preserves portrait")
        check(transaction.profile.customLandscape != beforeReset.customLandscape, "reset changed landscape")
        check(transaction.profile.layout(width: 844, height: 390) == original, "reset restores split seed")
        check(transaction.hasUnsavedChanges, "reset is draft only")
        let stored = DerPlayLocalLayoutProfile.load(defaults: defaults)
        transaction.discardChanges()
        check(transaction.profile == beforeReset && !transaction.hasUnsavedChanges, "discard restores saved profile")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == stored, "discard no write")
        check(transaction.profile.resetCustom(portrait: true), "reset portrait")
        check(transaction.profile.customLandscape == beforeReset.customLandscape, "reset preserves landscape")
        check(transaction.save(defaults: defaults), "save reset")
        let savedReset = transaction.profile
        transaction.profile.enabled = false
        transaction.discardChanges()
        check(transaction.profile == savedReset && transaction.showsSaved, "discard uses last explicit save")
        for preset in DerPlayLocalLayoutProfile.Preset.allCases {
            var switched = beforeReset
            switched.applyPreset(preset)
            check(switched.enabled == preset.profile.enabled && switched.carPlayPercent == preset.profile.carPlayPercent && switched.placement == preset.profile.placement, "preset parameters")
            check(!switched.usesFreeLayout && switched.isValid, "fixed preset valid")
            check(switched.customPortrait == beforeReset.customPortrait && switched.customLandscape == beforeReset.customLandscape, "preset preserves custom orientations")
            switched.setFreeLayout(true)
            check(switched.isValid && switched.usesFreeLayout && switched.customPortrait == beforeReset.customPortrait && switched.customLandscape == beforeReset.customLandscape, "restore custom after preset")
        }
        // Use a separated pair so boundary clamping can be tested independently of overlap.
        var bounded = DerPlayLocalLayoutProfile(enabled: true, placement: .right, carPlayPercent: 70)
        bounded.setFreeLayout(true)
        let boundedLayout = try! DerPlayDisplayLayout(canvas: .init(width: 1000, height: 1000), regions: [
            .init(id: "carPlay", role: .carPlay, x: 100, y: 100, width: 400, height: 400),
            .init(id: "battery", role: .battery, x: 750, y: 750, width: 250, height: 250)
        ])
        bounded.customLandscape = boundedLayout; bounded.customPortrait = boundedLayout
        for portrait in [false,true] {
            for dx in [-1000,-500,-100,0,100,500,1000] { for dy in [-1000,-500,-100,0,100,500,1000] {
                var moved = bounded
                let expectedX = min(600,max(0,100 + dx)), expectedY = min(600,max(0,100 + dy))
                let overlap = expectedX + 400 > 750 && expectedY + 400 > 750
                let applied = moved.moveCustomWithinCanvas(portrait: portrait, role: .carPlay, dx: dx, dy: dy, width: 1000, height: 1000)
                check(applied == !overlap, "bounded movement rejects overlap")
                let region = moved.customLayout(portrait: portrait)!.regions.first { $0.role == .carPlay }!
                check(region.x == (overlap ? 100 : expectedX) && region.y == (overlap ? 100 : expectedY), "bounded movement geometry")
                check(moved.customLayout(portrait: !portrait) == boundedLayout, "other direction unchanged")
            } }
        }
        // Resize a separated pair using the exact gesture path, retaining both direction profiles.
        for portrait in [false, true] {
            for dw in [-500, -300, 0, 200, 500, 1000] { for dh in [-500, -300, 0, 200, 500, 1000] {
                var resized = bounded
                let w = min(900, 400 + dw), h = min(900, 400 + dh)
                let valid = w >= 160 && h >= 100 && !(100 + w > 750 && 100 + h > 750)
                let applied = resized.resizeCustomWithinCanvas(portrait: portrait, role: .carPlay,
                    dw: dw, dh: dh, width: 1000, height: 1000)
                check(applied == valid, "resize clamps edge and rejects overlap or tiny panes")
                let r = resized.customLayout(portrait: portrait)!.regions.first { $0.role == .carPlay }!
                check(r.x == 100 && r.y == 100 && r.width == (valid ? w : 400) && r.height == (valid ? h : 400),
                      "resize preserves fixed corner")
                check(resized.customLayout(portrait: !portrait) == boundedLayout, "resize preserves other orientation")
            } }
        }
        var invalidResize = bounded
        check(!invalidResize.resizeCustomWithinCanvas(portrait: false, role: .carPlay, dw: Int.max, dh: 0,
            width: 1000, height: 1000) && invalidResize == bounded, "oversized resize rejected")
        var invalidMove = bounded
        check(!invalidMove.moveCustomWithinCanvas(portrait: false, role: .carPlay, dx: Int.max, dy: 0, width: 1000, height: 1000) && invalidMove == bounded, "oversized drag rejected")
        // Exercise the exact editor swap operation against fixed presets and different canvases.
        for portrait in [false, true] {
            for placement in DerPlayLocalLayoutProfile.Placement.allCases {
                for percent in [60, 70, 80] {
                    for (width, height) in [(844,390), (390,844), (1024,768), (320,480), (100,100)] {
                        var profile = DerPlayLocalLayoutProfile(enabled: true, placement: placement, carPlayPercent: percent)
                        profile.setFreeLayout(true)
                        let before = profile
                        let old = profile.customLayout(portrait: portrait)!
                        let car = old.regions.first { $0.role == .carPlay }!
                        let battery = old.regions.first { $0.role == .battery }!
                        func dimensions(_ r: DerPlayDisplayLayout.Region) -> (Int,Int) {
                            ((r.x + r.width) * width / 1000 - r.x * width / 1000,
                             (r.y + r.height) * height / 1000 - r.y * height / 1000)
                        }
                        let (cw,ch) = dimensions(car), (bw,bh) = dimensions(battery)
                        let valid = bw >= 160 && bh >= 100 && cw >= 96 && ch >= 64
                        let success = profile.swapCustomPanes(portrait: portrait, width: width, height: height)
                        check(success == valid, "swap validates new role dimensions")
                        check(profile.customLayout(portrait: !portrait) == before.customLayout(portrait: !portrait), "swap isolates orientation")
                        if success {
                            let next = profile.customLayout(portrait: portrait)!
                            check(next.regions.map(\.id) == old.regions.map(\.id) && next.regions.map(\.role) == old.regions.map(\.role), "swap preserves identities and order")
                            let newCar = next.regions.first { $0.role == .carPlay }!
                            let newBattery = next.regions.first { $0.role == .battery }!
                            check(newCar.x == battery.x && newCar.y == battery.y && newCar.width == battery.width && newCar.height == battery.height, "car occupies battery rectangle")
                            check(newBattery.x == car.x && newBattery.y == car.y && newBattery.width == car.width && newBattery.height == car.height, "battery occupies car rectangle")
                            check(profile.save(defaults: defaults) && DerPlayLocalLayoutProfile.load(defaults: defaults) == profile, "swapped profile round trips")
                            var transaction = DerPlayLocalLayoutDraft(profile: before)
                            transaction.profile = profile
                            check(transaction.hasUnsavedChanges, "swap is unsaved draft")
                            transaction.discardChanges()
                            check(transaction.profile == before, "undo restores unswapped draft")
                            if cw >= 160 && ch >= 100 && bw >= 96 && bh >= 64 {
                                check(profile.swapCustomPanes(portrait: portrait, width: width, height: height) && profile == before, "double swap restores original")
                            }
                        } else { check(profile == before, "invalid swap leaves draft intact") }
                    }
                }
            }
        }
        var disabledSwap = bounded
        disabledSwap.enabled = false
        let disabledBefore = disabledSwap
        check(!disabledSwap.swapCustomPanes(portrait: false, width: 1000, height: 1000) && disabledSwap == disabledBefore, "disabled swap rejected")
        for portrait in [false, true] { for role in [DerPlayDisplayLayout.Region.Role.carPlay, .battery] {
            for (dx,dy,dw,dh) in [(10,0,0,0),(-10,0,0,0),(0,10,0,0),(0,-10,0,0),(0,0,10,0),(0,0,-10,0),(0,0,0,10),(0,0,0,-10)] {
                var disabled = disabledBefore
                check(!disabled.editCustom(portrait: portrait, role: role, dx: dx, dy: dy, dw: dw, dh: dh, width: 1000, height: 1000), "disabled precise edit rejected")
                check(disabled == disabledBefore, "disabled edit unchanged")
                var probe = bounded
                let allowed = probe.editCustom(portrait: portrait, role: role, dx: dx, dy: dy, dw: dw, dh: dh, width: 1000, height: 1000)
                var commit = bounded
                check(commit.editCustom(portrait: portrait, role: role, dx: dx, dy: dy, dw: dw, dh: dh, width: 1000, height: 1000) == allowed && commit == probe, "stepper probe and commit agree")
                check(commit.customLayout(portrait: !portrait) == bounded.customLayout(portrait: !portrait), "stepper preserves other orientation")
            }
            var disabled = disabledBefore
            check(!disabled.resetCustom(portrait: portrait) && disabled == disabledBefore, "disabled reset rejected")
            check(!disabled.moveCustomWithinCanvas(portrait: portrait, role: role, dx: 10, dy: 0, width: 1000, height: 1000) && disabled == disabledBefore, "disabled drag rejected")
            check(!disabled.resizeCustomWithinCanvas(portrait: portrait, role: role, dw: 10, dh: 0, width: 1000, height: 1000) && disabled == disabledBefore, "disabled resize rejected")
        } }
        var ordinary = DerPlayLocalLayoutProfile.defaultProfile
        check(!ordinary.swapCustomPanes(portrait: true, width: 390, height: 844) && ordinary == .defaultProfile, "swap requires free layout")
        var invalidSwap = bounded
        for (w,h) in [(0,1000),(1000,0),(Int.max,1000),(1000,Int.max)] {
            check(!invalidSwap.swapCustomPanes(portrait: false, width: w, height: h) && invalidSwap == bounded, "invalid swap canvas rejected")
        }
        check(!ordinary.resetCustom(portrait: true) && ordinary == .defaultProfile, "reset requires free layout")
        custom.customPortrait = nil
        check(!custom.isValid && !custom.save(defaults: defaults), "invalid custom profile rejected")
        let bad = Data("{\"enabled\":true,\"placement\":\"right\",\"carPlayPercent\":70,\"freeLayoutEnabled\":true}".utf8)
        defaults.set(bad, forKey: DerPlayLocalLayoutProfile.preferenceKey)
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == .defaultProfile, "invalid persisted free layout fallback")
        for width in [CGFloat.leastNonzeroMagnitude, CGFloat.greatestFiniteMagnitude] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: width)
            for dimension in [1, 1000, 16384] {
                if let geometry = DerPlayDisplayPreviewGeometry(canvasWidth: dimension, canvasHeight: dimension, bounds: bounds) {
                    check(geometry.scale > 0 && geometry.scale.isFinite && geometry.outer.maxX.isFinite && geometry.outer.maxY.isFinite, "finite geometry at extreme bounds")
                } else {
                    check(width == .leastNonzeroMagnitude || width == .greatestFiniteMagnitude, "extreme bounds rejected")
                }
            }
        }
        check(DerPlayDisplayPreviewGeometry(canvasWidth: 16384, canvasHeight: 16384,
            bounds: CGRect(x: 0, y: 0, width: CGFloat.leastNonzeroMagnitude, height: CGFloat.leastNonzeroMagnitude)) == nil, "underflowing scale rejected")
        for split in [1, 17, 333, 499, 731, 999] {
            for bounds in [CGRect(x: 0, y: 0, width: 317.3, height: 219.7),
                           CGRect(x: -12.7, y: 3.3, width: 375.1, height: 812.9),
                           CGRect(x: 100.2, y: -13.8, width: 844.3, height: 390.1)] {
                for horizontal in [false, true] { for reversed in [false, true] {
                    let a = DerPlayDisplayLayout.Region(id: "car", role: .carPlay, x: 0, y: 0,
                        width: horizontal ? split : 1000, height: horizontal ? 1000 : split)
                    let b = DerPlayDisplayLayout.Region(id: "battery", role: .battery,
                        x: horizontal ? split : 0, y: horizontal ? 0 : split,
                        width: horizontal ? 1000 - split : 1000, height: horizontal ? 1000 : 1000 - split)
                    let layout = try DerPlayDisplayLayout(canvas: .init(width: 1000, height: 1000), regions: reversed ? [b,a] : [a,b])
                    let frames = DerPlayRegionFrames(layout: layout, bounds: bounds)!
                    let g = frames.geometry
                    let seam = horizontal ? g.projectX(CGFloat(split)) : g.projectY(CGFloat(split))
                    let point = horizontal ? CGPoint(x: seam, y: g.outer.midY) : CGPoint(x: g.outer.midX, y: seam)
                    let before = horizontal ? CGPoint(x: seam.nextDown, y: point.y) : CGPoint(x: point.x, y: seam.nextDown)
                    let after = horizontal ? CGPoint(x: seam.nextUp, y: point.y) : CGPoint(x: point.x, y: seam.nextUp)
                    check(frames.region(at: point) == b, "shared edge belongs only to following pane")
                    check(frames.region(at: before) == a, "just before edge belongs to first pane")
                    check(frames.region(at: after) == b, "just after edge belongs to following pane")
                    check(abs((horizontal ? frames.frame(for: a).maxX : frames.frame(for: a).maxY) - seam) < 0.000001,
                          "display frame ends at projected seam")
                } }
            }
        }
        // Real supported local roles: vehicle + BMS are independently optional; no media card.
        for portrait in [false, true] {
            let width = portrait ? 390 : 844, height = portrait ? 844 : 390
            for placement in DerPlayLocalLayoutProfile.Placement.allCases {
                var profile = DerPlayLocalLayoutProfile(enabled: true, placement: placement, carPlayPercent: 70)
                profile.setFreeLayout(true)
                let original = profile, opposite = profile.customLayout(portrait: !portrait)
                check(profile.addCustomPane(portrait: portrait, role: .vehicle, width: width, height: height), "add real vehicle region")
                let three = profile
                let layout = profile.layout(width: width, height: height)!
                check(Set(layout.regions.map(\.role)) == [.carPlay, .battery, .vehicle], "all three rendered roles")
                check(profile.customLayout(portrait: !portrait) == opposite, "add preserves opposite orientation")
                check(!profile.addCustomPane(portrait: portrait, role: .vehicle, width: width, height: height), "duplicate role rejected")
                check(!profile.addCustomPane(portrait: portrait, role: .media, width: width, height: height), "cancelled media role rejected")
                check(!profile.removeCustomPane(portrait: portrait, role: .carPlay, width: width, height: height), "CarPlay required")
                check(profile == three, "failed mutations atomic")
                check(profile.save(defaults: defaults) && DerPlayLocalLayoutProfile.load(defaults: defaults) == three, "three panes persist")
                let frames = DerPlayRegionFrames(layout: layout, bounds: CGRect(x: 0, y: 0, width: width, height: height))!
                for r in layout.regions {
                    let rect = frames.frame(for: r)
                    check(frames.region(at: CGPoint(x: rect.midX, y: rect.midY)) == r, "three-pane hit geometry")
                }
                var draft = DerPlayLocalLayoutDraft(profile: original)
                draft.profile = three
                check(draft.canUndo && draft.undo() && draft.profile == original, "undo add one step")
                check(draft.redo() && draft.profile == three, "redo add one step")
                check(profile.removeCustomPane(portrait: portrait, role: .battery, width: width, height: height), "remove battery independently")
                check(Set(profile.layout(width: width, height: height)!.regions.map(\.role)) == [.carPlay, .vehicle], "vehicle-only secondary layout")
                check(profile.removeCustomPane(portrait: portrait, role: .vehicle, width: width, height: height), "remove vehicle independently")
                check(profile.layout(width: width, height: height)?.regions.count == 1, "CarPlay-only custom layout")
                check(profile.addCustomPane(portrait: portrait, role: .battery, width: width, height: height), "re-add battery")
                check(profile.customLayout(portrait: !portrait) == opposite, "removal preserves opposite orientation")
                check(profile.layout(width: 100, height: 100) == nil, "too-small runtime fallback")
            }
        }
        var threePane = DerPlayLocalLayoutProfile(enabled: true, placement: .automatic, carPlayPercent: 70)
        threePane.setFreeLayout(true)
        check(threePane.addCustomPane(portrait: false, role: .vehicle, width: 844, height: 390), "seed vehicle swap")
        let beforeVehicleSwap = threePane
        check(threePane.swapCustomPanes(portrait: false, first: .battery, second: .vehicle, width: 844, height: 390), "swap vehicle and battery")
        check(threePane.swapCustomPanes(portrait: false, first: .vehicle, second: .battery, width: 844, height: 390) && threePane == beforeVehicleSwap, "swap inverse stable IDs")
        check(!threePane.swapCustomPanes(portrait: false, first: .vehicle, second: .vehicle, width: 844, height: 390), "reject self swap")
        check(!threePane.addCustomPane(portrait: true, role: .vehicle, width: 100, height: 100), "reject too-small add")
        check(threePane == beforeVehicleSwap, "failed multi-pane edit preserves both orientations")
        // One-step complete preset and cross-orientation copy, including rejection/undo.
        for (shortSide, longSide) in [(390, 844), (430, 932), (768, 1024), (350, 700)] {
            let canvas = DerPlayLocalPreviewCanvas(width: Double(longSide), height: Double(shortSide))
            var profile = DerPlayLocalLayoutProfile.defaultProfile
            check(profile.applyThreePanePreset(canvas: canvas), "three-pane quick preset")
            let preset = profile
            for portrait in [false, true] {
                let d = canvas.dimensions(portrait: portrait)
                check(Set(profile.layout(width: d.width, height: d.height)!.regions.map(\.role)) == [.carPlay, .battery, .vehicle], "preset three real roles both orientations")
                let source = profile.customLayout(portrait: !portrait)!
                check(profile.copyOppositeLayout(portrait: portrait, width: d.width, height: d.height), "copy opposite orientation")
                check(profile.customLayout(portrait: !portrait) == source, "copy preserves source")
                let dest = profile.customLayout(portrait: portrait)!
                for r in source.regions {
                    let t = dest.regions.first { $0.id == r.id }!
                    check(t.role == r.role && t.x == r.y && t.y == r.x && t.width == r.height && t.height == r.width, "copy transposes normalized geometry and preserves roles")
                }
                let afterCopy = profile
                check(!profile.copyOppositeLayout(portrait: portrait, width: 100, height: 100), "reject tiny copy")
                check(profile == afterCopy, "rejected copy is atomic")
            }
            var history = DerPlayLocalLayoutDraft(profile: .defaultProfile)
            history.profile = preset
            check(history.undo() && history.profile == .defaultProfile, "preset one-step undo")
            check(history.redo() && history.profile == preset, "preset one-step redo")
            check(profile.save(defaults: defaults) && DerPlayLocalLayoutProfile.load(defaults: defaults) == profile, "copied preset persists")
            let previous = profile
            check(!profile.applyThreePanePreset(canvas: .init(width: 160, height: 160)), "reject too-small preset")
            check(profile == previous, "rejected preset atomic")
        }
        var copySource = DerPlayLocalLayoutProfile.defaultProfile
        check(copySource.applyThreePanePreset(canvas: .init(width: 844, height: 390)), "prepare copy history")
        check(copySource.removeCustomPane(portrait: false, role: .vehicle, width: 844, height: 390), "change landscape before copying")
        let beforeCopy = copySource
        check(copySource.copyOppositeLayout(portrait: true, width: 390, height: 844), "copy changed roles to portrait")
        check(copySource.layout(width: 390, height: 844)?.regions.count == 2, "copy changes target content count")
        var copyDraft = DerPlayLocalLayoutDraft(profile: beforeCopy)
        copyDraft.profile = copySource
        check(copyDraft.undo() && copyDraft.profile == beforeCopy, "copy one-step undo")
        check(copyDraft.redo() && copyDraft.profile == copySource, "copy one-step redo")
        var inactive = DerPlayLocalLayoutProfile.defaultProfile
        check(!inactive.copyOppositeLayout(portrait: true, width: 390, height: 844), "disabled copy rejected")
        // Canvas alignment preserves pane identity, size and the other orientation.
        for portrait in [false, true] {
            let (w, h) = portrait ? (390, 844) : (844, 390)
            var profile = DerPlayLocalLayoutProfile(enabled: true, placement: .automatic, carPlayPercent: 70)
            profile.setFreeLayout(true)
            check(profile.removeCustomPane(portrait: portrait, role: .battery, width: w, height: h), "align seed single pane")
            check(profile.editCustom(portrait: portrait, role: .carPlay, dx: 200, dy: 200, dw: -500, dh: -500, width: w, height: h), "align seed inner pane")
            let original = profile
            for alignment in DerPlayLocalLayoutProfile.Alignment.allCases {
                var next = original
                check(next.alignCustomPane(portrait: portrait, role: .carPlay, alignment: alignment, width: w, height: h), "alignment succeeds")
                let r = next.customLayout(portrait: portrait)!.regions[0]
                let old = original.customLayout(portrait: portrait)!.regions[0]
                check(r.id == old.id && r.role == old.role && r.width == old.width && r.height == old.height, "alignment preserves region size and identity")
                switch alignment {
                case .left: check(r.x == 0 && r.y == old.y, "left edge")
                case .right: check(r.x + r.width == 1000 && r.y == old.y, "right edge")
                case .top: check(r.y == 0 && r.x == old.x, "top edge")
                case .bottom: check(r.y + r.height == 1000 && r.x == old.x, "bottom edge")
                case .horizontalCenter: check(r.x == 250 && r.y == old.y, "horizontal center")
                case .verticalCenter: check(r.y == 250 && r.x == old.x, "vertical center")
                }
                check(next.customLayout(portrait: !portrait) == original.customLayout(portrait: !portrait), "alignment preserves opposite orientation")
                let aligned = next
                check(!next.alignCustomPane(portrait: portrait, role: .carPlay, alignment: alignment, width: w, height: h) && next == aligned, "same alignment no-op")
                var draft = DerPlayLocalLayoutDraft(profile: original)
                draft.profile = next
                check(draft.undo() && draft.profile == original, "alignment undo")
                check(draft.redo() && draft.profile == next, "alignment redo")
                check(!next.alignCustomPane(portrait: portrait, role: .vehicle, alignment: alignment, width: w, height: h) && next == aligned, "absent pane rejected")
            }
        }
        var blocked = beforeVehicleSwap
        check(!blocked.alignCustomPane(portrait: false, role: .battery, alignment: .left, width: 844, height: 390), "reject overlapping alignment")
        check(blocked == beforeVehicleSwap, "collision preserves both layouts")
        // Named layouts are independent of the active configuration.
        let activeBeforeLibrary = DerPlayLocalLayoutProfile.load(defaults: defaults)
        var library = DerPlayNamedLayoutLibrary.load(defaults: defaults)!
        check(library.entries.isEmpty, "new library empty")
        var namedProfile = DerPlayLocalLayoutProfile.defaultProfile
        check(namedProfile.applyThreePanePreset(canvas: .init(width: 844, height: 390)), "named three-pane fixture")
        check(library.add(name: "  Ride  ", profile: namedProfile), "save trimmed name")
        check(library.entries.first?.name == "Ride", "name trimmed")
        check(!library.add(name: "ride", profile: namedProfile), "duplicate name rejected")
        check(!library.add(name: "  ", profile: namedProfile), "empty name rejected")
        check(!library.add(name: "bad\nname", profile: namedProfile), "control character rejected")
        check(!library.add(name: String(repeating: "x", count: 41), profile: namedProfile), "long name rejected")
        var invalidNamedProfile = namedProfile; invalidNamedProfile.carPlayPercent = 90
        check(!library.add(name: "invalid", profile: invalidNamedProfile), "invalid profile rejected")
        check(library.save(defaults: defaults), "library persists independently")
        check(DerPlayNamedLayoutLibrary.load(defaults: defaults) == library, "library round trip")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == activeBeforeLibrary, "library save never activates layout")
        var loadedDraft = DerPlayLocalLayoutDraft(profile: .defaultProfile)
        loadedDraft.profile = library.entries[0].profile
        check(loadedDraft.profile == namedProfile, "load both orientations")
        check(loadedDraft.undo() && loadedDraft.profile == .defaultProfile, "load preset undo")
        check(loadedDraft.redo() && loadedDraft.profile == namedProfile, "load preset redo")
        for n in 1..<DerPlayNamedLayoutLibrary.limit {
            check(library.add(name: "Layout \(n)", profile: .defaultProfile), "library capacity")
        }
        check(!library.add(name: "extra", profile: .defaultProfile), "capacity enforced")
        let deletedID = library.entries[0].id
        check(library.remove(id: deletedID), "remove named layout")
        check(!library.remove(id: deletedID), "unknown ID harmless")
        check(library.save(defaults: defaults), "persist deletion")
        check(DerPlayNamedLayoutLibrary.load(defaults: defaults) == library, "deletion round trip")
        check(DerPlayLocalLayoutProfile.load(defaults: defaults) == activeBeforeLibrary, "delete never changes active layout")
        let corrupt = Data("not JSON".utf8)
        defaults.set(corrupt, forKey: DerPlayNamedLayoutLibrary.preferenceKey)
        check(DerPlayNamedLayoutLibrary.load(defaults: defaults) == nil, "damaged library detected")
        check(!library.save(defaults: defaults), "damaged library not overwritten")
        check(defaults.data(forKey: DerPlayNamedLayoutLibrary.preferenceKey) == corrupt, "original damaged bytes retained")
        print("PASS M2 local layout and fullscreen transition policy: \(count) assertions")
    }
}

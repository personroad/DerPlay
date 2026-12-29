import Foundation

@main struct DerPlaySettingsFusionSmoke {
    static func main() throws {
        // Actual public slot allocator: extra contacts never overwrite an UP in the same report.
        var touchSlots = TouchSlots(count: 2)
        let p0 = TouchPoint(id: 17, x: 0.1, y: 0.2), p1 = TouchPoint(id: 42, x: 0.3, y: 0.4), p2 = TouchPoint(id: 99, x: 0.5, y: 0.6)
        let initial = touchSlots.update(source: "car", points: [p0,p1,p2])
        precondition(initial.count == 1 && initial[0].count == 2)
        let replacement = touchSlots.update(source: "car", points: [p1,p2])
        precondition(replacement.count == 2 && replacement.allSatisfy { $0.count == 2 && Set($0.map { $0.slot }).count == 2 })
        precondition(replacement[0].contains { $0.slot == 0 && !$0.down && $0.x == p0.x })
        precondition(replacement[1].contains { $0.slot == 0 && $0.down && $0.x == p2.x })
        precondition(touchSlots.update(source: "car", points: []).flatMap { $0 }.allSatisfy { !$0.down } && touchSlots.isEmpty)
        precondition(touchSlots.update(source: "car", points: []).isEmpty)
        let first = touchSlots.update(source: "local", points: [p0])
        precondition(first.count == 1 && first[0].count == 1)
        let second = touchSlots.update(source: "car", points: [p1,p2])
        precondition(second.count == 1 && second[0].count == 2)
        let otherRelease = touchSlots.update(source: "local", points: [])
        precondition(otherRelease.count == 1 && otherRelease[0].contains { $0.slot == 0 && !$0.down })
        let renewed = touchSlots.update(source: "car", points: [p1,p2])
        precondition(renewed.count == 1 && renewed[0].count == 2)
        touchSlots.reset()
        print("PASS: shared input reports release before slot reuse, excess source contacts do not corrupt releases")
        let rows = [DerPlaySettingsEntry("same", "duplicate original"), .init("new1", "first"), .init("new1", "duplicate upstream"), .init("excluded", "excluded"), .init("new2", "second")]
        precondition(DerPlaySettingsComposer.additions(upstream: rows) == rows.map(\.value))
        print("PASS: settings collisions and duplicate IDs remain visible until owner review")
        do {
            let suite = UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = SoundSettingsStore(defaults: defaults)
            let a = SoundSettingsStore.Vehicle.preset("vehicle-a")
            let b = SoundSettingsStore.Vehicle.preset("vehicle-b")
            let instrument = SoundSettingsStore.Vehicle.instrument(46)
            precondition(settings.carPlayAudioChannelEnabled(for: nil))
            settings.setCarPlayAudioChannelEnabled(false, for: a)
            settings.setCarPlayAudioChannelEnabled(true, for: b)
            settings.setCarPlayAudioChannelEnabled(false, for: instrument)
            for enabled in [false, true] {
                settings.setCarPlayAudioChannelEnabled(enabled, for: nil)
                let restored = SoundSettingsStore(defaults: defaults)
                precondition(restored.carPlayAudioChannelEnabled(for: nil) == enabled)
                precondition(!restored.carPlayAudioChannelEnabled(for: a))
                precondition(restored.carPlayAudioChannelEnabled(for: b))
                precondition(!restored.carPlayAudioChannelEnabled(for: instrument))
            }
            print("PASS: unified audio switch persists independently per vehicle")
        }
        let raster = CarPlayDisplayGeometry.Rect(x: 0, y: 0, width: 1920, height: 1080)
        for layout in [CarPlayDisplayGeometry.Layout.full, .localLeft, .localRight, .localTop, .localBottom] {
            let pixels = layout == .full ? 0 : 240
            let definition = try CarPlayGeometryEditor.startupPreset(.init(), raster: raster, layout: layout, pixels: pixels)
            let area = DerPlayGeometryAdapter.area(definition: definition, width: raster.width, height: raster.height)!
            let restored = DerPlayGeometryAdapter.definition(area: area, width: raster.width, height: raster.height)
            precondition(restored.protocolPolicy == definition.protocolPolicy)
        }
        let area = DisplayViewArea(left: 100, right: 200, top: 40, bottom: 60)
        let definition = DerPlayGeometryAdapter.definition(area: area, width: 1920, height: 1080)
        precondition(DerPlayGeometryAdapter.area(definition: definition, width: 1920, height: 1080) == area)
        precondition(DerPlayGeometryAdapter.area(definition: definition, width: 1280, height: 720) == nil)
        let shared = try CarPlayGeometryEditor.startupPreset(.init(), raster: raster, layout: .localLeft, pixels: 240, sharedWallpaper: true)
        precondition(DerPlayGeometryAdapter.area(definition: shared, width: 1920, height: 1080) == nil)
        let odd = try CarPlayGeometryEditor.replaceProtocol(.init(), display: "0,0,1920,1080", viewArea: "1,0,1919,1080", safeArea: "", drawOutside: "")
        precondition(DerPlayGeometryAdapter.area(definition: odd, width: 1920, height: 1080) == nil)
        let snapshot = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1920, height: 1080, saved: area)
        // The transplanted original editor's geometry must enter the same wire settings.
        let view = snapshot.effectiveView
        let moved = CarPlayPaneLayoutEditor.adjusted(view, in: raster, dx: 8, dy: 8, operation: .move)!
        let movedSettings = snapshot.editedProtocolRegion(.view, region: moved)!
        precondition(movedSettings.area.rect(width: 1920, height: 1080).x == moved.x)
        let oddMoved = CarPlayPaneLayoutEditor.adjusted(view, in: raster, dx: 1, dy: 0, operation: .move)!
        precondition(snapshot.editedProtocolRegion(.view, region: oddMoved) == nil)
        let safe = CarPlayDisplayGeometry.Rect(x: 120, y: 80, width: 1000, height: 800)
        let safeSettings = snapshot.editedProtocolRegion(.safe, region: safe)!
        precondition(safeSettings.area == area && safeSettings.protocolOverride?.safeArea?.width == 1000)
        precondition(snapshot.editedProtocolRegion(.safe, region: raster) == nil)
        let sharedSettings = DerPlayGeometryAdapter.startupSettings(definition: .init(), width: 1920, height: 1080, layout: .localLeft, pixels: 240, sharedWallpaper: true)!
        let sharedSnapshot = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1920, height: 1080, saved: sharedSettings.area, protocolOverride: sharedSettings.protocolOverride)
        precondition(sharedSnapshot.editedProtocolRegion(.safe, region: sharedSnapshot.definition.protocolPolicy.safeArea) == sharedSettings)
        precondition(sharedSnapshot.editedProtocolRegion(.safe, region: safe)?.protocolOverride?.sharedWallpaper == false)
        let staleVisual = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1280, height: 720, saved: sharedSettings.area, protocolOverride: sharedSettings.protocolOverride)
        precondition(staleVisual.editedProtocolRegion(.safe, region: nil) == nil)
        var edits = CarPlayPaneLayoutEditor.EditHistory()
        edits.record(from: view, to: moved)
        precondition(edits.undo(moved) == view && edits.redo(view) == moved)
        for alignment in CarPlayPaneLayoutEditor.Alignment.allCases { precondition(raster.contains(CarPlayPaneLayoutEditor.aligned(view, in: raster, to: alignment)!)) }
        for partition in CarPlayPaneLayoutEditor.Partition.allCases { precondition(raster.contains(CarPlayPaneLayoutEditor.partition(in: raster, preset: partition)!)) }
        print("PASS: R518 visual editor drag/alignment/partition/history, protocol save, safe containment, stale raster, shared intent")

        precondition(snapshot.accepts(current: snapshot, editable: true))
        precondition(!snapshot.accepts(current: snapshot, editable: false))
        for changed in [DerPlayGeometryAdapter.EditSnapshot(output: 2, width: 1920, height: 1080, saved: area),
                        .init(output: 1, width: 1280, height: 720, saved: area),
                        .init(output: 1, width: 1920, height: 1080, saved: .full)] {
            precondition(!snapshot.accepts(current: changed, editable: true))
        }
        precondition(snapshot.area(for: snapshot.definition) == area)
        precondition(snapshot.visualArea(snapshot.effectiveArea) == area)
        precondition(snapshot.visualArea(.full) == .full)
        for invalid in [DisplayViewArea(left: -2), .init(left: 1), .init(right: 1), .init(left: 1602), .init(top: Int.max), .init(left: 1000, right: 1000)] {
            precondition(snapshot.visualArea(invalid) == nil)
        }
        var visualChecks = 0
        for width in [480, 640, 1024, 1920] {
            for height in [320, 480, 720, 1080] {
                let snap = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: width, height: height, saved: .full)
                for left in stride(from: 0, through: width, by: 16) {
                    for top in stride(from: 0, through: height, by: 16) {
                        let candidate = DisplayViewArea(left: left, top: top)
                        let expected = width - left >= 320 && height - top >= 320
                        precondition((snap.visualArea(candidate) != nil) == expected)
                        visualChecks += 1
                    }
                }
            }
        }
        let suite = "DerPlayFusionSmoke." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(DisplayViewArea.load(output: 46, defaults: defaults) == .init(bottom: 30))
        snapshot.visualArea(area)!.save(output: 1, defaults: defaults)
        precondition(DisplayViewArea.load(output: 1, defaults: defaults) == area)
        precondition(DisplayViewArea.load(output: 2, defaults: defaults) == .full)
        DisplayViewArea.full.save(output: 46, defaults: defaults)
        precondition(DisplayViewArea.load(output: 46, defaults: defaults) == .full)
        print("PASS: \(visualChecks) visual margin combinations, exact geometry and isolated output persistence")
        let explicit = try CarPlayGeometryEditor.replaceProtocol(.init(), display: "0,0,1920,1080", viewArea: "100,40,1620,980", safeArea: "200,100,1400,800", drawOutside: "0")
        let settings = snapshot.settings(for: explicit)!
        precondition(settings.area == area && settings.protocolOverride?.drawOutside == false)
        settings.save(output: 1, defaults: defaults)
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == settings)
        precondition(DisplayViewArea.load(output: 1, defaults: defaults) == area)
        let manual = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1920, height: 1080, saved: area, protocolOverride: settings.protocolOverride)
        precondition(manual.definition.protocolPolicy == explicit.protocolPolicy)
        precondition(!snapshot.accepts(current: manual, editable: true))
        precondition(manual.visualSettings(.init(left: 300)) == nil)
        precondition(manual.visualSettings(.full)?.protocolOverride == settings.protocolOverride)
        let stale = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1280, height: 720, saved: area, protocolOverride: settings.protocolOverride)
        precondition(stale.applicableOverride == nil && stale.visualSettings(.full) == nil)
        precondition(DisplayViewArea.loadSettings(output: 2, defaults: defaults).protocolOverride == nil)
        for input in ["100,40,319,800", "0,40,500,500", "200,100,1600,800"] {
            if let next = try? CarPlayGeometryEditor.replaceProtocol(.init(), display: "0,0,1920,1080", viewArea: "100,40,1620,980", safeArea: input, drawOutside: "1") {
                precondition(snapshot.settings(for: next) == nil)
            }
        }
        let flagOnly = try CarPlayGeometryEditor.replaceProtocol(.init(), display: "", viewArea: "", safeArea: "", drawOutside: "0")
        let flagSettings = snapshot.settings(for: flagOnly)!
        flagSettings.save(output: 2, defaults: defaults)
        precondition(DisplayViewArea.loadSettings(output: 2, defaults: defaults) == flagSettings)
        defaults.set([100,200,40,60,1920,1080,Int.max,100,400,400,1], forKey: "carPlayViewArea.1")
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == .init(area: area))
        DisplayViewArea.full.save(output: 1, defaults: defaults)
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == .init(area: .full))
        print("PASS: independent Safe Area editor/store, scoped resolution, visual containment, stale snapshot, corruption and reset")
        var localChecks = 0
        let physicalBounds = CGRect(x: 0, y: 0, width: 960, height: 540)
        let physicalSafe = CGRect(x: 30, y: 0, width: 900, height: 520)
        for side in 1...4 { for percent in [25,33,50] { for details in [false,true] { for status in [false,true] {
            let split = DisplayViewArea.LocalSplit(side: side, percent: percent, details: details)
            let record = DisplayViewArea.Settings(area: .full, localSplit: split)
            record.save(output: 1, defaults: defaults)
            precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == record)
            let edit = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1920, height: 1080, saved: .full, localSplit: split)
            precondition(edit.visualSettings(.full) == record)
            precondition(!edit.accepts(current: .init(output: 1, width: 1920, height: 1080, saved: .full), editable: true))
            precondition(edit.visualSettings(.init(left: 100))?.localSplit == nil)
            let placement = DerPlayGeometryAdapter.localPlacement(split, nativeSize: .init(width: 1080,height: 1920), bounds: physicalBounds, scale: 2, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: status)
            precondition(placement != nil)
            let pane = placement!
            precondition(physicalSafe.contains(pane.main) && physicalSafe.contains(pane.battery) && pane.main.intersection(pane.battery).isEmpty)
            precondition((pane.status != nil) == status)
            if let strip = pane.status { precondition(physicalSafe.contains(strip) && strip.intersection(pane.main).isEmpty && strip.intersection(pane.battery).isEmpty) }
            let mapping = CarPlayGeometrySession.LiveTouchMapping(plan: pane.touchPlan)!
            let point = mapping.pixel(point: CGPoint(x: pane.main.width/2,y: pane.main.height/2), videoSize: .init(width: 1920,height: 1080), bounds: CGRect(origin: .zero,size: pane.main.size), clamp: false)!
            precondition(point.0 >= mapping.main.x && point.0 < mapping.main.x + mapping.main.width && point.1 >= mapping.main.y && point.1 < mapping.main.y + mapping.main.height)
            precondition(DerPlayGeometryAdapter.localPlacement(split, nativeSize: .init(width: 1080,height: 1920), bounds: physicalBounds, scale: 3, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: status) == nil)
            precondition(DerPlayGeometryAdapter.localPlacement(split, nativeSize: .init(width: 1080,height: 1920), bounds: physicalBounds, scale: 2, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: false, statusEnabled: status) == nil)
            localChecks += 1
        } } } }
        defaults.set([0,0,0,0,-1,9,25,1], forKey: "carPlayViewArea.1")
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == .init(area: .full))
        DisplayViewArea.full.save(output: 1, defaults: defaults)
        print("PASS: \(localChecks) independent physical-pixel BMS split combinations, persistence, touch mapping, stale edits and fail-closed geometry")
        // Explicit physical layout uses the same record, live placement and touch mapper.
        let explicitRegions = DisplayViewArea.LocalRegions(width: 1920, height: 1080,
            main: .init(x: 60, y: 40, width: 1120, height: 900),
            battery: .init(x: 1200, y: 40, width: 640, height: 680),
            status: .init(x: 1200, y: 740, width: 640, height: 280))
        let free = DisplayViewArea.LocalSplit(side: 2, percent: 33, details: true, regions: explicitRegions)
        let freeSettings = DisplayViewArea.Settings(area: .full, localSplit: free)
        freeSettings.save(output: 1, defaults: defaults)
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == freeSettings)
        precondition(DisplayViewArea.loadSettings(output: 2, defaults: defaults).localSplit == nil)
        let freeEdit = DerPlayGeometryAdapter.EditSnapshot(output: 1, width: 1920, height: 1080, saved: .full, localSplit: free)
        precondition(freeEdit.visualSettings(.full) == freeSettings)
        precondition(freeEdit.visualSettings(.init(left: 100))?.localSplit == nil)
        let placement = DerPlayGeometryAdapter.localPlacement(free, nativeSize: .init(width: 1080, height: 1920), bounds: physicalBounds, scale: 2, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: true)!
        precondition(placement.main == CGRect(x: 30, y: 20, width: 560, height: 450))
        precondition(placement.battery == CGRect(x: 600, y: 20, width: 320, height: 340))
        precondition(placement.status == CGRect(x: 600, y: 370, width: 320, height: 140))
        precondition(placement.touchPlan.hit(x: 1210, y: 50) == .target(.batteryBMS, x: 10, y: 10))
        precondition(placement.touchPlan.hit(x: 100, y: 60) == .target(.carPlayMain, x: 40, y: 20))
        let noStatus = DerPlayGeometryAdapter.localPlacement(free, nativeSize: .init(width: 1080, height: 1920), bounds: physicalBounds, scale: 2, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: false)!
        precondition(noStatus.status == nil)
        let overlap = DisplayViewArea.LocalRegions(width: 1920, height: 1080, main: explicitRegions.main, battery: explicitRegions.main, status: nil)
        precondition(!overlap.valid)
        DisplayViewArea.Settings(area: .full, localSplit: .init(side: 2, percent: 33, details: true, regions: overlap)).save(output: 1, defaults: defaults)
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == freeSettings)
        precondition(DerPlayGeometryAdapter.localPlacement(free, nativeSize: .init(width: 1080, height: 1920), bounds: physicalBounds, scale: 2, safe: CGRect(x: 31,y:0,width:899,height:520), videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: true) == nil)
        let different = DisplayViewArea.LocalRegions(width: 2000, height: 1080, main: explicitRegions.main, battery: explicitRegions.battery, status: explicitRegions.status)
        precondition(DerPlayGeometryAdapter.localPlacement(.init(side: 2, percent: 33, details: true, regions: different), nativeSize: .init(width: 1080, height: 1920), bounds: physicalBounds, scale: 2, safe: physicalSafe, videoViewport: physicalBounds, batteryEnabled: true, statusEnabled: true) == nil)
        var corrupt = defaults.array(forKey: "carPlayViewArea.1") as! [Int]; corrupt[10] = Int.max
        defaults.set(corrupt, forKey: "carPlayViewArea.1")
        precondition(DisplayViewArea.loadSettings(output: 1, defaults: defaults) == .init(area: .full))
        DisplayViewArea.full.save(output: 1, defaults: defaults)
        print("PASS: free local physical layout store, actual three-pane placement and touch, overlap/stale/safe-area rejection")
        var presetChecks = 0
        for (w, h) in [(1920,1080), (1080,1920), (480,320), (320,320), (319,320), (1921,1080)] {
            let canvas = CarPlayDisplayGeometry.Rect(x: 0, y: 0, width: w, height: h)
            for layout in [CarPlayDisplayGeometry.Layout.full, .localLeft, .localRight, .localTop, .localBottom] {
                let pixels = layout == .full ? 0 : ((layout == .localLeft || layout == .localRight ? w : h) / 8) * 2
                for shared in [false,true] {
                    let original = try? CarPlayGeometryEditor.startupPreset(.init(), raster: canvas, layout: layout, pixels: pixels, sharedWallpaper: shared)
                    let projected = DerPlayGeometryAdapter.startupSettings(definition: .init(), width: w, height: h, layout: layout, pixels: pixels, sharedWallpaper: shared)
                    if let original, let projected {
                        let actual = projected.area.rect(width: w, height: h)
                        let view = original.protocolPolicy.viewArea ?? canvas
                        precondition(actual == .init(x: view.x, y: view.y, width: view.width, height: view.height))
                        if let safe = original.protocolPolicy.safeArea {
                            precondition(projected.area.isFull && projected.protocolOverride?.safeArea == .init(x: safe.x, y: safe.y, width: safe.width, height: safe.height))
                            precondition(projected.protocolOverride?.drawOutside == true && projected.protocolOverride?.sharedWallpaper == true)
                        } else { precondition(projected.protocolOverride == nil) }
                        projected.save(output: 3, defaults: defaults)
                        precondition(DisplayViewArea.loadSettings(output: 3, defaults: defaults) == projected)
                    } else { precondition(original == nil && projected == nil) }
                    presetChecks += 1
                }
            }
        }
        var unrelated = CarPlayGeometrySession.Definition()
        unrelated.advanced = .init()
        precondition(DerPlayGeometryAdapter.startupSettings(definition: unrelated, width: 1920, height: 1080, layout: .localLeft, pixels: 480, sharedWallpaper: true) == nil)
        print("PASS: \(presetChecks) R518 startup preset cases (explicit shared intent), storage and unsupported intent guard")

        // Safe Area is independent of the local reserved-strip feature.
        do {
            let local = DisplayViewArea.Rect(x: 144, y: 8, width: 1656, height: 1064)
            let explicit = DisplayViewArea.Rect(x: 180, y: 60, width: 1500, height: 960)
            let manual = DisplayViewArea.ProtocolOverride(width: 1920, height: 1080,
                safeArea: explicit, drawOutside: true)
            let stale = DisplayViewArea.ProtocolOverride(width: 1280, height: 720,
                safeArea: explicit, drawOutside: true)
            let drawOnly = DisplayViewArea.ProtocolOverride(width: 1920, height: 1080,
                safeArea: nil, drawOutside: false)
            func crop(_ area: DisplayViewArea = .full, _ override: DisplayViewArea.ProtocolOverride? = nil,
                      _ measured: DisplayViewArea.Rect? = nil) -> DerPlayGeometryAdapter.PreviewCrop? {
                DerPlayGeometryAdapter.safeAreaPreview(area: area, override: override, local: measured, width: 1920, height: 1080)
            }
            precondition(crop() == nil)
            // Actual local iPhone declaration from the 2556x1178 diagnostic.
            let phoneCrop = DerPlayGeometryAdapter.safeAreaPreview(area: .full, override: nil,
                local: .init(x: 177, y: 0, width: 2202, height: 1178), width: 2556, height: 1178)!
            precondition(phoneCrop.operation == .init(x: 177, y: 0, width: 2202, height: 1178))
            precondition(phoneCrop.matches(raster: .init(width: 2556, height: 1178), presentation: .init(width: 2556, height: 1178)))
            precondition(!phoneCrop.matches(raster: .init(width: 1920, height: 1080), presentation: .init(width: 1920, height: 1080)))
            precondition(abs(phoneCrop.previewAspect - 1178.0 / 2202.0) < 0.000001)
            let physical = crop(.full, nil, local)!
            precondition(physical.operation == .init(x: 144, y: 8, width: 1656, height: 1064))
            precondition(crop(.full, stale, local) == physical)
            precondition(crop(.full, drawOnly, local) == physical)
            precondition(crop(.full, manual, local)?.operation == .init(x: 180, y: 60, width: 1500, height: 960))
            let margins = DisplayViewArea(left: 100, right: 120, top: 40, bottom: 60)
            precondition(crop(margins, nil, local)?.operation == .init(x: 100, y: 40, width: 1700, height: 980))
            precondition(crop(margins, manual, local)?.operation == .init(x: 180, y: 60, width: 1500, height: 960))
            precondition(crop(.full, nil, .init(x: -1, y: 0, width: 400, height: 400)) == nil)
            precondition(crop(.full, nil, .init(x: 1700, y: 0, width: 400, height: 400)) == nil)
            precondition(crop(.full, nil, .init(x: 0, y: 0, width: 300, height: 800)) == nil)
            let size = CGSize(width: 1920, height: 1080)
            precondition(physical.matches(raster: size, presentation: size))
            precondition(!physical.matches(raster: CGSize(width: 960, height: 540), presentation: size))
            precondition(!physical.matches(raster: size, presentation: CGSize(width: 1918, height: 1080)))
            for rect in [physical, crop(margins, manual, local)!] {
                let r = rect.operation
                for rotated in [false, true] {
                    let card = rotated ? CGSize(width: r.height, height: r.width) : CGSize(width: r.width, height: r.height)
                    let p = rect.previewPlacement(rotated: rotated)
                    let offset = p.centerOffset(cardSize: card)
                    let sx = (rotated ? card.height : card.width) * p.widthMultiplier
                    let sy = (rotated ? card.width : card.height) * p.heightMultiplier
                    precondition(abs(sx - 1920) < 0.00001 && abs(sy - 1080) < 0.00001)
                    let dx = CGFloat(r.x) + CGFloat(r.width)/2 - sx/2
                    let dy = CGFloat(r.y) + CGFloat(r.height)/2 - sy/2
                    precondition(abs(offset.x + (rotated ? -dy : dx)) < 0.00001)
                    precondition(abs(offset.y + (rotated ? dx : dy)) < 0.00001)
                }
            }
            print("PASS: all-edge Safe Area preview, explicit precedence, stale/invalid rejection, format and rotated placement")
        }

        // R518 reserved strip, exact format evidence, old records and touch lifetime.
        var operationChecks = 0
        for layout in [CarPlayDisplayGeometry.Layout.localLeft, .localRight, .localTop, .localBottom] {
            for shared in [false, true] {
                let preset = DerPlayGeometryAdapter.startupSettings(definition: .init(), width: 1920, height: 1080,
                    layout: layout, pixels: 240, sharedWallpaper: shared)!
                let original = CarPlayDisplayGeometry.Composition.plan(display: raster, layout: layout, localPixels: 240)!
                let operation = DerPlayGeometryAdapter.startupOperation(area: preset.area, override: preset.protocolOverride,
                    width: 1920, height: 1080, localOnly: true)!
                precondition(operation.operation == original.carPlay && operation.strip == original.local)
                precondition(operation.verticalStrip == (layout == .localLeft || layout == .localRight))
                precondition(DerPlayGeometryAdapter.startupOperation(area: preset.area, override: preset.protocolOverride,
                    width: 1920, height: 1080, localOnly: false) == nil)
                precondition(operation.matches(raster: CGSize(width: 1920, height: 1080), presentation: CGSize(width: 1920, height: 1080)))
                precondition(!operation.matches(raster: CGSize(width: 960, height: 540), presentation: CGSize(width: 1920, height: 1080)))
                precondition(!operation.matches(raster: CGSize(width: 1920, height: 1080), presentation: CGSize(width: 1900, height: 1080)))
                precondition(!operation.matches(raster: nil, presentation: nil))
                let viewport = CGRect(x: 0, y: 0, width: 960, height: 540)
                let strip = operation.strip
                let expected = CGRect(x: CGFloat(strip.x) / 2, y: CGFloat(strip.y) / 2, width: CGFloat(strip.width) / 2, height: CGFloat(strip.height) / 2)
                precondition(operation.reservedFrame(viewport: viewport, safe: viewport) == expected)
                precondition(operation.reservedFrame(viewport: viewport, safe: expected.insetBy(dx: 10, dy: 10)) == expected.insetBy(dx: 10, dy: 10))
                precondition(operation.reservedFrame(viewport: viewport, safe: CGRect(x: expected.midX, y: expected.midY, width: 20, height: 20)) == nil)
                let padded = viewport.insetBy(dx: -100, dy: 0)
                precondition(operation.reservedFrame(viewport: padded, safe: padded) == expected)
                let inside = CGPoint(x: CGFloat(operation.operation.x + operation.operation.width / 2) / 1919, y: CGFloat(operation.operation.y + operation.operation.height / 2) / 1079)
                let outside = CGPoint(x: CGFloat(strip.x + strip.width / 2) / 1919, y: CGFloat(strip.y + strip.height / 2) / 1079)
                precondition(operation.accepts(inside) && !operation.accepts(outside))
                let a = TouchPoint(id: 1, x: Double(inside.x), y: Double(inside.y))
                let b = TouchPoint(id: 1, x: Double(outside.x), y: Double(outside.y))
                let c = TouchPoint(id: 2, x: Double(inside.x), y: Double(inside.y))
                var gate = StartupTouchBoundary()
                func filter(_ points: [TouchPoint]) -> [TouchPoint] {
                    gate.filter(points, width: 1920, height: 1080, x: operation.operation.x, y: operation.operation.y,
                        areaWidth: operation.operation.width, areaHeight: operation.operation.height)
                }
                precondition(filter([a,c]) == [a,c])
                precondition(filter([b,c]) == [c])
                precondition(filter([a,c]) == [c]) // no re-entry until lift
                precondition(filter([c]) == [c])
                precondition(filter([a,c]) == [a,c])
                if shared {
                    preset.save(output: 5, defaults: defaults)
                    let stored = defaults.array(forKey: "carPlayViewArea.5") as! [Int]
                    precondition(stored.count == 12 && stored.last == 1)
                    defaults.set(Array(stored.prefix(11)), forKey: "carPlayViewArea.5")
                    let old = DisplayViewArea.loadSettings(output: 5, defaults: defaults)
                    precondition(old.protocolOverride?.sharedWallpaper == false && old.protocolOverride?.safeArea == preset.protocolOverride?.safeArea)
                    precondition(DerPlayGeometryAdapter.startupOperation(area: old.area, override: old.protocolOverride, width: 1920, height: 1080, localOnly: true) == nil)
                    precondition(DerPlayGeometryAdapter.startupOperation(area: preset.area, override: preset.protocolOverride, width: 1280, height: 720, localOnly: true) == nil)
                    let edit = DerPlayGeometryAdapter.EditSnapshot(output: 5, width: 1920, height: 1080, saved: preset.area, protocolOverride: preset.protocolOverride)
                    precondition(edit.definition.sharedWallpaper == true)
                    let manual = try CarPlayGeometryEditor.replaceProtocol(edit.definition, display: "0,0,1920,1080", viewArea: "0,0,1920,1080", safeArea: CarPlayGeometryEditor.text(edit.definition.protocolPolicy.safeArea), drawOutside: "1")
                    precondition(edit.settings(for: manual)?.protocolOverride?.sharedWallpaper == false)
                }
                // R518 crop projection for both quarter-turn and normal cards.
                for rotated in [false, true] {
                    for scale in [0.15, 0.25, 0.75] {
                        let op = operation.operation
                        let card = CGSize(width: CGFloat(rotated ? op.height : op.width) * scale,
                                          height: CGFloat(rotated ? op.width : op.height) * scale)
                        let placement = operation.previewPlacement(rotated: rotated)
                        let offset = placement.centerOffset(cardSize: card)
                        let video = CGSize(width: (rotated ? card.height : card.width) * placement.widthMultiplier,
                                           height: (rotated ? card.width : card.height) * placement.heightMultiplier)
                        precondition(abs(video.width - 1920 * scale) < 0.000001 && abs(video.height - 1080 * scale) < 0.000001)
                        precondition(abs(operation.previewAspect - CGFloat(op.height) / CGFloat(op.width)) < 0.000001)
                        // Project all four crop corners into the displayed card.
                        for px in [op.x, op.x + op.width] {
                            for py in [op.y, op.y + op.height] {
                                let dx = (CGFloat(px) - 960) * scale, dy = (CGFloat(py) - 540) * scale
                                let x = card.width / 2 + offset.x + (rotated ? -dy : dx)
                                let y = card.height / 2 + offset.y + (rotated ? dx : dy)
                                precondition(min(abs(x), abs(x - card.width)) < 0.000001)
                                precondition(min(abs(y), abs(y - card.height)) < 0.000001)
                            }
                        }
                    }
                }
                operationChecks += 1
            }
        }
        precondition(DerPlayGeometryAdapter.startupOperation(area: .init(left: 120, top: 120), override: nil, width: 1920, height: 1080, localOnly: true) == nil)
        precondition(DerPlayGeometryAdapter.startupOperation(area: .full, override: nil, width: 1920, height: 1080, localOnly: true) == nil)
        let corruptShared = DisplayViewArea.ProtocolOverride(width: 1920, height: 1080, safeArea: .init(x: 0, y: 0, width: Int.min, height: 1080), drawOutside: true, sharedWallpaper: true)
        precondition(!corruptShared.isApplicable(to: .full, width: 1920, height: 1080))
        print("PASS: \(operationChecks) local startup strip modes, aspect-fit/safe clipping, exact raster, touch boundary lifetime, legacy and manual intent isolation")

        print("PASS: 48 R518 crop projections (192 corners), normal/rotated, full raster retained")

        // Compare extracted routing against the R23 branch precedence for every flag combination.
        for mask in 0..<2048 {
            func bit(_ index: Int) -> Bool { mask & (1 << index) != 0 }
            let wifi = bit(0), output = bit(1), vehicle = bit(2), connection = bit(3), certificate = bit(4)
            let supports = bit(5), navigation = bit(6), embedded = bit(7), blocked = bit(8), visible = bit(9), modal = bit(10)
            let requested = wifi || output || vehicle || connection
            let target: DerPlaySettingsRoute.Destination = wifi ? .wifi : output ? .output : vehicle && supports ? .vehicle : .connection
            let expected: DerPlaySettingsRoute.Action
            if navigation {
                if blocked { expected = .none }
                else if certificate { expected = embedded ? .closeConnectionForCertificate : visible ? .none : .pushCertificate }
                else { expected = requested ? .showConnection(target, embedded: embedded) : .none }
            } else if modal { expected = .none }
            else if requested { expected = .openConnection(target) }
            else { expected = .openGeneral(certificate: certificate) }
            precondition(DerPlaySettingsRoute.resolve(wifi: wifi, output: output, vehicle: vehicle, connection: connection,
                certificate: certificate, supportsVehicle: supports, hasNavigation: navigation, embedded: embedded,
                blocked: blocked, certificateVisible: visible, modalPresented: modal) == expected)
        }
        var lifecycle = DerPlayFullscreenLifecycle()
        precondition(lifecycle.isGeometryStable && !lifecycle.deferStopIfTransitioning())
        let entry = lifecycle.beginEntry()
        precondition(lifecycle.isTransitioning && lifecycle.beginExit() == nil && lifecycle.deferStopIfTransitioning())
        precondition(!lifecycle.finishEntry(UUID()) && lifecycle.finishEntry(entry))
        precondition(lifecycle.stopPending && !lifecycle.isGeometryStable)
        let exit = lifecycle.beginExit()!
        precondition(lifecycle.beginExit() == nil && !lifecycle.cancelExit(UUID()))
        precondition(lifecycle.cancelExit(exit) && lifecycle.stopPending)
        let secondExit = lifecycle.beginExit()!
        precondition(!lifecycle.cancelExit(exit) && lifecycle.exitID == secondExit)
        lifecycle.resetNative()
        precondition(!lifecycle.cancelExit(secondExit) && lifecycle.isGeometryStable)
        let oldGeometry = lifecycle.beginGeometry(), newGeometry = lifecycle.beginGeometry()
        precondition(!lifecycle.finishGeometry(oldGeometry) && !lifecycle.isGeometryStable)
        precondition(lifecycle.finishGeometry(newGeometry) && lifecycle.isGeometryStable)
        let abandoned = lifecycle.beginGeometry(); lifecycle.resetGeometry()
        precondition(!lifecycle.finishGeometry(abandoned) && lifecycle.isGeometryStable)
        print("PASS: 2048 route combinations, stale area snapshots, native entry/exit/geometry lifecycle")
        var history = FullscreenSafeAreaGeometry.EvidenceHistory()
        history.beginSession(configuration: "test", uptime: 0)
        for i in 1...140 { history.append("measurement \(i)", uptime: Double(i)) }
        precondition(history.report?.contains("retained=128") == true)
        history.clear(); precondition(history.report == nil)
        print("PASS: stable setting IDs/order, 16 audio combinations, R518 area mapping and rejection, bounded geometry history")
    }
}

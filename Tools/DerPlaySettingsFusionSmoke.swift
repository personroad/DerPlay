import Foundation

@main struct DerPlaySettingsFusionSmoke {
    static func main() throws {
        let rows = [DerPlaySettingsEntry("same", "duplicate original"), .init("new1", "first"), .init("new1", "duplicate upstream"), .init("excluded", "excluded"), .init("new2", "second")]
        precondition(DerPlaySettingsComposer.additions(originalIDs: ["same"], upstream: rows, excludedIDs: ["excluded"]) == ["first", "second"])
        for enabled in [false, true] {
            for original in [false, true] {
                for upstream in [false, true] {
                    for required in [false, true] {
                        precondition(DerPlayAudioCapability.enabled(userEnabled: enabled, originalSupported: original, upstreamSupported: upstream, required: required) == (required || (enabled && (original || upstream))))
                    }
                }
            }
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
                            precondition(projected.protocolOverride?.drawOutside == true)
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
        print("PASS: \(presetChecks) R518 startup preset cases (wire-only), storage and unsupported intent guard")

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

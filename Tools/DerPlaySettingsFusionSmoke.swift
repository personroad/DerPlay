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
        precondition(lifecycle.isTransitioning && lifecycle.deferStopIfTransitioning())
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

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
        var history = FullscreenSafeAreaGeometry.EvidenceHistory()
        history.beginSession(configuration: "test", uptime: 0)
        for i in 1...140 { history.append("measurement \(i)", uptime: Double(i)) }
        precondition(history.report?.contains("retained=128") == true)
        history.clear(); precondition(history.report == nil)
        print("PASS: stable setting IDs/order, 16 audio combinations, R518 area mapping and rejection, bounded geometry history")
    }
}

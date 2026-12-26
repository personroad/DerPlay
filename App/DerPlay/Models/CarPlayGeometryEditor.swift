// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Explicit per-mode edits. Empty input clears only the selected override.
enum CarPlayGeometryEditor {
    typealias S = CarPlayGeometrySession
    typealias G = CarPlayDisplayGeometry
    enum Field: String, CaseIterable { case display, viewArea, safeArea }
    enum EditError: Error { case invalidInput, invalidDefinition }

    static func text(_ r: G.Rect?) -> String {
        guard let r else { return "" }
        return "\(r.x),\(r.y),\(r.width),\(r.height)"
    }

    static func rect(_ field: Field, _ policy: G.Policy) -> G.Rect? {
        switch field { case .display: return policy.display; case .viewArea: return policy.viewArea; case .safeArea: return policy.safeArea }
    }

    static func parse(_ input: String) throws -> G.Rect? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        let parts = value.split(separator: ",", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, numbers.count == 4 else { throw EditError.invalidInput }
        let r = G.Rect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        guard r.valid else { throw EditError.invalidInput }
        return r
    }

    static func replaceProtocol(_ d: S.Definition, display: String, viewArea: String, safeArea: String, drawOutside: String) throws -> S.Definition {
        var next = d
        next.sharedWallpaper = nil
        next.protocolPolicy.display = try parse(display)
        next.protocolPolicy.viewArea = try parse(viewArea)
        next.protocolPolicy.safeArea = try parse(safeArea)
        switch drawOutside.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "": next.protocolPolicy.drawOutsideSafeArea = nil
        case "1": next.protocolPolicy.drawOutsideSafeArea = true
        case "0": next.protocolPolicy.drawOutsideSafeArea = false
        default: throw EditError.invalidInput
        }
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    /// Startup preset in encoded raster pixels, not physical device pixels.
    /// The local composition preferences are deliberately not overwritten.
    static func startupPreset(_ d: S.Definition, raster: G.Rect, layout: G.Layout, pixels: Int, sharedWallpaper: Bool = false) throws -> S.Definition {
        guard raster.x == 0, raster.y == 0,
              let plan = G.Composition.plan(display: raster, layout: layout, localPixels: pixels),
              plan.carPlay.width >= 320, plan.carPlay.height >= 320,
              [plan.carPlay.x, plan.carPlay.y, plan.carPlay.width, plan.carPlay.height].allSatisfy({ $0 % 2 == 0 }) else { throw EditError.invalidInput }
        var next = d
        next.protocolPolicy = layout == .full ? .init() : .init(display: raster, viewArea: plan.carPlay)
        next.sharedWallpaper = sharedWallpaper && layout != .full ? true : nil
        if next.sharedWallpaper == true {
            next.protocolPolicy = .init(display: raster, viewArea: raster, safeArea: plan.carPlay, drawOutsideSafeArea: true)
        }
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    /// Local composition is a separate policy from the CarPlay wire geometry.
    /// For left/right layouts localPixels is the local pane width; for top/bottom
    /// it is the local pane height. Full layout requires zero.
    static func replaceLocal(_ d: S.Definition, display: String, layout rawLayout: String, localPixels rawPixels: String) throws -> S.Definition {
        guard let layout = G.Layout(rawValue: rawLayout) else { throw EditError.invalidInput }
        let value = rawPixels.trimmingCharacters(in: .whitespacesAndNewlines)
        let pixels: Int
        if value.isEmpty {
            guard layout == .full else { throw EditError.invalidInput }
            pixels = 0
        } else {
            guard let parsed = Int(value), parsed >= 0, parsed <= 16383 else { throw EditError.invalidInput }
            pixels = parsed
        }
        guard (layout == .full && pixels == 0) || (layout != .full && pixels > 0) else {
            throw EditError.invalidInput
        }

        var next = d
        next.localPolicy.display = try parse(display)
        next.layout = layout
        next.localPixels = pixels
        next.localBatteryFractionPercent = nil
        if layout == .full { next.localBatterySplit = nil }
        if let display = next.localPolicy.display,
           G.Composition.plan(display: display, layout: layout, localPixels: pixels) == nil {
            throw EditError.invalidDefinition
        }
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    /// One atomic relative layout + BMS enable operation; preserves protocol
    /// policy and rejects conflicting manually bound panes without erasing them.
    static func adaptiveBatterySplit(_ d: S.Definition, layout: G.Layout,
                                     percent: Int, interaction: S.BatterySplitInteraction) throws -> S.Definition {
        guard d.valid, layout != .full, [25, 33, 50].contains(percent) else { throw EditError.invalidInput }
        var next = d
        next.layout = layout; next.localPixels = 0
        next.localBatterySplit = interaction; next.localBatteryFractionPercent = percent
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    static func replaceLocalSafeArea(_ d: S.Definition, input: String) throws -> S.Definition {
        var next = d
        next.localPolicy.safeArea = try parse(input)
        guard next.valid, next.localPolicy.safeArea == nil || next.localPolicy.display != nil else { throw EditError.invalidDefinition }
        return next
    }

    /// Generate a complete editable layout from an explicitly supplied local
    /// physical canvas and safe rectangle. This is not an inferred safe area.
    /// Use the same split planner as the live renderer, then persist the exact
    /// source/renderer/role/region/z/touch bindings in a single transaction.
    static func editableBatteryLayout(_ d: S.Definition, display: G.Rect, usable: G.Rect,
                                      layout: G.Layout, percent: Int,
                                      interaction: S.BatterySplitInteraction,
                                      minimumPixels: Int) throws -> S.Definition {
        guard d.valid, display.x == 0, display.y == 0, display.contains(usable),
              [25, 33, 50].contains(percent), layout != .full,
              d.localPolicy.display.map({ $0 == display }) ?? true,
              [d.localPolicy.viewArea, d.localPolicy.safeArea].compactMap({ $0 }).allSatisfy({ $0.contains(usable) }),
              !(d.panes?.items.contains { $0.region != nil || $0.layer != nil } ?? false) else {
            throw EditError.invalidDefinition
        }
        let length = layout == .localLeft || layout == .localRight ? usable.width : usable.height
        guard let plan = S.batterySplitPlan(display: display, usable: usable, layout: layout,
                      localPixels: length * percent / 100, interaction: interaction, minimumPixels: minimumPixels),
              S.liveCardSurfacePlan(plan, actualDisplay: display) != nil else { throw EditError.invalidInput }
        var items = d.panes?.items ?? []
        for entry in plan.backToFront {
            let main = entry.content == .carPlayMain
            let item = S.PaneItem(content: entry.content, source: main ? .phoneMainVideo : .vehicle,
                renderer: main ? .phone : .receiver, role: main ? .primary : .instrument,
                region: entry.region, layer: entry.layer)
            if let index = items.firstIndex(where: { $0.content == entry.content }) { items[index] = item }
            else { items.append(item) }
        }
        var next = d
        next.localPolicy.display = display; next.localPolicy.safeArea = usable
        next.localBatterySplit = nil; next.localBatteryFractionPercent = nil
        next.layout = .full; next.localPixels = 0
        next.panes = .init(items: items)
        guard next.valid, let panes = next.panes, S.LayerPlan.make(display: display, panes: panes) == plan else { throw EditError.invalidDefinition }
        return next
    }

    /// Enabling the preset requires explicit user intent; do not erase manual
    /// pane definitions or change the independent protocol configuration.
    static func replaceLocalBatterySplit(_ d: S.Definition, interaction: S.BatterySplitInteraction?) throws -> S.Definition {
        var next = d
        next.localBatterySplit = interaction
        // An adaptive preset has no fixed pixel fallback. Explicitly disabling
        // it restores full layout rather than inventing a physical width.
        if interaction == nil, next.localBatteryFractionPercent != nil {
            next.localBatteryFractionPercent = nil
            next.layout = .full; next.localPixels = 0
        }
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }
    /// Record user intent independently of live negotiation and local geometry.
    static func replaceAdvanced(_ d: S.Definition, preferences: S.AdvancedPreferences?) throws -> S.Definition {
        var next = d
        next.advanced = preferences
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    /// Explicit content preferences do not activate streams or modify geometry.
    static func replacePanes(_ d: S.Definition, preferences: S.PanePreferences?) throws -> S.Definition {
        var next = d
        next.panes = preferences
        guard next.valid else { throw EditError.invalidDefinition }
        return next
    }

    enum AdvancedField: String, CaseIterable {
        case physicalSize, statusBar, appearance, mapAppearance, cornerClipping, focusTransfer, dynamicResize
        var title: String {
            switch self {
            case .physicalSize: return "屏幕物理尺寸（mm）"
            case .statusBar: return "状态栏位置候选"
            case .appearance: return "CarPlay 外观候选"
            case .mapAppearance: return "地图外观候选"
            case .cornerClipping: return "圆角裁剪遮罩候选"
            case .focusTransfer: return "焦点转移候选"
            case .dynamicResize: return "动态尺寸调整候选"
            }
        }
        var hint: String {
            switch self {
            case .physicalSize: return "宽,高（毫米）"
            case .statusBar: return "driverSide 或 bottom"
            case .appearance, .mapAppearance: return "light 或 dark"
            default: return "1 开、0 关"
            }
        }
    }

    static func advancedText(_ field: AdvancedField, _ a: S.AdvancedPreferences?) -> String {
        switch field {
        case .physicalSize: return a?.physicalSize.map { "\($0.widthMM),\($0.heightMM)" } ?? ""
        case .statusBar: return a?.statusBar?.rawValue ?? ""
        case .appearance: return a?.appearance?.rawValue ?? ""
        case .mapAppearance: return a?.mapAppearance?.rawValue ?? ""
        case .cornerClipping: return a?.cornerClipping.map { $0 ? "1" : "0" } ?? ""
        case .focusTransfer: return a?.focusTransfer.map { $0 ? "1" : "0" } ?? ""
        case .dynamicResize: return a?.dynamicResize.map { $0 ? "1" : "0" } ?? ""
        }
    }

    static func editAdvanced(_ d: S.Definition, field: AdvancedField, input: String) throws -> S.Definition {
        var a = d.advanced ?? .init()
        let v = input.trimmingCharacters(in: .whitespacesAndNewlines)
        func choice<T: RawRepresentable>(_ type: T.Type) throws -> T? where T.RawValue == String {
            if v.isEmpty { return nil }
            guard let value = T(rawValue: v) else { throw EditError.invalidInput }
            return value
        }
        func flag() throws -> Bool? {
            switch v { case "": return nil; case "1": return true; case "0": return false; default: throw EditError.invalidInput }
        }
        switch field {
        case .physicalSize:
            if v.isEmpty { a.physicalSize = nil }
            else {
                let parts = v.split(separator: ",", omittingEmptySubsequences: false)
                guard parts.count == 2, let w = Double(parts[0].trimmingCharacters(in: .whitespaces)), let h = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { throw EditError.invalidInput }
                a.physicalSize = .init(widthMM: w, heightMM: h)
            }
        case .statusBar: a.statusBar = try choice(S.AdvancedPreferences.StatusBar.self)
        case .appearance: a.appearance = try choice(S.AdvancedPreferences.Appearance.self)
        case .mapAppearance: a.mapAppearance = try choice(S.AdvancedPreferences.Appearance.self)
        case .cornerClipping: a.cornerClipping = try flag()
        case .focusTransfer: a.focusTransfer = try flag()
        case .dynamicResize: a.dynamicResize = try flag()
        }
        return try replaceAdvanced(d, preferences: a == .init() ? nil : a)
    }

    static func editPane(_ d: S.Definition, content: S.PaneItem.Content, source: String, renderer: String, role: String) throws -> S.Definition {
        var items = d.panes?.items ?? []
        let index = items.firstIndex { $0.content == content }
        let values = [source, renderer, role].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if values.allSatisfy({ $0.isEmpty }) {
            if let index { items.remove(at: index) }
        } else {
            guard let source = S.PaneItem.Source(rawValue: values[0]), let renderer = S.PaneItem.Renderer(rawValue: values[1]), let role = S.PaneItem.Role(rawValue: values[2]) else { throw EditError.invalidInput }
            let item = S.PaneItem(content: content, source: source, renderer: renderer, role: role, region: index.flatMap { items[$0].region }, layer: index.flatMap { items[$0].layer })
            if let index { items[index] = item } else { items.append(item) }
        }
        return try replacePanes(d, preferences: items.isEmpty ? nil : .init(items: items))
    }

    /// Empty input clears only the region; content must already be configured.
    static func editPaneRegion(_ d: S.Definition, content: S.PaneItem.Content, input: String) throws -> S.Definition {
        guard var preferences = d.panes, let index = preferences.items.firstIndex(where: { $0.content == content }) else { throw EditError.invalidInput }
        preferences.items[index].region = try parse(input)
        return try replacePanes(d, preferences: preferences)
    }

    static func editPaneLayer(_ d: S.Definition, content: S.PaneItem.Content, order: String, touch: String) throws -> S.Definition {
        guard var preferences = d.panes, let index = preferences.items.firstIndex(where: { $0.content == content }) else { throw EditError.invalidInput }
        let z = order.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = touch.trimmingCharacters(in: .whitespacesAndNewlines)
        if z.isEmpty && t.isEmpty { preferences.items[index].layer = nil }
        else {
            guard let value = Int(z), let policy = S.PaneItem.Layer.Touch(rawValue: t) else { throw EditError.invalidInput }
            preferences.items[index].layer = .init(z: value, touch: policy)
        }
        return try replacePanes(d, preferences: preferences)
    }

    static func layoutTitle(_ layout: G.Layout) -> String {
        switch layout {
        case .full: return "CarPlay 全屏"
        case .localLeft: return "本地界面在左 · CarPlay 在右"
        case .localRight: return "CarPlay 在左 · 本地界面在右"
        case .localTop: return "本地界面在上 · CarPlay 在下"
        case .localBottom: return "CarPlay 在上 · 本地界面在下"
        }
    }
}

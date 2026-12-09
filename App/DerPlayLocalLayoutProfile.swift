import Foundation

/// Local device presentation only. Never changes the encoded frame, touch protocol,
/// output view-area settings, or any instrument profile.
struct DerPlayLocalLayoutProfile: Codable, Equatable {
    enum Placement: String, Codable, CaseIterable { case automatic, right, bottom, left, top }
    static let preferenceKey = "derplay.localFullscreenLayout.v1"
    static let defaultProfile = Self(enabled: false, placement: .automatic, carPlayPercent: 70)
    static let percentRange = 60...80
    var enabled: Bool
    var placement: Placement
    var carPlayPercent: Int
    // Optional fields preserve decoding of all previously saved v1 profiles.
    var freeLayoutEnabled: Bool? = nil
    var customPortrait: DerPlayDisplayLayout? = nil
    var customLandscape: DerPlayDisplayLayout? = nil
    var usesFreeLayout: Bool { freeLayoutEnabled == true }

    enum Preset: CaseIterable {
        case fullscreen, balanced, navigation, battery
        var profile: DerPlayLocalLayoutProfile {
            switch self {
            case .fullscreen: return .defaultProfile
            case .balanced: return .init(enabled: true, placement: .automatic, carPlayPercent: 70)
            case .navigation: return .init(enabled: true, placement: .automatic, carPlayPercent: 80)
            case .battery: return .init(enabled: true, placement: .automatic, carPlayPercent: 60)
            }
        }
    }

    mutating func applyPreset(_ preset: Preset) {
        let selected = preset.profile
        enabled = selected.enabled
        placement = selected.placement
        carPlayPercent = selected.carPlayPercent
        freeLayoutEnabled = nil
        // Retain saved portrait/landscape custom geometry while using a fixed preset.
    }

    var isValid: Bool {
        guard Self.percentRange.contains(carPlayPercent) else { return false }
        for layout in [customPortrait, customLandscape].compactMap({ $0 }) {
            guard Self.validCustom(layout) else { return false }
        }
        return !usesFreeLayout || (customPortrait != nil && customLandscape != nil)
    }

    private static let units = 1000
    private static func validCustom(_ layout: DerPlayDisplayLayout) -> Bool {
        layout.canvas == .init(width: units, height: units) &&
            (1...3).contains(layout.regions.count) &&
            layout.regions.allSatisfy { $0.role != .media } &&
            Set(layout.regions.map(\.role)).count == layout.regions.count &&
            layout.regions.contains { $0.role == .carPlay }
    }

    private func customSeed(portrait: Bool) -> DerPlayDisplayLayout? {
        // Seed each orientation from the selected split, not an unrelated automatic direction.
        // Keep existing saved free layouts when toggling the editor on again.
        let resolved = placement == .automatic ? (portrait ? Placement.bottom : .right) : placement
        let side = resolved == .right || resolved == .left
        let reversed = resolved == .left || resolved == .top
        let split = carPlayPercent * 10
        let primary = DerPlayDisplayLayout.Region(id: "carPlay", role: .carPlay,
            x: side && reversed ? Self.units - split : 0, y: !side && reversed ? Self.units - split : 0,
            width: side ? split : Self.units, height: side ? Self.units : split)
        let battery = DerPlayDisplayLayout.Region(id: "battery", role: .battery,
            x: side && !reversed ? split : 0, y: !side && !reversed ? split : 0,
            width: side ? Self.units - split : Self.units, height: side ? Self.units : Self.units - split)
        return try? DerPlayDisplayLayout(canvas: .init(width: Self.units, height: Self.units), regions: [primary, battery])
    }

    mutating func setFreeLayout(_ enabled: Bool) {
        guard Self.percentRange.contains(carPlayPercent) else { return }
        if enabled {
            if customPortrait == nil { customPortrait = customSeed(portrait: true) }
            if customLandscape == nil { customLandscape = customSeed(portrait: false) }
        }
        freeLayoutEnabled = enabled ? true : nil
    }

    /// Reset just the displayed orientation. Keep the other orientation and preferences intact.
    @discardableResult
    mutating func resetCustom(portrait: Bool) -> Bool {
        guard enabled, usesFreeLayout, Self.percentRange.contains(carPlayPercent),
              let seed = customSeed(portrait: portrait) else { return false }
        if portrait { customPortrait = seed } else { customLandscape = seed }
        return true
    }

    func customLayout(portrait: Bool) -> DerPlayDisplayLayout? {
        portrait ? customPortrait : customLandscape
    }

    /// Copy the opposite orientation's normalized geometry by transposing its axes.
    /// This makes a right-hand sidebar a lower sidebar in portrait (and vice versa).
    /// Do not change either layout when the target cannot fit the real pane minimums.
    @discardableResult
    mutating func copyOppositeLayout(portrait: Bool, width: Int, height: Int) -> Bool {
        guard enabled, usesFreeLayout, isValid,
              let source = customLayout(portrait: !portrait) else { return false }
        let regions = source.regions.map { r in
            DerPlayDisplayLayout.Region(id: r.id, role: r.role, x: r.y, y: r.x,
                width: r.height, height: r.width)
        }
        guard let candidate = try? DerPlayDisplayLayout(canvas: source.canvas, regions: regions),
              Self.projectCustom(candidate, width: width, height: height) != nil else { return false }
        if portrait { customPortrait = candidate } else { customLandscape = candidate }
        return true
    }

    /// A complete three-pane preset, applied atomically to both orientations.
    /// Keep existing settings when either preview size cannot fit the preset.
    @discardableResult
    mutating func applyThreePanePreset(canvas: DerPlayLocalPreviewCanvas) -> Bool {
        var next = Self(enabled: true, placement: .automatic, carPlayPercent: 70)
        next.setFreeLayout(true)
        for portrait in [false, true] {
            let d = canvas.dimensions(portrait: portrait)
            guard next.addCustomPane(portrait: portrait, role: .vehicle, width: d.width, height: d.height) else { return false }
        }
        self = next
        return true
    }

    /// Add one confirmed local content type. Prefer splitting an existing secondary pane;
    /// try both axes and preserve all other region identities. No change on insufficient space.
    @discardableResult
    mutating func addCustomPane(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                                width: Int, height: Int) -> Bool {
        guard enabled, usesFreeLayout, isValid, role == .battery || role == .vehicle,
              let previous = customLayout(portrait: portrait),
              !previous.regions.contains(where: { $0.role == role }) else { return false }
        let candidates = previous.regions.filter { $0.role != .carPlay } + previous.regions.filter { $0.role == .carPlay }
        for region in candidates {
            for horizontal in [portrait, !portrait] {
                let half = (horizontal ? region.width : region.height) / 2
                let first = DerPlayDisplayLayout.Region(id: region.id, role: region.role, x: region.x, y: region.y,
                    width: horizontal ? half : region.width, height: horizontal ? region.height : half)
                let second = DerPlayDisplayLayout.Region(id: role.rawValue, role: role,
                    x: region.x + (horizontal ? half : 0), y: region.y + (horizontal ? 0 : half),
                    width: horizontal ? region.width - half : region.width,
                    height: horizontal ? region.height : region.height - half)
                guard let reduced = try? previous.replacing(first), let candidate = try? reduced.adding(second),
                      Self.projectCustom(candidate, width: width, height: height) != nil else { continue }
                if portrait { customPortrait = candidate } else { customLandscape = candidate }
                return true
            }
        }
        return false
    }

    /// Remove a secondary pane. Reclaim its space if a neighbour shares its complete edge;
    /// otherwise preserve custom rectangles so the owner can resize them deliberately.
    @discardableResult
    mutating func removeCustomPane(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                                   width: Int, height: Int) -> Bool {
        guard enabled, usesFreeLayout, isValid, role == .battery || role == .vehicle,
              let previous = customLayout(portrait: portrait),
              let removed = previous.regions.first(where: { $0.role == role }),
              var candidate = try? previous.removing(id: removed.id) else { return false }
        for r in candidate.regions {
            let sameRow = r.y == removed.y && r.height == removed.height &&
                (r.x + r.width == removed.x || removed.x + removed.width == r.x)
            let sameColumn = r.x == removed.x && r.width == removed.width &&
                (r.y + r.height == removed.y || removed.y + removed.height == r.y)
            guard sameRow || sameColumn else { continue }
            let expanded = DerPlayDisplayLayout.Region(id: r.id, role: r.role,
                x: min(r.x, removed.x), y: min(r.y, removed.y),
                width: sameRow ? r.width + removed.width : r.width,
                height: sameColumn ? r.height + removed.height : r.height)
            if let merged = try? candidate.replacing(expanded) { candidate = merged; break }
        }
        guard Self.projectCustom(candidate, width: width, height: height) != nil else { return false }
        if portrait { customPortrait = candidate } else { customLandscape = candidate }
        return true
    }

    /// Apply one independent pane edit in normalized thousandths. Invalid or overlapping
    /// edits leave the previous value intact; both the live preview and persisted editor use this path.
    @discardableResult
    mutating func editCustom(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                             dx: Int = 0, dy: Int = 0, dw: Int = 0, dh: Int = 0,
                             width: Int, height: Int) -> Bool {
        guard enabled, usesFreeLayout, isValid, let previous = customLayout(portrait: portrait),
              let region = previous.regions.first(where: { $0.role == role }),
              [dx,dy,dw,dh].allSatisfy({ (-Self.units...Self.units).contains($0) }) else { return false }
        let next = DerPlayDisplayLayout.Region(id: region.id, role: region.role,
            x: region.x + dx, y: region.y + dy, width: region.width + dw, height: region.height + dh)
        guard let candidate = try? previous.replacing(next),
              Self.projectCustom(candidate, width: width, height: height) != nil else { return false }
        if portrait { customPortrait = candidate } else { customLandscape = candidate }
        return true
    }

    /// Align an existing pane to the canvas without resizing it. Reuse the
    /// same collision and minimum-size checks as precise editing.
    enum Alignment: CaseIterable { case left, right, top, bottom, horizontalCenter, verticalCenter }

    @discardableResult
    mutating func alignCustomPane(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                                  alignment: Alignment, width: Int, height: Int) -> Bool {
        guard let region = customLayout(portrait: portrait)?.regions.first(where: { $0.role == role }) else { return false }
        var x = region.x, y = region.y
        switch alignment {
        case .left: x = 0
        case .right: x = Self.units - region.width
        case .top: y = 0
        case .bottom: y = Self.units - region.height
        case .horizontalCenter: x = (Self.units - region.width) / 2
        case .verticalCenter: y = (Self.units - region.height) / 2
        }
        guard x != region.x || y != region.y else { return false }
        return editCustom(portrait: portrait, role: role, dx: x - region.x, dy: y - region.y,
                          width: width, height: height)
    }

    /// Exchange complete pane rectangles in one transaction. Keep IDs, roles and
    /// the opposite orientation intact. A too-small destination never mutates the draft.
    @discardableResult
    mutating func swapCustomPanes(portrait: Bool, first: DerPlayDisplayLayout.Region.Role = .carPlay,
                                  second: DerPlayDisplayLayout.Region.Role = .battery, width: Int, height: Int) -> Bool {
        guard first != second, enabled, usesFreeLayout, isValid, let previous = customLayout(portrait: portrait),
              let car = previous.regions.first(where: { $0.role == first }),
              let battery = previous.regions.first(where: { $0.role == second }) else { return false }
        let edits: [DerPlayDisplayLayout.Region] = [
            .init(id: car.id, role: car.role, x: battery.x, y: battery.y, width: battery.width, height: battery.height),
            .init(id: battery.id, role: battery.role, x: car.x, y: car.y, width: car.width, height: car.height)
        ]
        guard let candidate = try? previous.replacing(edits),
              Self.projectCustom(candidate, width: width, height: height) != nil else { return false }
        if portrait { customPortrait = candidate } else { customLandscape = candidate }
        return true
    }

    /// Dragging toward a canvas edge should stop at the edge, not snap back to the original position.
    /// Keep precise edits strict and do not relax overlap/minimum-pixel-size validation.
    @discardableResult
    mutating func moveCustomWithinCanvas(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                                         dx: Int, dy: Int, width: Int, height: Int) -> Bool {
        guard usesFreeLayout, let region = customLayout(portrait: portrait)?.regions.first(where: { $0.role == role }),
              (-Self.units...Self.units).contains(dx), (-Self.units...Self.units).contains(dy) else { return false }
        let x = min(Self.units - region.width, max(0, region.x + dx))
        let y = min(Self.units - region.height, max(0, region.y + dy))
        return editCustom(portrait: portrait, role: role, dx: x - region.x, dy: y - region.y, width: width, height: height)
    }

    /// Dragging the lower-right handle beyond the canvas stops at the edge.
    /// Preserve the fixed top-left anchor; overlap and minimum size remain strict.
    @discardableResult
    mutating func resizeCustomWithinCanvas(portrait: Bool, role: DerPlayDisplayLayout.Region.Role,
                                           dw: Int, dh: Int, width: Int, height: Int) -> Bool {
        guard usesFreeLayout, let region = customLayout(portrait: portrait)?.regions.first(where: { $0.role == role }),
              (-Self.units...Self.units).contains(dw), (-Self.units...Self.units).contains(dh) else { return false }
        let nextWidth = min(Self.units - region.x, region.width + dw)
        let nextHeight = min(Self.units - region.y, region.height + dh)
        return editCustom(portrait: portrait, role: role, dw: nextWidth - region.width,
                          dh: nextHeight - region.height, width: width, height: height)
    }

    private static func projectCustom(_ layout: DerPlayDisplayLayout, width: Int, height: Int) -> DerPlayDisplayLayout? {
        guard validCustom(layout), (1...16384).contains(width), (1...16384).contains(height) else { return nil }
        let regions = layout.regions.map { r -> DerPlayDisplayLayout.Region in
            // Scale edges, not sizes, so adjacent normalized rectangles remain adjacent after rounding.
            let x = r.x * width / units, y = r.y * height / units
            return .init(id: r.id, role: r.role, x: x, y: y,
                width: (r.x + r.width) * width / units - x, height: (r.y + r.height) * height / units - y)
        }
        guard regions.allSatisfy({ r in
            switch r.role {
            case .carPlay: return r.width >= 160 && r.height >= 100
            case .battery: return r.width >= 96 && r.height >= 64
            case .vehicle: return r.width >= 120 && r.height >= 96
            case .media: return false
            }
        }) else { return nil }
        return try? DerPlayDisplayLayout(canvas: .init(width: width, height: height), regions: regions)
    }

    static func load(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: preferenceKey),
              let decoded = try? JSONDecoder().decode(Self.self, from: data), decoded.isValid else { return defaultProfile }
        return decoded
    }

    @discardableResult
    func save(defaults: UserDefaults = .standard) -> Bool {
        guard isValid, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.preferenceKey)
        return true
    }

    func resolvedPlacement(width: Int, height: Int) -> Placement {
        placement == .automatic ? (width >= height ? .right : .bottom) : placement
    }

    /// Actual usable bounds, expressed in integral local points, not remote output pixels.
    /// Fall back to the unchanged fullscreen surface if either pane would be too small.
    /// Whether the battery is before the video, and which axis the divider follows.
    func divider(width: Int, height: Int) -> (horizontal: Bool, reversed: Bool) {
        let resolved = resolvedPlacement(width: width, height: height)
        return (resolved == .right || resolved == .left, resolved == .left || resolved == .top)
    }

    func layout(width: Int, height: Int) -> DerPlayDisplayLayout? {
        guard enabled, isValid, (1...16384).contains(width), (1...16384).contains(height) else { return nil }
        if usesFreeLayout {
            guard let custom = customLayout(portrait: height > width) else { return nil }
            return Self.projectCustom(custom, width: width, height: height)
        }
        let (side, reversed) = divider(width: width, height: height)
        let split = (side ? width : height) * carPlayPercent / 100
        let primary = DerPlayDisplayLayout.Region(id: "carPlay", role: .carPlay, x: side && reversed ? width - split : 0, y: !side && reversed ? height - split : 0,
            width: side ? split : width, height: side ? height : split)
        let battery = DerPlayDisplayLayout.Region(id: "battery", role: .battery, x: side && !reversed ? split : 0, y: !side && !reversed ? split : 0,
            width: side ? width - split : width, height: side ? height : height - split)
        guard primary.width >= 160, primary.height >= 100, battery.width >= 96, battery.height >= 64 else { return nil }
        return try? DerPlayDisplayLayout(canvas: .init(width: width, height: height), regions: [primary, battery])
    }

    /// Shared by drag and accessibility slider. NaN/infinite input does not change the draft.
    mutating func setDividerPosition(fraction: Double, width: Int, height: Int) {
        guard fraction.isFinite else { return }
        setSplit(fraction: divider(width: width, height: height).reversed ? 1 - fraction : fraction)
    }

    mutating func setSplit(fraction: Double) {
        guard fraction.isFinite else { return }
        let bounded = min(0.8, max(0.6, fraction))
        carPlayPercent = Int((bounded * 100).rounded())
    }
}

/// A separate user-named library; saving a preset never activates its layout.
struct DerPlayNamedLayoutLibrary: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        let id: UUID
        let name: String
        let profile: DerPlayLocalLayoutProfile
    }
    static let preferenceKey = "derplay.localFullscreenLayout.library.v1"
    static let limit = 16
    private(set) var entries: [Entry] = []

    private static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 40 && name == normalizedName(name) &&
            name.rangeOfCharacter(from: .controlCharacters) == nil
    }
    var isValid: Bool {
        entries.count <= Self.limit && Set(entries.map(\.id)).count == entries.count &&
            Set(entries.map { $0.name.lowercased() }).count == entries.count &&
            entries.allSatisfy { Self.validName($0.name) && $0.profile.isValid }
    }
    func canAdd(name: String, profile: DerPlayLocalLayoutProfile) -> Bool {
        let name = Self.normalizedName(name)
        return isValid && entries.count < Self.limit && Self.validName(name) && profile.isValid &&
            !entries.contains { $0.name.lowercased() == name.lowercased() }
    }
    @discardableResult
    mutating func add(name: String, profile: DerPlayLocalLayoutProfile) -> Bool {
        guard canAdd(name: name, profile: profile) else { return false }
        entries.append(Entry(id: UUID(), name: Self.normalizedName(name), profile: profile))
        return true
    }
    @discardableResult
    mutating func remove(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return true
    }
    // nil distinguishes damaged/unknown storage from a new empty library.
    static func load(defaults: UserDefaults = .standard) -> Self? {
        guard let stored = defaults.object(forKey: preferenceKey) else { return Self() }
        guard let data = stored as? Data, let decoded = try? JSONDecoder().decode(Self.self, from: data),
              decoded.isValid else { return nil }
        return decoded
    }
    @discardableResult
    func save(defaults: UserDefaults = .standard) -> Bool {
        guard isValid, Self.load(defaults: defaults) != nil,
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.preferenceKey)
        return true
    }
}

/// Editor transaction state, not persisted until a successful explicit save.
struct DerPlayLocalLayoutDraft: Equatable {
    private var currentProfile: DerPlayLocalLayoutProfile
    private var undoHistory: [DerPlayLocalLayoutProfile] = []
    private var redoHistory: [DerPlayLocalLayoutProfile] = []
    private static let historyLimit = 64
    var profile: DerPlayLocalLayoutProfile {
        get { currentProfile }
        set {
            guard newValue != currentProfile else { return }
            undoHistory.append(currentProfile)
            if undoHistory.count > Self.historyLimit { undoHistory.removeFirst() }
            currentProfile = newValue
            redoHistory.removeAll()
        }
    }
    var canUndo: Bool { !undoHistory.isEmpty }
    var canRedo: Bool { !redoHistory.isEmpty }
    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = undoHistory.popLast() else { return false }
        redoHistory.append(currentProfile)
        currentProfile = previous
        return true
    }
    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoHistory.popLast() else { return false }
        undoHistory.append(currentProfile)
        currentProfile = next
        return true
    }
    private(set) var savedProfile: DerPlayLocalLayoutProfile
    private(set) var didSave = false

    init(profile: DerPlayLocalLayoutProfile) {
        currentProfile = profile
        savedProfile = profile
    }

    var hasUnsavedChanges: Bool { profile != savedProfile }
    var showsSaved: Bool { didSave && !hasUnsavedChanges }

    /// Discard only unsaved editor changes, without writing preferences.
    mutating func discardChanges() {
        currentProfile = savedProfile
        undoHistory.removeAll()
        redoHistory.removeAll()
    }

    @discardableResult
    mutating func save(defaults: UserDefaults = .standard) -> Bool {
        guard profile.save(defaults: defaults) else { return false }
        savedProfile = profile
        undoHistory.removeAll()
        redoHistory.removeAll()
        didSave = true
        return true
    }
}

/// Device-specific preview dimensions; the rotated preview is an estimate until UIKit lays out the actual safe area.
struct DerPlayLocalPreviewCanvas: Equatable {
    let shortSide: Int
    let longSide: Int

    init(width: Double, height: Double) {
        if width.isFinite, height.isFinite, width >= 160, height >= 160, width <= 16384, height <= 16384 {
            shortSide = Int(min(width, height))
            longSide = Int(max(width, height))
        } else {
            shortSide = 390; longSide = 844
        }
    }
    func dimensions(portrait: Bool) -> (width: Int, height: Int) {
        portrait ? (shortSide, longSide) : (longSide, shortSide)
    }
}

/// Narrow battery panes need one column, while larger panes can show multiple fields per row.
/// Retain configured field order and every field; scroll only if the real content cannot fit.
enum DerPlayBatterySummaryLayout {
    static func fields<Field: Hashable>(configured: [Field], fallback: [Field], charge: Field, chargeOnly: Bool) -> [Field] {
        if chargeOnly { return [charge] }
        var seen = Set<Field>()
        let ordered = (configured.isEmpty ? fallback : configured).filter { seen.insert($0).inserted }
        return Array(ordered.prefix(6))
    }

    static func columns(width: Double, accessibility: Bool) -> Int {
        guard width.isFinite, width >= 220, !accessibility else { return 1 }
        return 2
    }
}

/// Convert view-point drag distances to the existing normalized thousandths.
/// Reject invalid geometry before division or integer conversion.
struct DerPlayLocalDragDelta: Equatable {
    let x: Int
    let y: Int
    init?(translationX: Double, translationY: Double, width: Double, height: Double, clampingToCanvas: Bool = false) {
        guard translationX.isFinite, translationY.isFinite, width.isFinite, height.isFinite,
              width > 0, height > 0 else { return nil }
        // Clamp a real drag before dividing, so dragging past the preview never snaps back.
        // Strict callers still reject a translation outside the normalized canvas.
        let tx = clampingToCanvas ? min(width, max(-width, translationX)) : translationX
        let ty = clampingToCanvas ? min(height, max(-height, translationY)) : translationY
        let dx = tx / width * 1000
        let dy = ty / height * 1000
        guard dx.isFinite, dy.isFinite, abs(dx) <= 1000, abs(dy) <= 1000 else { return nil }
        x = Int(dx.rounded()); y = Int(dy.rounded())
    }
}

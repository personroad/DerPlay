import Foundation

/// Part of the output frame where CarPlay draws its interface, given as margins in output pixels.
/// The rest of the frame stays black. Useful when an instrument shows only part of the stream,
/// e.g. a custom dashboard layout that crops the middle of a wider frame.
public struct DisplayViewArea: Equatable {
    public var left = 0
    public var right = 0
    public var top = 0
    public var bottom = 0

    public init(left: Int = 0, right: Int = 0, top: Int = 0, bottom: Int = 0) {
        self.left = left; self.right = right; self.top = top; self.bottom = bottom
    }

    public static let full = DisplayViewArea()
    /// CarPlay needs at least 320 points on each side (see the Tailing output); keep that much.
    public static let minimumSide = 320

    public var isFull: Bool { self == .full }

    public struct Rect: Equatable {
        public let x: Int, y: Int, width: Int, height: Int
        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    /// The drawable area inside a `width`×`height` frame. Margins are clamped so the area keeps
    /// at least `minimumSide` (or the whole frame when it is smaller) and even dimensions.
    public func rect(width: Int, height: Int) -> Rect {
        if isFull { return Rect(x: 0, y: 0, width: width, height: height) }
        func fit(_ start: Int, _ end: Int, _ total: Int) -> (Int, Int) {
            let room = max(0, total - min(Self.minimumSide, total))
            let start = min(max(0, start), room) & ~1
            let end = min(max(0, end), room - start)
            return (start, (total - start - end) & ~1)
        }
        let (x, w) = fit(left, right, width)
        let (y, h) = fit(top, bottom, height)
        return Rect(x: x, y: y, width: w, height: h)
    }

    // Persisted output ID for the 800X Hard instrument, whose own bar covers the bottom 30 pixels.
    private static let kove800XHardOutputID = 46
    private static let cfmoto800NKAdvancedOutputID = 67
    private static func key(_ output: Int, instrument: String?) -> String {
        "carPlayViewArea.\(output)" + (instrument.map { "." + $0 } ?? "")
    }
    private static func defaultArea(output: Int) -> DisplayViewArea {
        switch output {
        case kove800XHardOutputID: return DisplayViewArea(bottom: 30)
        case cfmoto800NKAdvancedOutputID: return DisplayViewArea(top: 22)
        default: return .full
        }
    }

    // Extend the existing output-scoped record, not a parallel geometry store.
    // Legacy four margins remain readable. Extended records bind pixel overrides
    // to the exact raster on which the user edited them.
    public struct ProtocolOverride: Equatable {
        public let width: Int, height: Int
        public let safeArea: Rect?
        public let drawOutside: Bool?
        // R518 explicit local intent. Never infer this from ordinary Safe Area coordinates.
        public var sharedWallpaper = false
        public init(width: Int, height: Int, safeArea: Rect?, drawOutside: Bool?, sharedWallpaper: Bool = false) {
            self.width = width; self.height = height; self.safeArea = safeArea
            self.drawOutside = drawOutside; self.sharedWallpaper = sharedWallpaper
        }

        public func isApplicable(to area: DisplayViewArea, width: Int, height: Int) -> Bool {
            guard self.width == width, self.height == height,
                  (1...16384).contains(width), (1...16384).contains(height),
                  safeArea != nil || drawOutside != nil else { return false }
            guard let safe = safeArea else { return !sharedWallpaper }
            let view = area.rect(width: width, height: height)
            if sharedWallpaper {
                guard area.isFull, drawOutside == true,
                      safe.width >= 320, safe.width <= width, safe.height >= 320, safe.height <= height,
                      ((safe.y == 0 && safe.height == height && safe.width < width && (safe.x == 0 || safe.x == width - safe.width)) ||
                       (safe.x == 0 && safe.width == width && safe.height < height && (safe.y == 0 || safe.y == height - safe.height))) else { return false }
            }
            return safe.width >= 320 && safe.height >= 320 &&
                safe.x >= view.x && safe.y >= view.y && safe.x <= view.x + view.width && safe.y <= view.y + view.height &&
                safe.width <= view.x + view.width - safe.x && safe.height <= view.y + view.height - safe.y
        }
    }
    // R518 independent physical-pixel split. This is an alternate record in the
    // existing output-scoped store, never a protocol margin or a second store.
    /// Explicit R518 physical layout is an alternative to the adaptive preset,
    /// stored under the same output-scoped key. No encoded-raster coordinates.
    public struct LocalRegions: Equatable {
        public let width: Int, height: Int
        public let main: Rect, battery: Rect
        public let status: Rect?
        public init(width: Int, height: Int, main: Rect, battery: Rect, status: Rect?) {
            self.width = width; self.height = height; self.main = main; self.battery = battery; self.status = status
        }
        public var valid: Bool {
            guard (1...16384).contains(width), (1...16384).contains(height) else { return false }
            let all = [main, battery] + [status].compactMap { $0 }
            guard all.allSatisfy({ $0.x >= 0 && $0.y >= 0 && $0.width > 0 && $0.height > 0 &&
                $0.x <= width && $0.y <= height && $0.width <= width - $0.x && $0.height <= height - $0.y }) else { return false }
            for i in all.indices { for j in all.indices where j > i {
                let a = all[i], b = all[j]
                guard a.x + a.width <= b.x || b.x + b.width <= a.x || a.y + a.height <= b.y || b.y + b.height <= a.y else { return false }
            } }
            return true
        }
    }
    public struct LocalSplit: Equatable {
        public let side: Int, percent: Int
        public let details: Bool
        public var regions: LocalRegions? = nil
        public init(side: Int, percent: Int, details: Bool, regions: LocalRegions? = nil) {
            self.side = side; self.percent = percent; self.details = details; self.regions = regions
        }
        public var valid: Bool { (1...4).contains(side) && [25, 33, 50].contains(percent) && (regions?.valid ?? true) }
    }
    public struct Settings: Equatable {
        public let area: DisplayViewArea
        public var protocolOverride: ProtocolOverride? = nil
        public var localSplit: LocalSplit? = nil
        public init(area: DisplayViewArea, protocolOverride: ProtocolOverride? = nil, localSplit: LocalSplit? = nil) {
            self.area = area; self.protocolOverride = protocolOverride; self.localSplit = localSplit
        }

        public func save(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) {
            if let split = localSplit {
                guard area.isFull, protocolOverride == nil, split.valid else { return }
                var record = [0, 0, 0, 0, split.regions == nil ? -1 : -2, split.side, split.percent, split.details ? 1 : 0]
                if let regions = split.regions {
                    func encode(_ rect: Rect?) -> [Int] { rect.map { [$0.x, $0.y, $0.width, $0.height] } ?? [0, 0, 0, 0] }
                    record += [regions.width, regions.height] + encode(regions.main) + encode(regions.battery) + encode(regions.status)
                }
                defaults.set(record, forKey: DisplayViewArea.key(output, instrument: instrument))
                return
            }
            guard let override = protocolOverride else { area.save(output: output, instrument: instrument, defaults: defaults); return }
            guard override.isApplicable(to: area, width: override.width, height: override.height) else { return }
            let rect = override.safeArea
            var record = [area.left, area.right, area.top, area.bottom, override.width, override.height,
                          rect?.x ?? 0, rect?.y ?? 0, rect?.width ?? 0, rect?.height ?? 0,
                          override.drawOutside.map { $0 ? 1 : 0 } ?? -1]
            if override.sharedWallpaper { record.append(1) }
            defaults.set(record, forKey: DisplayViewArea.key(output, instrument: instrument))
        }
    }

    public static func loadSettings(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) -> Settings {
        let fallback = defaultArea(output: output)
        guard let record = defaults.array(forKey: key(output, instrument: instrument)),
              [4, 8, 11, 12, 22].contains(record.count),
              let margins = Array(record.prefix(4)) as? [Int],
              margins.allSatisfy({ (0...16384).contains($0) }) else { return .init(area: fallback) }
        let area = DisplayViewArea(left: margins[0], right: margins[1], top: margins[2], bottom: margins[3])
        if record.count == 8 || record.count == 22 {
            guard area.isFull, let values = record as? [Int], values[4] == (record.count == 8 ? -1 : -2),
                  (0...1).contains(values[7]) else { return .init(area: fallback) }
            var split = LocalSplit(side: values[5], percent: values[6], details: values[7] == 1)
            if record.count == 22 {
                func rect(_ i: Int) -> Rect { .init(x: values[i], y: values[i+1], width: values[i+2], height: values[i+3]) }
                let status = values[18...21].allSatisfy { $0 == 0 } ? nil : rect(18)
                split.regions = .init(width: values[8], height: values[9], main: rect(10), battery: rect(14), status: status)
            }
            return .init(area: .full, localSplit: split.valid ? split : nil)
        }
        guard record.count >= 11, let values = record as? [Int], (-1...1).contains(values[10]),
              record.count == 11 || values[11] == 1 else { return .init(area: area) }
        let safe: Rect? = values[6...9].allSatisfy { $0 == 0 } ? nil : .init(x: values[6], y: values[7], width: values[8], height: values[9])
        let override = ProtocolOverride(width: values[4], height: values[5], safeArea: safe,
                                        drawOutside: values[10] == -1 ? nil : values[10] == 1, sharedWallpaper: record.count == 12)
        return .init(area: area, protocolOverride: override.isApplicable(to: area, width: override.width, height: override.height) ? override : nil)
    }

    public static func load(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) -> DisplayViewArea {
        loadSettings(output: output, instrument: instrument, defaults: defaults).area
    }

    public func save(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) {
        if self == Self.defaultArea(output: output) {
            defaults.removeObject(forKey: Self.key(output, instrument: instrument))
        } else {
            defaults.set([left, right, top, bottom], forKey: Self.key(output, instrument: instrument))
        }
    }

}

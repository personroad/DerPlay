#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Shared card content and scale for the phone and instrument video.
public struct ANTBMSCardConfiguration: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case charge, voltage, temperature, current, power, cellDelta, capacitySummary, capacity, remaining

        public var title: String {
            switch self {
            case .charge: "电量"
            case .voltage: "总压"
            case .temperature: "最高温度"
            case .current: "电流"
            case .power: "功率"
            case .cellDelta: "单体压差"
            case .capacitySummary: "剩余 / 总容量"
            case .capacity: "总容量"
            case .remaining: "剩余容量"
            }
        }

        public func text(_ reading: ANTBMSReading) -> String {
            if self == .capacity || self == .remaining {
                guard reading.available.contains(rawValue) else { return "--Ah" }
                return String(format: "%.2fAh", self == .capacity ? reading.capacityAh : reading.remainingAh)
            }
            if [.charge, .voltage, .current, .power].contains(self), !reading.available.contains(rawValue) {
                return self == .charge ? "--%" : self == .voltage ? "--V" : self == .current ? "--A" : "--W"
            }
            switch self {
            case .charge: return "\(reading.stateOfCharge)%"
            case .voltage: return String(format: "%.2fV", reading.voltage)
            case .temperature: return reading.maximumTemperature.map { String(format: "%.0f°C", $0) } ?? "--°C"
            case .current: return String(format: "%+.1fA", reading.current)
            case .power: return "\(reading.power)W"
            case .capacity, .remaining: return "--Ah" // Handled above with explicit availability.
            case .cellDelta: return "压差 " + (reading.cellDelta.map { String(format: "%.0fmV", $0 * 1000) } ?? "--mV")
            case .capacitySummary:
                // ANT BMS already parses capacityAh (total) and remainingAh
                // (current) from the protocol. Show remaining/total in the
                // compact form requested for the dashboard card.
                // ANT 协议已解析总容量 capacityAh 与当前容量 remainingAh；
                // 按小程序样式显示「当前/总容量」，例如 116.79/210.0A。
                guard reading.available.contains("capacity"),
                      reading.available.contains("remaining") else { return "--/--Ah" }
                return String(format: "%.2f/%.1fAh", reading.remainingAh, reading.capacityAh)
            }
        }
    }

    public enum Size: Int, CaseIterable, Sendable {
        case small, medium, large
        public var title: String { ["小", "中", "大"][rawValue] }
        /// Both compositors use this fraction of their video width.
        public var widthFraction: Double { [0.36, 0.46, 0.58][rawValue] }
    }

    /// Keep the two original right-side values so existing preferences migrate.
    public enum Position: Int, CaseIterable, Sendable {
        case topRight, bottomRight, topLeft, bottomLeft
        public var title: String { ["右上角", "右下角", "左上角", "左下角"][rawValue] }
        public var isAtTop: Bool { self == .topRight || self == .topLeft }
        public var isAtRight: Bool { self == .topRight || self == .bottomRight }
    }

    public enum Background: Int, CaseIterable, Sendable {
        case light, standard, opaque
        public var title: String { ["轻透", "标准", "不透明"][rawValue] }
        public var opacity: Double { [0.45, 0.86, 1][rawValue] }
    }

    public enum Mode: Int, CaseIterable, Sendable {
        case automatic, custom
        public var title: String { self == .automatic ? "自动推荐" : "自定义" }
    }
    public enum Style: Int, CaseIterable, Sendable {
        case classic, prominent, vertical
        public var title: String { ["经典两行", "大字卡片", CWL("竖版卡片")][rawValue] }
    }
    public enum LossDisplay: Int, CaseIterable, Sendable {
        case compact, hidden, legacy
        public var title: String {
            switch self {
            case .compact: "紧凑提示"
            case .hidden: "隐藏卡片"
            case .legacy: "连接状态"
            }
        }
    }
    public enum Scene: String, CaseIterable, Sendable {
        case riding, monitoring, charging
        public var title: String {
            switch self { case .riding: "骑行简洁"; case .monitoring: "电池监测"; case .charging: "充电" }
        }
        public var fields: [Field] {
            switch self {
            case .riding: [.charge, .voltage, .power]
            case .monitoring: [.charge, .voltage, .temperature, .cellDelta]
            case .charging: [.charge, .current, .power, .temperature, .capacity, .remaining]
            }
        }
    }
    public struct Anchor: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) {
            self.x = x.isFinite ? min(1, max(0, x)) : 0.5
            self.y = y.isFinite ? min(1, max(0, y)) : 0.5
        }
    }
    /// Optional limits, relative to the available output area; old presets are unchanged.
    public struct CustomSize: Equatable, Sendable {
        public static let percentages = Array(stride(from: 20, through: 100, by: 5))
        public let widthPercent: Int
        public let heightPercent: Int
        public init?(widthPercent: Int, heightPercent: Int) {
            guard Self.percentages.contains(widthPercent), Self.percentages.contains(heightPercent) else { return nil }
            self.widthPercent = widthPercent; self.heightPercent = heightPercent
        }
        public init?(saved: [Int]) {
            guard saved.count == 2 else { return nil }
            self.init(widthPercent: saved[0], heightPercent: saved[1])
        }
        public var saved: [Int] { [widthPercent, heightPercent] }
    }
    /// Independent local placement; never changes the instrument or floating-card anchor.
    public enum ReservedPosition: Int, CaseIterable, Sendable {
        case center, topLeft, topRight, bottomLeft, bottomRight
        public var title: String { ["居中", "左上", "右上", "左下", "右下"][rawValue] }
        public var anchor: Anchor {
            switch self {
            case .center: .init(x: 0.5, y: 0.5)
            case .topLeft: .init(x: 0, y: 0)
            case .topRight: .init(x: 1, y: 0)
            case .bottomLeft: .init(x: 0, y: 1)
            case .bottomRight: .init(x: 1, y: 1)
            }
        }
    }
    /// Optional independent status region; local presentation only.
    public var reservedStatusEnabled: Bool
    public struct ReservedRegions: Equatable {
        public let battery: CGRect
        public let status: CGRect?
    }
    /// R518 divides a reserved strip perpendicular to the main split, with
    /// one third for status. Keep R32 behavior if the safe strip is too small.
    public func reservedRegions(in strip: CGRect, vertical: Bool) -> ReservedRegions? {
        guard [strip.minX, strip.minY, strip.maxX, strip.maxY, strip.width, strip.height].allSatisfy({ $0.isFinite }),
              strip.width >= 44, strip.height >= 44 else { return nil }
        let length = vertical ? strip.height : strip.width
        guard reservedStatusEnabled, length >= 88 else { return .init(battery: strip, status: nil) }
        let statusLength = max(44, floor(length / 3))
        let batteryLength = length - statusLength
        let battery = CGRect(x: strip.minX, y: strip.minY,
                             width: vertical ? strip.width : batteryLength,
                             height: vertical ? batteryLength : strip.height)
        let status = CGRect(x: vertical ? strip.minX : strip.minX + batteryLength,
                            y: vertical ? strip.minY + batteryLength : strip.minY,
                            width: vertical ? strip.width : statusLength,
                            height: vertical ? statusLength : strip.height)
        return .init(battery: battery, status: status)
    }
    public var reservedPosition: ReservedPosition
    /// Free placement is scoped to the local reserved strip, not the floating card.
    public var reservedCustomAnchor: Anchor?
    public var reservedAnchor: Anchor { reservedCustomAnchor ?? reservedPosition.anchor }
    public mutating func snapReserved(to position: ReservedPosition) {
        reservedPosition = position; reservedCustomAnchor = nil
    }
    /// Convert a proposed panel origin to normalized travel, preserving the
    /// previous coordinate on an axis with no travel. Never divide by zero.
    public func reservedAnchor(in bounds: CGRect, proposedOrigin: CGPoint) -> Anchor? {
        guard customSize != nil, proposedOrigin.x.isFinite, proposedOrigin.y.isFinite,
              let frame = reservedPanelFrame(in: bounds) else { return nil }
        let dx = bounds.width - frame.width, dy = bounds.height - frame.height
        return Anchor(x: dx > 0 ? Double((proposedOrigin.x - bounds.minX) / dx) : reservedAnchor.x,
                      y: dy > 0 ? Double((proposedOrigin.y - bounds.minY) / dy) : reservedAnchor.y)
    }
    public var customSize: CustomSize?
    public var style: Style
    public var lossDisplay: LossDisplay
    public var customAnchor: Anchor?
    public var anchor: Anchor {
        customAnchor ?? Anchor(x: position.isAtRight ? 1 : 0, y: position.isAtTop ? 0 : 1)
    }
    /// Top-left coordinates shared by settings and video; position is a fraction of available travel.
    public func overlayFrame(in bounds: CGRect, imageSize: CGSize) -> CGRect {
        guard [bounds.minX, bounds.minY, bounds.width, bounds.height, imageSize.width, imageSize.height].allSatisfy({ $0.isFinite }),
              bounds.width > 0, bounds.height > 0, imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let margin = min(max(6, bounds.width * 0.007), min(bounds.width, bounds.height) / 4)
        let presetWidth = style == .vertical
            ? min(bounds.width * [0.14, 0.17, 0.21][size.rawValue], bounds.height * 0.32)
            : bounds.width * CGFloat(size.widthFraction)
        let widthLimit = customSize.map { bounds.width * CGFloat($0.widthPercent) / 100 } ?? presetWidth
        let heightLimit = customSize.map { bounds.height * CGFloat($0.heightPercent) / 100 } ?? bounds.height
        let scale = min(widthLimit / imageSize.width,
                        min(heightLimit, bounds.height - 2 * margin) / imageSize.height,
                        (bounds.width - 2 * margin) / imageSize.width)
        let width = imageSize.width * scale, height = imageSize.height * scale
        return CGRect(x: bounds.minX + margin + (bounds.width - 2 * margin - width) * CGFloat(anchor.x),
                      y: bounds.minY + margin + (bounds.height - 2 * margin - height) * CGFloat(anchor.y),
                      width: width, height: height)
    }
    /// Local text reflows in the custom rectangle, rather than stretching a bitmap.
    /// The preset behavior remains the entire safe reserved strip.
    public func reservedPanelFrame(in bounds: CGRect) -> CGRect? {
        guard [bounds.minX, bounds.minY, bounds.width, bounds.height].allSatisfy({ $0.isFinite }),
              bounds.width >= 44, bounds.height >= 44 else { return nil }
        guard let customSize else { return bounds }
        let width = max(44, bounds.width * CGFloat(customSize.widthPercent) / 100)
        let height = max(44, bounds.height * CGFloat(customSize.heightPercent) / 100)
        return CGRect(x: bounds.minX + (bounds.width - width) * CGFloat(reservedAnchor.x),
                      y: bounds.minY + (bounds.height - height) * CGFloat(reservedAnchor.y), width: width, height: height)
    }
    public mutating func useNinebotCorner() {
        style = .vertical; size = .medium; customSize = nil
        snap(to: .bottomRight)
    }
    public mutating func snap(to position: Position) { self.position = position; customAnchor = nil }
    public mutating func apply(_ scene: Scene) {
        fields = scene.fields; mode = .custom; style = .prominent
    }
    public var mode: Mode
    public static let legacyFields: [Field] = [.charge, .voltage, .temperature, .current, .power, .cellDelta]
    public static let compactFields: [Field] = [.charge, .voltage, .cellDelta]
    public private(set) var fields: [Field]
    public var size: Size
    public var position: Position
    public var background: Background

    /// Missing/invalid saved preferences preserve the original six-field card.
    public init(savedFields: [String]? = nil, sizeRawValue: Int? = nil,
                positionRawValue: Int? = nil, backgroundRawValue: Int? = nil, modeRawValue: Int? = nil,
                styleRawValue: Int? = nil, lossDisplayRawValue: Int? = nil,
                anchorX: Double? = nil, anchorY: Double? = nil, customSizeSaved: [Int]? = nil,
                reservedPositionRawValue: Int? = nil, reservedAnchorSaved: [Double]? = nil, reservedStatusEnabled: Bool = false) {
        self.reservedStatusEnabled = reservedStatusEnabled
        reservedPosition = reservedPositionRawValue.flatMap(ReservedPosition.init(rawValue:)) ?? .center
        if let values = reservedAnchorSaved, values.count == 2,
           values.allSatisfy({ $0.isFinite && (0...1).contains($0) }) {
            reservedCustomAnchor = Anchor(x: values[0], y: values[1])
        } else { reservedCustomAnchor = nil }
        customSize = customSizeSaved.flatMap(CustomSize.init(saved:))
        style = styleRawValue.flatMap(Style.init(rawValue:)) ?? .classic
        lossDisplay = lossDisplayRawValue.flatMap(LossDisplay.init(rawValue:)) ?? .legacy
        if let anchorX, let anchorY, anchorX.isFinite, anchorY.isFinite {
            customAnchor = Anchor(x: anchorX, y: anchorY)
        } else { customAnchor = nil }
        mode = modeRawValue.flatMap(Mode.init(rawValue:)) ?? .custom
        var seen = Set<Field>()
        let normalized = (savedFields?.compactMap(Field.init(rawValue:)) ?? Self.legacyFields)
            .filter { seen.insert($0).inserted }
        fields = normalized.isEmpty ? Self.legacyFields : normalized
        size = sizeRawValue.flatMap(Size.init(rawValue:)) ?? .medium
        position = positionRawValue.flatMap(Position.init(rawValue:)) ?? .topRight
        background = backgroundRawValue.flatMap(Background.init(rawValue:)) ?? .standard
    }

    /// R518 local panel rows: details reveal all supported field slots, preserving
    /// the upstream missing-value formatter and family-specific header.
    public func localRows(for reading: ANTBMSReading, details: Bool = false) -> [String] {
        let selected = details ? Field.allCases : fields
        let header = reading.family.shortName + " BMS" + (details ? " · 详情" : "") + (reading.hasAlarm ? " · 告警" : "")
        return [header] + selected.map { field in
            field == .cellDelta ? field.text(reading) : "\(field.title)  \(field.text(reading))"
        }
    }

    /// Resolve a temporary render layout without changing the saved custom fields.
    public func resolving(recommendedFields: [Field]) -> Self {
        guard mode == .automatic, !recommendedFields.isEmpty else { return self }
        var result = self
        result.fields = recommendedFields
        return result
    }

    /// Keep at least one metric visible, preserving the user's preferred order.
    @discardableResult
    public mutating func set(_ field: Field, visible: Bool) -> Bool {
        if !visible, fields == [field] { return false }
        mode = .custom
        if visible {
            if !fields.contains(field) { fields.append(field) }
        } else { fields.removeAll { $0 == field } }
        return true
    }

    public mutating func move(_ field: Field, to destination: Int) {
        guard let index = fields.firstIndex(of: field), fields.indices.contains(destination) else { return }
        mode = .custom
        fields.remove(at: index)
        fields.insert(field, at: destination)
    }

    public func lines(for reading: ANTBMSReading) -> [String] {
        let tokens = fields.map { $0.text(reading) }
        let split = tokens.count <= 3 ? tokens.count : (tokens.count + 1) / 2
        var lines = [reading.family.shortName + "  " + tokens.prefix(split).joined(separator: "  ")]
        if reading.hasAlarm { lines[0] += " · 告警" }
        if split < tokens.count { lines.append(tokens.dropFirst(split).joined(separator: "  ")) }
        return lines
    }
}

/// R518 status panel adapted to the upstream per-field availability evidence.
public struct ANTBMSStatusPanel: Equatable {
    public enum State: Equatable { case unavailable, unknown, reportedClear, reportedAlarm }
    public let state: State
    public let lines: [String]
    public init(reading: ANTBMSReading?) {
        guard let reading else {
            state = .unavailable; lines = ["无实时数据"]; return
        }
        let protection = reading.available.contains("protection")
        let warnings = reading.available.contains("warnings")
        let alarm = (protection && reading.protectionBits != 0) || (warnings && reading.alarmBits != 0)
        state = alarm ? .reportedAlarm : (protection && warnings ? .reportedClear : .unknown)
        let title = alarm ? "BMS 报告告警" : (state == .reportedClear ? "BMS 未报告告警" : "状态未知")
        lines = [title,
                 protection ? String(format: "保护 0x%llX", reading.protectionBits) : "保护 --",
                 warnings ? String(format: "告警 0x%llX", reading.alarmBits) : "告警 --"]
    }
}

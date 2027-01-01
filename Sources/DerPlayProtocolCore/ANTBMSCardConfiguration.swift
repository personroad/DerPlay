#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Shared battery metric selection and formatting; no projection overlay geometry.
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

    public enum Mode: Int, CaseIterable, Sendable {
        case automatic, custom
        public var title: String { self == .automatic ? "自动推荐" : "自定义" }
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
    public var mode: Mode
    public static let legacyFields: [Field] = [.charge, .voltage, .temperature, .current, .power, .cellDelta]
    public static let compactFields: [Field] = [.charge, .voltage, .cellDelta]
    public private(set) var fields: [Field]
    public init(savedFields: [String]? = nil, modeRawValue: Int? = nil) {
        mode = modeRawValue.flatMap(Mode.init(rawValue:)) ?? .custom
        var seen = Set<Field>()
        let normalized = (savedFields?.compactMap(Field.init(rawValue:)) ?? Self.legacyFields)
            .filter { seen.insert($0).inserted }
        fields = normalized.isEmpty ? Self.legacyFields : normalized
    }

    public mutating func apply(_ scene: Scene) {
        fields = scene.fields; mode = .custom
    }

    /// Battery data rows: details reveal all supported field slots, preserving
    /// the upstream missing-value formatter and family-specific header.
    public func localRows(for reading: ANTBMSReading, details: Bool = false) -> [String] {
        let selected = details ? Field.allCases : fields
        let header = reading.family.shortName + " BMS" + (details ? " · 详情" : "") + (reading.hasAlarm ? " · 告警" : "")
        return [header] + selected.map { field in
            field == .cellDelta ? field.text(reading) : "\(field.title)  \(field.text(reading))"
        }
    }

    /// Resolve recommended data fields without changing the saved custom fields.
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

/// Battery alarm summary based on upstream per-field availability evidence.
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

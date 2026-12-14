import Foundation
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif

/// Stable DerPlay-owned profile identifiers. Raw values intentionally match the
/// historical MotorcycleProfile raw strings persisted by existing installations.
public enum DerPlayVehicleProfileID: String, CaseIterable, Codable, Sendable {
    case easyConnGeneric
    case easyConnGenericLegacy
    case easyConnGenericAuto
    case automotiveEasyConn
}

/// PXC policy expressed without depending on CarWithin's app-local CfmotoProfile
/// or PxcConnection types. The AppHost translates this value at the composition edge.
public struct DerPlayPXCProfilePolicy: Equatable, Sendable {
    public enum Variant: String, Sendable {
        case standard
        case easyConnLegacy
    }

    public let variant: Variant
    public let bitrate: Int
    public let negotiatedFPSLimit: Int?
    public let automaticBikeProfile: Bool
    public let usesOpenCfMotoCore: Bool
    public let discoversEasyConn: Bool

    public init(
        variant: Variant = .standard,
        bitrate: Int,
        negotiatedFPSLimit: Int? = nil,
        automaticBikeProfile: Bool,
        usesOpenCfMotoCore: Bool = true,
        discoversEasyConn: Bool = true
    ) {
        self.variant = variant
        self.bitrate = bitrate
        self.negotiatedFPSLimit = negotiatedFPSLimit
        self.automaticBikeProfile = automaticBikeProfile
        self.usesOpenCfMotoCore = usesOpenCfMotoCore
        self.discoversEasyConn = discoversEasyConn
    }
}

/// Product-owned metadata for the four DerPlay-added EasyConn modes.
/// CarWithin's named vehicle profiles remain upstream-owned and are not duplicated here.
public struct DerPlayVehicleProfileDefinition: Equatable, Sendable {
    public let id: DerPlayVehicleProfileID
    public let title: String
    public let detail: String
    public let instructions: String
    public let width: Int
    public let height: Int
    public let fps: Int
    public let isExperimental: Bool
    public let pxcPolicy: DerPlayPXCProfilePolicy

    public init(
        id: DerPlayVehicleProfileID,
        title: String,
        detail: String,
        instructions: String,
        width: Int,
        height: Int,
        fps: Int,
        isExperimental: Bool = true,
        pxcPolicy: DerPlayPXCProfilePolicy
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.instructions = instructions
        self.width = width
        self.height = height
        self.fps = fps
        self.isExperimental = isExperimental
        self.pxcPolicy = pxcPolicy
    }
}

/// Single source of truth for DerPlay-owned EasyConn profile metadata.
public enum DerPlayVehicleProfileCatalog {
    public static let definitions: [DerPlayVehicleProfileDefinition] = [
        .init(
            id: .easyConnGeneric,
            title: "亿连 PXC",
            detail: "OpenCfMoto PXC Core · CLIENT_INFO 自动选车型 · H.264 · 自适应码率",
            instructions: genericInstructions,
            width: 800, height: 480, fps: 30,
            pxcPolicy: .init(bitrate: 3_000_000, negotiatedFPSLimit: 30, automaticBikeProfile: true)
        ),
        .init(
            id: .easyConnGenericLegacy,
            title: "亿连 Legacy",
            detail: "Legacy · H.264 · 协商尺寸 · 30 FPS / 6 Mbps",
            instructions: genericInstructions,
            width: 800, height: 480, fps: 30,
            pxcPolicy: .init(variant: .easyConnLegacy, bitrate: 6_000_000, automaticBikeProfile: false)
        ),
        .init(
            id: .easyConnGenericAuto,
            title: "亿连自动识别",
            detail: "OpenCfMoto 自动识别 · H.264 · 协商尺寸 · 30 FPS / 6 Mbps",
            instructions: genericInstructions,
            width: 800, height: 480, fps: 30,
            pxcPolicy: .init(variant: .easyConnLegacy, bitrate: 6_000_000, automaticBikeProfile: true)
        ),
        .init(
            id: .automotiveEasyConn,
            title: AutomotiveEasyConnAdapter.title,
            detail: AutomotiveEasyConnAdapter.detail,
            instructions: AutomotiveEasyConnAdapter.instructions,
            width: 800, height: 480, fps: 30,
            pxcPolicy: .init(bitrate: 4_000_000, negotiatedFPSLimit: 30, automaticBikeProfile: true)
        )
    ]

    private static let genericInstructions = "实验：停车后退出官方投屏，加入仪表 Wi-Fi，打开仪表互联页。已知车型优先用原专用档。PXC 与自动识别档复用 OpenCfMoto 的 Bonjour、网关/端口探测和 CLIENT_INFO 车型评分；Legacy 档固定使用 legacy profile。自动发现不代表识别成功。初始 CarPlay 画布默认 800×480，可在画面设置调整；输出按仪表协商；声音与操作仍走手机或蓝牙。失败请停止后切换档位并导出日志。"

    public static func definition(for rawValue: String) -> DerPlayVehicleProfileDefinition? {
        guard let id = DerPlayVehicleProfileID(rawValue: rawValue) else { return nil }
        return definitions.first { $0.id == id }
    }

    public static func definition(for id: DerPlayVehicleProfileID) -> DerPlayVehicleProfileDefinition? {
        definitions.first { $0.id == id }
    }
}

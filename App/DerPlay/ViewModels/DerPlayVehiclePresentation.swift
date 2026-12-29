import Foundation

/// Read-only shell presentation of upstream Ninebot phase. Unknown future phases
/// remain unknown, rather than being inferred as connected or disconnected.
enum DerPlayVehicleSessionPresentation {
    static func titleKey(phase: String?, hasPairing: Bool) -> String? {
        guard hasPairing, let phase else { return nil }
        switch phase {
        case "idle": return "车辆会话未启动"
        case "scanning": return "正在查找车辆"
        case "connecting", "discovering", "preparing": return "正在连接车辆"
        case "needsPairing", "pairing": return "等待车辆配对"
        case "authenticating": return "正在认证车辆"
        case "starting": return "等待车机确认导航"
        case "active": return "导航已确认"
        case "reconnecting": return "正在重新连接车辆"
        case "stopping": return "正在结束车辆会话"
        case "unavailable": return "蓝牙暂不可用"
        case "failed": return "车辆会话失败"
        default: return nil
        }
    }
}

// A configured instrument is not proof that it is connected. No telemetry is synthesized.
struct DerPlayVehiclePresentation: Equatable {
    let profileName: String
    let pairedName: String?
    let sessionTitleKey: String?

    static func make(instrumentMode: Bool, remoteMode: Bool, profileName: String,
                     pairingEnabled: Bool, pairedName: String?, phase: String?) -> Self? {
        guard instrumentMode, !remoteMode, !profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let pairing = pairingEnabled ? pairedName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } : nil
        // The configured profile alone is not vehicle information. The current
        // card has no telemetry input; show it only for a real pairing.
        guard let pairing else { return nil }
        return Self(profileName: profileName, pairedName: pairing,
                    sessionTitleKey: DerPlayVehicleSessionPresentation.titleKey(phase: phase, hasPairing: true))
    }
}

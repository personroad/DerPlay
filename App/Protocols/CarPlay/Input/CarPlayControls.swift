import Foundation

#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif

// Preserve the existing app-facing name and localization without duplicating IDs.
typealias CarPlayControl = ProjectionControlCommand
extension ProjectionControlCommand {
    var title: String {
        switch self {
        case .home: CWL("主页")
        case .back: CWL("返回")
        case .select: CWL("选择")
        case .knobPrevious: CWL("上一项")
        case .knobNext: CWL("下一项")
        case .previous: CWL("上一曲")
        case .playPause: CWL("播放/暂停")
        case .next: CWL("下一曲")
        case .siri: "Siri"
        case .hookSwitch: CWL("接听/挂断")
        @unknown default: ""
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .back: "chevron.backward"
        case .select: "smallcircle.filled.circle"
        case .knobPrevious: "chevron.up"
        case .knobNext: "chevron.down"
        case .previous: "backward.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .siri: "mic.fill"
        case .hookSwitch: "phone.fill"
        @unknown default: "questionmark"
        }
    }
}

// The package owns the legacy snapshot and shared touch arbitration. Standalone
// smoke tools compile that same source directly, never a duplicate implementation.
#if canImport(DerPlayCore)
import DerPlayCore
typealias TouchPoint = DerPlayCore.TouchPoint
typealias StartupTouchBoundary = DerPlayCore.StartupTouchBoundary
#endif

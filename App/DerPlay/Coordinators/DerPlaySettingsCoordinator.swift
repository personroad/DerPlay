import UIKit

/// Composes only the additional cards. Original R518 cards are never sorted or rewritten.
@MainActor enum DerPlaySettingsCoordinator {
    static func append(_ original: [SettingsSection], originalIDs: Set<String>, additions: [DerPlaySettingsEntry<SettingsRow>], excludedIDs: Set<String> = []) -> [SettingsSection] {
        let rows = DerPlaySettingsComposer.additions(originalIDs: originalIDs, upstream: additions, excludedIDs: excludedIDs)
        return rows.isEmpty ? original : original + [SettingsSection(rows)]
    }
    // Additional menu definitions live here rather than in the upstream controller.
    static func connection(_ original: [SettingsSection], appearance: UIView, drivingSide: UIView,
                           showsScreens: Bool, presets: @escaping () -> UIViewController,
                           screens: @escaping () -> UIViewController, handlebar: @escaping () -> UIViewController) -> [SettingsSection] {
        var rows: [DerPlaySettingsEntry<SettingsRow>] = [
            .init("vehiclePresets", .page(CWL("车型预设"), icon: ("shippingbox", .systemBlue), presets)),
            .init("carPlayAppearance", .control(CWL("CarPlay 外观"), icon: ("circle.lefthalf.filled", .systemBlue), appearance)),
            .init("driverSide", .control(CWL("驾驶位"), icon: ("steeringwheel", .systemTeal), drivingSide))
        ]
        if showsScreens { rows.append(.init("screens", .page(CWL("车机屏幕"), icon: ("display", .systemGreen), screens))) }
        rows.append(.init("handlebar", .page(CWL("车把按键（实验）"), icon: ("gamecontroller", .systemBlue), handlebar)))
        return append(original, originalIDs: ["interconnect", "wifi", "audio", "dock", "icons", "ratio", "resolution", "area", "vehicle", "output", "https"], additions: rows)
    }

    static func general(_ original: [SettingsSection], activity: [SettingsRow],
                        bms: @escaping () -> UIViewController, diagnostics: @escaping () -> UIViewController,
                        authorURL: URL) -> [SettingsSection] {
        var rows: [DerPlaySettingsEntry<SettingsRow>] = [
            .init("bms", .page("电池与 BMS", icon: ("battery.100", .systemGreen), bms))
        ]
        rows += activity.map { .init("activity", $0) }
        rows.append(.init("diagnostics", .page(CWL("诊断与实验"), icon: ("stethoscope", .systemTeal), diagnostics)))
        let sections = append(original, originalIDs: ["usage", "softwareAppearance", "pip", "haptics", "identity", "about"], additions: rows)
        return append(sections, originalIDs: ["about", "diagnostics"], additions: [
            .init("author", .externalLink(CWL("关注作者"), icon: ("heart.fill", .systemRed), detail: CWL("抖音")) { UIApplication.shared.open(authorURL) }),
            .init("coffee", .page(CWL("请我喝杯咖啡"), icon: ("cup.and.saucer.fill", .systemOrange)) { DeveloperSupportViewController() }),
            .init("feedback", .externalLink(CWL("反馈与建议"), icon: ("bubble.left.and.bubble.right.fill", .systemBlue)) { UIApplication.shared.open(URL(string: "https://v.wjx.cn/vm/e5IX6eZ.aspx")!) })
        ])
    }
}

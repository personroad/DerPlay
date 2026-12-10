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
    // R518 protocol editor presentation. The caller supplies the live edit guard and
    // upstream session reload; the only save target is the existing DisplayViewArea.
    static func region(_ snapshot: DerPlayGeometryAdapter.EditSnapshot,
                       isCurrent: @escaping (DerPlayGeometryAdapter.EditSnapshot) -> Bool,
                       isEditable: @escaping () -> Bool, present: @escaping (UIAlertController) -> Void,
                       didSave: @escaping () -> Void, showError: @escaping (String, String) -> Void) -> [SettingsSection] {
        let scope = snapshot.output
        let raster = snapshot.raster
        let saved = snapshot.saved
        let definition = snapshot.definition
        let policy = definition.protocolPolicy
        let state = saved.isFull ? "自动（未自定义）" : "已保存"
        let draw = policy.drawOutsideSafeArea.map { $0 ? "1" : "0" } ?? ""
        let protocolRows: [SettingsRow] = [
            .info("配置状态", state),
            .info("共享壁纸", definition.sharedWallpaper == true ? "实验性启用" : "关闭"),
            .info("Display", CarPlayGeometryEditor.text(policy.display).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.display)),
            .info("View Area", CarPlayGeometryEditor.text(policy.viewArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.viewArea)),
            .info("Safe Area", CarPlayGeometryEditor.text(policy.safeArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.safeArea)),
            .info("安全区外绘制", draw.isEmpty ? "自动" : draw),
            .action("启动显示区域预设") {
                guard isCurrent(snapshot) else { return }
                let chooser = UIAlertController(title: "启动显示区域", message: "按当前计划编码画布设置，预留约四分之一；下次连接生效。分辨率改变时，上游按实际画布限制边距。不会修改本地卡片设置。", preferredStyle: .alert)
                let choices: [(CarPlayDisplayGeometry.Layout, String, Bool)] = [(.full, "恢复自动", false), (.localLeft, "左侧预留", false), (.localRight, "右侧预留", false), (.localTop, "顶部预留", false), (.localBottom, "底部预留", false)]
                for (layout, title, shared) in choices {
                    let side = (layout == .localLeft || layout == .localRight) ? raster.width : raster.height
                    let pixels = layout == .full ? 0 : (side / 8) * 2
                    guard let next = try? CarPlayGeometryEditor.startupPreset(definition, raster: raster, layout: layout, pixels: pixels, sharedWallpaper: shared) else { continue }
                    chooser.addAction(UIAlertAction(title: title, style: .default) { _ in
                        guard isCurrent(snapshot) else { return }
                        guard let area = snapshot.area(for: next) else { return }
                        area.save(output: scope)
                        didSave()
                    })
                }
                chooser.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                present(chooser)
            }.enabledWhen { isEditable() },
            .action("编辑协议区域") {
                guard isCurrent(snapshot) else { return }
                let prompt = UIAlertController(title: "协议区域", message: "每行 x,y,宽,高；空白为自动。当前支持 Display（与编码画布一致）和 View Area；Safe Area、外围绘制请留空。", preferredStyle: .alert)
                for (hint, value) in [("Display", CarPlayGeometryEditor.text(policy.display)), ("View Area", CarPlayGeometryEditor.text(policy.viewArea)), ("Safe Area", CarPlayGeometryEditor.text(policy.safeArea)), ("外围绘制", draw)] {
                    prompt.addTextField { field in field.placeholder = hint; field.text = value; field.keyboardType = .numbersAndPunctuation }
                }
                prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak prompt] _ in
                    guard isCurrent(snapshot), let fields = prompt?.textFields, fields.count == 4 else { return }
                    do {
                        let next = try CarPlayGeometryEditor.replaceProtocol(definition, display: fields[0].text ?? "", viewArea: fields[1].text ?? "", safeArea: fields[2].text ?? "", drawOutside: fields[3].text ?? "")
                        guard let area = snapshot.area(for: next) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                        area.save(output: scope)
                        didSave()
                    } catch {
                        DispatchQueue.main.async { showError("区域定义无效", "请检查坐标、尺寸及区域包含关系。当前底层仅支持与编码画布匹配的 View Area；独立 Safe Area 与外围绘制尚未适配。原配置未修改。") }
                    }
                })
                present(prompt)
            }.enabledWhen { isEditable() }
        ]
        return [SettingsSection("协议参数", protocolRows),
                SettingsSection(footer: "当前仅恢复协议 View Area 及启动区域预设。独立 Safe Area、共享壁纸、本地 BMS 分屏、可视化布局和多来源触控尚未接通；不会保存无效配置。", []),
                SettingsSection([.action("重置当前模式区域定义", icon: ("arrow.counterclockwise", .systemGray)) {
                    guard isCurrent(snapshot) else { return }
                    DisplayViewArea.full.save(output: scope)
                    didSave()
                }.enabledWhen { isEditable() }])]
    }
}

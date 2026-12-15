import UIKit

/// Composes only the additional cards. Original R518 cards are never sorted or rewritten.
@MainActor enum DerPlaySettingsCoordinator {
    static func append(_ original: [SettingsSection], additions: [DerPlaySettingsEntry<SettingsRow>]) -> [SettingsSection] {
        let rows = DerPlaySettingsComposer.additions(upstream: additions)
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
        return append(original, additions: rows)
    }

    static func general(_ original: [SettingsSection], activity: [SettingsRow],
                        bms: @escaping () -> UIViewController, diagnostics: @escaping () -> UIViewController,
                        authorURL: URL) -> [SettingsSection] {
        var rows: [DerPlaySettingsEntry<SettingsRow>] = [
            .init("bms", .page("电池与 BMS", icon: ("battery.100", .systemGreen), bms))
        ]
        rows += activity.map { .init("activity", $0) }
        rows.append(.init("diagnostics", .page(CWL("诊断与实验"), icon: ("stethoscope", .systemTeal), detail: { LocalDiagnosticLog.isDebugModeEnabled ? CWL("调试模式已开启") : nil }, diagnostics)))
        let sections = append(original, additions: rows)
        return append(sections, additions: [
            .init("author", .externalLink(CWL("关注作者"), icon: ("heart.fill", .systemRed), detail: CWL("抖音")) { UIApplication.shared.open(authorURL) }),
            .init("coffee", .page(CWL("请我喝杯咖啡"), icon: ("cup.and.saucer.fill", .systemOrange)) { DeveloperSupportViewController() }),
            .init("feedback", .externalLink(CWL("反馈与建议"), icon: ("bubble.left.and.bubble.right.fill", .systemBlue)) { UIApplication.shared.open(URL(string: "https://v.wjx.cn/vm/e5IX6eZ.aspx")!) })
        ])
    }
    // R518 protocol editor presentation. The caller supplies the live edit guard and
    // upstream session reload; the only save target is the existing DisplayViewArea.
    static func region(_ snapshot: DerPlayGeometryAdapter.EditSnapshot, allowsLocalSplit: Bool, physicalDisplay: CarPlayDisplayGeometry.Rect? = nil, statusEnabled: Bool = false,
                       isCurrent: @escaping (DerPlayGeometryAdapter.EditSnapshot) -> Bool,
                       isEditable: @escaping () -> Bool, present: @escaping (UIViewController) -> Void,
                       didSave: @escaping () -> Void, showError: @escaping (String, String) -> Void) -> [SettingsSection] {
        let scope = snapshot.output
        let raster = snapshot.raster
        let saved = snapshot.saved
        let definition = snapshot.definition
        let policy = definition.protocolPolicy
        let state = snapshot.protocolOverride != snapshot.applicableOverride ? "旧画布参数暂停；请重新编辑或重置" : (saved.isFull && snapshot.protocolOverride == nil ? "自动（未自定义）" : "已保存")
        let draw = policy.drawOutsideSafeArea.map { $0 ? "1" : "0" } ?? ""
        // Reuse Build25's existing preview and stepper UI. This draft is transient;
        // only an explicit save writes the same upstream DisplayViewArea key.
        var draft = snapshot.effectiveArea
        let preview = ViewAreaPreview()
        let summary = StatusLabel()
        func refreshPreview() {
            let rect = draft.rect(width: raster.width, height: raster.height)
            preview.update(width: raster.width, height: raster.height, area: rect, safeArea: snapshot.applicableOverride?.safeArea)
            summary.text = CWL("输出画面 {1}×{2}；CarPlay 区域 {3}×{4}，起点 ({5}, {6})。", [String(raster.width), String(raster.height), String(rect.width), String(rect.height), String(rect.x), String(rect.y)])
        }
        refreshPreview()
        func margin(_ title: String, _ side: WritableKeyPath<DisplayViewArea, Int>, limit: Int) -> SettingsRow {
            let stepper = MarginStepper(maximum: max(0, limit))
            stepper.value = draft[keyPath: side]
            stepper.isEnabled = isEditable() && raster.valid
            stepper.addAction(UIAction { [weak stepper] _ in
                guard let stepper else { return }
                var next = draft
                next[keyPath: side] = stepper.value
                guard isCurrent(snapshot), let accepted = snapshot.visualSettings(next)?.area else {
                    stepper.value = draft[keyPath: side]; return
                }
                draft = accepted
                refreshPreview()
            }, for: .valueChanged)
            return .control(title, stepper)
        }
        func openVisualEditor(_ field: DerPlayGeometryAdapter.EditSnapshot.ProtocolRegion) {
            guard isCurrent(snapshot), snapshot.protocolOverride == snapshot.applicableOverride else {
                showError("区域定义无效", "当前配置已变化或旧画布参数暂停，请重新编辑或重置。"); return
            }
            let isView = field == .view
            let editor = CarPlayPanePreviewController(
                display: isView ? raster : snapshot.effectiveView,
                title: isView ? "View Area" : "Safe Area",
                region: isView ? policy.viewArea : policy.safeArea,
                others: isView ? policy.safeArea.map { [("Safe Area", $0)] } ?? [] : [],
                commit: { region in
                    guard isCurrent(snapshot), let settings = snapshot.editedProtocolRegion(field, region: region) else { return false }
                    settings.save(output: scope, instrument: snapshot.instrument)
                    didSave()
                    return true
                })
            let navigation = UINavigationController(rootViewController: editor)
            navigation.modalPresentationStyle = .fullScreen
            present(navigation)
        }
        let visualRows: [SettingsRow] = [
            .view(preview), .note(summary),
            .action("可视化编辑 · View Area") { openVisualEditor(.view) }.enabledWhen { isEditable() && raster.valid },
            .action("可视化编辑 · Safe Area") { openVisualEditor(.safe) }.enabledWhen { isEditable() && raster.valid },
            margin(CWL("左"), \.left, limit: raster.width), margin(CWL("右"), \.right, limit: raster.width),
            margin(CWL("上"), \.top, limit: raster.height), margin(CWL("下"), \.bottom, limit: raster.height),
            .action("保存可视化区域") {
                guard isCurrent(snapshot), let settings = snapshot.visualSettings(draft) else {
                    showError("区域定义无效", "画布或配置已变化，或区域不符合尺寸/安全区约束。原配置未修改。请重新打开页面。"); return
                }
                settings.save(output: scope, instrument: snapshot.instrument)
                didSave()
            }.enabledWhen { isEditable() && raster.valid }
        ]
        let protocolRows: [SettingsRow] = [
            .info("配置状态", state),
            .info("共享壁纸", snapshot.applicableOverride?.sharedWallpaper == true ? "已选择共享预设；本机预留区域待真机验证" : "未启用本机共享预设"),
            .info("Display", CarPlayGeometryEditor.text(policy.display).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.display)),
            .info("View Area", CarPlayGeometryEditor.text(policy.viewArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.viewArea)),
            .info("Safe Area", CarPlayGeometryEditor.text(policy.safeArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.safeArea)),
            .info("安全区外绘制", draw.isEmpty ? "自动" : draw),
            .action("启动显示区域预设") {
                guard isCurrent(snapshot) else { return }
                let chooser = UIAlertController(title: "启动显示区域", message: "按当前计划编码画布设置，预留约四分之一；下次连接生效。分辨率改变时，上游按实际画布限制边距。将替换当前协议区域（含独立安全区和外围绘制），不会修改本地卡片设置。共享壁纸声明全画布 View Area、内缩 Safe Area 和外围绘制，并保存本机预留意图；仅本机模式匹配画布后限制区域外触控，稳定横屏时复用已启用的 BMS 面板（稳定全屏时支持轻点详情）。匹配画布后首页裁剪至 CarPlay 操作区；全屏恢复完整画布。实际壁纸与分屏效果待验收。", preferredStyle: .alert)
                let choices: [(CarPlayDisplayGeometry.Layout, String, Bool)] = [(.full, "恢复自动", false), (.localLeft, "左侧预留", false), (.localRight, "右侧预留", false), (.localTop, "顶部预留", false), (.localBottom, "底部预留", false), (.localLeft, "共享壁纸 · 左侧", true), (.localRight, "共享壁纸 · 右侧", true), (.localTop, "共享壁纸 · 顶部", true), (.localBottom, "共享壁纸 · 底部", true)]
                for (layout, title, shared) in choices {
                    let side = (layout == .localLeft || layout == .localRight) ? raster.width : raster.height
                    let pixels = layout == .full ? 0 : (side / 8) * 2
                    guard let settings = DerPlayGeometryAdapter.startupSettings(definition: definition, width: raster.width, height: raster.height, layout: layout, pixels: pixels, sharedWallpaper: shared) else { continue }
                    chooser.addAction(UIAlertAction(title: title, style: .default) { _ in
                        guard isCurrent(snapshot) else { return }
                        settings.save(output: scope, instrument: snapshot.instrument)
                        didSave()
                    })
                }
                chooser.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                present(chooser)
            }.enabledWhen { isEditable() },
            .action("编辑协议区域") {
                guard isCurrent(snapshot) else { return }
                let prompt = UIAlertController(title: "协议区域", message: "每行 x,y,宽,高；空白为自动。Display 必须与编码画布一致；Safe Area 必须包含于 View Area（至少320×320）；外围绘制 1 开、0 关、空白自动。下次连接声明生效。", preferredStyle: .alert)
                for (hint, value) in [("Display", CarPlayGeometryEditor.text(policy.display)), ("View Area", CarPlayGeometryEditor.text(policy.viewArea)), ("Safe Area", CarPlayGeometryEditor.text(policy.safeArea)), ("外围绘制", draw)] {
                    prompt.addTextField { field in field.placeholder = hint; field.text = value; field.keyboardType = .numbersAndPunctuation }
                }
                prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak prompt] _ in
                    guard isCurrent(snapshot), let fields = prompt?.textFields, fields.count == 4 else { return }
                    do {
                        let next = try CarPlayGeometryEditor.replaceProtocol(definition, display: fields[0].text ?? "", viewArea: fields[1].text ?? "", safeArea: fields[2].text ?? "", drawOutside: fields[3].text ?? "")
                        guard let settings = snapshot.settings(for: next) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                        settings.save(output: scope, instrument: snapshot.instrument)
                        didSave()
                    } catch {
                        DispatchQueue.main.async { showError("区域定义无效", "请检查坐标、尺寸及区域包含关系。Display 必须匹配画布，Safe Area 至少320×320并包含于 View Area。原配置未修改。") }
                    }
                })
                present(prompt)
            }.enabledWhen { isEditable() }
        ]
        let resetArea = {
            guard isEditable(), isCurrent(snapshot) else { return }
            DisplayViewArea.full.save(output: scope, instrument: snapshot.instrument)
            didSave()
        }
        var sections = [SettingsSection("协议参数", protocolRows),
                SettingsSection("可视化区域", footer: "沿用上游比例预览与四边距步进器；绿色为 View Area，蓝色轮廓为已配置的 Safe Area，黑色为留白。可直接进入原版移动、缩放及撤销编辑器。调整后需保存，离开或刷新页面会丢弃未保存草稿；下次连接生效。", visualRows),
                SettingsSection(footer: "支持独立 Safe Area 与外围绘制参数声明（并非对端已确认）。改变画布时旧独立参数暂停；重新编辑或重置后生效。共享预设保存本机意图；手动编辑协议会清除该意图。仅本机模式、匹配视频画布且稳定横屏时，单边预留区域复用已启用的 BMS 面板（稳定全屏时支持轻点详情）；首页仅显示操作区，区域外触控不送入 CarPlay；预留卡片优先按区域适配文字并保留告警标题。实际壁纸、分屏效果及多来源布局仍待验收。", []),
                SettingsSection([
                    .action("重置当前模式区域定义", icon: ("arrow.counterclockwise", .systemGray), resetArea).enabledWhen { isEditable() },
                    .action(CWL("恢复全屏"), icon: ("arrow.up.left.and.arrow.down.right", .systemGray), resetArea).enabledWhen { isEditable() }
                ])]
        if allowsLocalSplit {
            let current = snapshot.localSplit
            let available = snapshot.saved.isFull && snapshot.protocolOverride == nil
            let canEdit = { isEditable() && available }
            let layout = current.map { DerPlayGeometryAdapter.localSplitLayouts[$0.side] } ?? .full
            var rows: [SettingsRow] = [
                .info("分屏布局", current?.regions != nil ? "自由物理像素布局" : CarPlayGeometryEditor.layoutTitle(layout)),
                .info("本地 BMS 分屏", current.map { $0.regions != nil ? "自由区域（实测安全区验证）" : "安全区域的 \($0.percent)%（实时自适应）" } ?? "关闭"),
                .action("本地 BMS 分屏") {
                    guard isCurrent(snapshot), canEdit() else { return }
                    let choose = UIAlertController(title: "分屏布局", message: "独立本机物理像素布局，仅在已启用 BMS 且稳定本机横屏时生效。不会改变协议画布；电池尺寸、位置、详情和状态区仍使用现有 BMS 配置。", preferredStyle: .alert)
                    for side in 1...4 {
                        for percent in [25, 33, 50] {
                            let title = CarPlayGeometryEditor.layoutTitle(DerPlayGeometryAdapter.localSplitLayouts[side]) + " · \(percent)%"
                            choose.addAction(UIAlertAction(title: title, style: .default) { _ in
                                guard isCurrent(snapshot), canEdit() else { return }
                                DisplayViewArea.Settings(area: .full, localSplit: .init(side: side, percent: percent, details: current?.details ?? true)).save(output: scope, instrument: snapshot.instrument)
                                didSave()
                            })
                        }
                    }
                    choose.addAction(UIAlertAction(title: CWL("取消"), style: .cancel)); present(choose)
                }.enabledWhen { canEdit() },
                .action(current?.details == true ? "启用 · 只读" : "启用 · 可切换详情") {
                    guard isCurrent(snapshot), canEdit(), let current else { return }
                    DisplayViewArea.Settings(area: .full, localSplit: .init(side: current.side, percent: current.percent, details: !current.details, regions: current.regions)).save(output: scope, instrument: snapshot.instrument)
                    didSave()
                }.enabledWhen { canEdit() && current != nil },
                .action("关闭本地 BMS 分屏") {
                    guard isCurrent(snapshot), canEdit(), current != nil else { return }
                    DisplayViewArea.full.save(output: scope, instrument: snapshot.instrument); didSave()
                }.enabledWhen { canEdit() && current != nil }
            ]
            if let display = physicalDisplay {
                rows.append(.page("自由区域布局", icon: ("rectangle.3.group", .systemBlue)) {
                    freeLocalLayoutPage(snapshot, display: display, statusEnabled: statusEnabled,
                        isCurrent: { canEdit() && isCurrent(snapshot) }, didSave: didSave, showError: showError)
                }.enabledWhen { canEdit() })
            }
            sections.append(SettingsSection("本机物理像素分屏", footer: "独立分屏与手工协议区域不叠加。选择协议区域预设或修改协议区域时将退出本地分屏；需要时先重置区域。仅真实安全区域足够时安装，其他情况恢复原有布局。下次连接生效。", rows))
        }
        return sections
    }
    /// One draft transaction, not a separate persistence system. Uses the R518
    /// pixel editor for each actual content region and saves them together.
    private static func freeLocalLayoutPage(_ snapshot: DerPlayGeometryAdapter.EditSnapshot,
        display: CarPlayDisplayGeometry.Rect, statusEnabled: Bool, isCurrent: @escaping () -> Bool,
        didSave: @escaping () -> Void, showError: @escaping (String, String) -> Void) -> SettingsPageController {
        typealias R = CarPlayDisplayGeometry.Rect
        let old = snapshot.localSplit
        let side = old?.side ?? 2, percent = old?.percent ?? 33, details = old?.details ?? true
        let direction = DerPlayGeometryAdapter.localSplitLayouts[side]
        let length = side <= 2 ? display.width : display.height
        let interaction: CarPlayGeometrySession.BatterySplitInteraction = statusEnabled ? (details ? .detailsWithStatus : .readOnlyWithStatus) : (details ? .details : .readOnly)
        let initial = CarPlayGeometrySession.batterySplitPlan(display: display, usable: display, layout: direction,
            localPixels: length * percent / 100, interaction: interaction, minimumPixels: 1)
        func asRegion(_ rect: DisplayViewArea.Rect) -> R { .init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
        let existing = old?.regions.flatMap { $0.width == display.width && $0.height == display.height ? $0 : nil }
        var main = existing.map { asRegion($0.main) } ?? initial?.backToFront.first(where: { $0.content == .carPlayMain })?.region
        var battery = existing.map { asRegion($0.battery) } ?? initial?.backToFront.first(where: { $0.content == .batteryBMS })?.region
        var status: R? = existing != nil ? existing?.status.map(asRegion) : initial?.backToFront.first(where: { $0.content == .warning })?.region
        weak var page: SettingsPageController?
        func regions() -> DisplayViewArea.LocalRegions? {
            guard let main, let battery, !statusEnabled || status != nil else { return nil }
            func convert(_ r: R) -> DisplayViewArea.Rect { .init(x: r.x, y: r.y, width: r.width, height: r.height) }
            let value = DisplayViewArea.LocalRegions(width: display.width, height: display.height, main: convert(main), battery: convert(battery), status: status.map(convert))
            return value.valid ? value : nil
        }
        func editor(_ index: Int) {
            guard isCurrent(), let page else { return }
            let names = ["CarPlay", "电池与 BMS", "独立状态区"]
            let drafts = [main, battery, status]
            let others = drafts.enumerated().compactMap { i, value -> (String, R)? in
                guard i != index, let value else { return nil }; return (names[i], value)
            }
            let controller = CarPlayPanePreviewController(display: display, title: names[index], region: drafts[index], others: others, physicalLayout: true) { value in
                guard isCurrent() else { return false }
                switch index { case 0: main = value; case 1: battery = value; default: status = value }
                page.reload(); return true
            }
            let navigation = UINavigationController(rootViewController: controller)
            navigation.modalPresentationStyle = .fullScreen
            page.present(navigation, animated: true)
        }
        let controller = SettingsPageController(title: "自由区域布局") {
            let names = ["CarPlay", "电池与 BMS", "独立状态区"]
            let drafts = [main, battery, status]
            var rows = drafts.enumerated().map { index, rect in
                SettingsRow.action(names[index], detail: { rect.map { CarPlayGeometryEditor.text($0) } ?? "未绑定" }) { editor(index) }.enabledWhen { isCurrent() }
            }
            rows.append(.action("保存全部物理区域") {
                guard isCurrent(), let value = regions() else { showError("无法保存", "CarPlay 与电池区域必须存在且互不重叠；开启独立状态时必须设置状态区域。原配置未修改。"); return }
                DisplayViewArea.Settings(area: .full, localSplit: .init(side: side, percent: percent, details: details, regions: value)).save(output: snapshot.output, instrument: snapshot.instrument)
                didSave(); page?.navigationController?.popViewController(animated: true)
            }.enabledWhen { isCurrent() && regions() != nil })
            return [SettingsSection("物理 Display · \(display.width)×\(display.height)", footer: "此页仅编辑草稿。保存时校验互不重叠；实际安装还要求同一手机物理尺寸、稳定本机横屏、实测安全区和有效 BMS。尺寸不匹配或状态区未绑定时恢复普通布局。不会修改协议编码画布。", rows)]
        }
        page = controller
        return controller
    }
}

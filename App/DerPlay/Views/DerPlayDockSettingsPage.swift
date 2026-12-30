// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit
import SwiftUI

/// R518 Dock page, adapted to the upstream output scope and edit guard.
@MainActor enum DerPlayDockSettingsPage {
    static func make(output: Int, night: @escaping () -> Bool,
                     editable: @escaping () -> Bool, selection: @escaping () -> DerPlayDockPosition, onChange: @escaping (DerPlayDockPosition) -> Void) -> SettingsPageController {
        SettingsPageController(title: CWL("Dock 栏")) {
            let selection = selection()
            let preview = UIHostingConfiguration {
                DerPlayAppearancePreview(night: night(), dock: selection)
            }.margins(.all, 0).makeContentView()
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 0.36).isActive = true
            let symbols = ["circle.lefthalf.filled", "sidebar.left", "sidebar.right", "rectangle.bottomthird.inset.filled"]
            let rows = DerPlayDockPosition.allCases.enumerated().map { i, choice -> SettingsRow in
                var row = SettingsRow.action(CWL(choice.title), icon: (symbols[i], .systemGray)) {
                    guard editable() else { return }
                    onChange(choice)
                }
                row.checked = { selection == choice }
                return row.enabledWhen(editable)
            }
            return [SettingsSection(CWL("布局示意 · 非实际输出"), [.view(preview)]),
                    SettingsSection(CWL("Dock 栏"), footer: CWL("按当前输出保存；运行中修改需刷新 CarPlay 后生效。实际布局由 CarPlay 决定；若不兼容，请恢复自动。左右选项也可能影响驾驶侧布局。"), rows)]
        }
    }
}

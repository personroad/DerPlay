// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit
import SwiftUI

/// R518 Dock page, adapted to the upstream output scope and edit guard.
@MainActor enum DerPlayDockSettingsPage {
    static func make(output: Int, night: @escaping () -> Bool, legacyRight: @escaping () -> Bool,
                     editable: @escaping () -> Bool, onChange: @escaping () -> Void) -> SettingsPageController {
        SettingsPageController(title: CWL("Dock 栏")) {
            let selection = DerPlayDockPosition.saved(output: output)
            let preview = UIHostingConfiguration {
                DerPlayAppearancePreview(night: night(), dock: selection, legacyRight: legacyRight())
            }.margins(.all, 0).makeContentView()
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 0.36).isActive = true
            let symbols = ["circle.lefthalf.filled", "sidebar.left", "sidebar.right", "rectangle.bottomthird.inset.filled"]
            let rows = DerPlayDockPosition.allCases.enumerated().map { i, choice -> SettingsRow in
                var row = SettingsRow.action(CWL(choice.title), icon: (symbols[i], .systemGray)) {
                    guard editable() else { return }
                    choice.save(output: output)
                    onChange()
                }
                row.checked = { selection == choice }
                return row.enabledWhen(editable)
            }
            return [SettingsSection(CWL("布局示意 · 非实际输出"), [.view(preview)]),
                    SettingsSection(CWL("Dock 栏"), footer: CWL("停止连接后修改，按当前输出保存，下次启动生效。实际布局由 CarPlay 决定；若不兼容，请恢复自动。左右选项也可能影响驾驶侧布局。"), rows)]
        }
    }
}

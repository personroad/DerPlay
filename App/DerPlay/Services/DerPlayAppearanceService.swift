import UIKit

@MainActor final class DerPlayAppearanceService {
    func softwareAppearanceMenu(onChange: @escaping () -> Void) -> ChoiceMenu {
        let choices: [DerPlaySoftwareAppearance] = [.system, .dark, .light]
        let menu = ChoiceMenu(items: choices.map { $0.title })
        menu.selectedSegmentIndex = choices.firstIndex(of: DerPlaySoftwareAppearance.saved()) ?? 0
        menu.addAction(UIAction { [weak menu] _ in
            guard let menu, choices.indices.contains(menu.selectedSegmentIndex) else { return }
            UserDefaults.standard.set(choices[menu.selectedSegmentIndex].rawValue, forKey: DerPlaySoftwareAppearance.defaultsKey)
            onChange()
        }, for: .valueChanged)
        return menu
    }

    func applySoftwareAppearance(to owner: UIViewController, settings: UINavigationController?) {
        let style = DerPlaySoftwareAppearance.saved().style
        owner.overrideUserInterfaceStyle = style
        owner.navigationController?.navigationBar.overrideUserInterfaceStyle = style
        settings?.overrideUserInterfaceStyle = style
    }

}

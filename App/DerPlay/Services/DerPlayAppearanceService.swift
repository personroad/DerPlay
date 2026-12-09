import UIKit

@MainActor final class DerPlayAppearanceService {
    private let systemAppearanceObserver = DerPlaySystemAppearanceObserver(frame: .zero)

    func hapticFeedbackSwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = DerPlayHaptics.isEnabled
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle else { return }
            DerPlayHaptics.isEnabled = toggle.isOn
        }, for: .valueChanged)
        return toggle
    }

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

    func installSystemAppearanceObserver(on owner: UIViewController, onChange: @escaping () -> Void) {
        guard let parentView = owner.navigationController?.viewIfLoaded,
              systemAppearanceObserver.superview !== parentView else { return }
        systemAppearanceObserver.onChange = onChange
        parentView.addSubview(systemAppearanceObserver)
    }

    func applySoftwareAppearance(to owner: UIViewController, settings: UINavigationController?) {
        let style = DerPlaySoftwareAppearance.saved().style
        owner.overrideUserInterfaceStyle = style
        // Do not override the parent navigation controller or window's traits;
        // CarPlay follow-system must remain independent of the app preference.
        owner.navigationController?.navigationBar.overrideUserInterfaceStyle = style
        settings?.overrideUserInterfaceStyle = style
    }

}

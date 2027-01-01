import UIKit

@MainActor final class DerPlayAppearanceService {
    func applySoftwareAppearance(to owner: UIViewController, settings: UINavigationController?) {
        // The retired software appearance preference no longer overrides system UI.
        // Embedded menus and their native glass have a separate fixed night style.
        owner.overrideUserInterfaceStyle = .unspecified
        owner.navigationController?.navigationBar.overrideUserInterfaceStyle = .unspecified
        settings?.overrideUserInterfaceStyle = .unspecified
    }
}

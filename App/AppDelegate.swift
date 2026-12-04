import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class ReceiverNavigationController: UINavigationController {
    override var childForStatusBarHidden: UIViewController? { topViewController }
    override var childForHomeIndicatorAutoHidden: UIViewController? { topViewController }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        topViewController?.supportedInterfaceOrientations ?? .portrait
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        // UIKit may expose the window/navigation backing during native rotation.
        // Match the opaque home canvas rather than the default black backing.
        window.backgroundColor = DerPlayGlassPalette.canvas
        let navigation = ReceiverNavigationController(rootViewController: ReceiverViewController())
        // The window owns a continuous gradient backing during native scene
        // rotation. Keep controller backing transparent so no flat layer leaks
        // around the root view while UIKit changes its bounds.
        navigation.view.backgroundColor = .clear
        navigation.view.isOpaque = false
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        window.rootViewController = navigation
        let backdrop = DerPlayWindowBackdropView(frame: window.bounds)
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        window.insertSubview(backdrop, at: 0)
        window.makeKeyAndVisible()
        self.window = window
    }
}

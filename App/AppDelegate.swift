import UIKit
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if !targetEnvironment(macCatalyst)
import AppIntents

@available(iOS 16.0, *)
struct OpenCarWithinIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 DerPlay"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        // Shortcuts brings the app forward. Projection follows its own settings.
        .result()
    }
}

@available(iOS 16.0, *)
struct StartLocalCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "启动本机 CarPlay"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.start)
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "停止 CarPlay"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.stop)
        return .result()
    }
}

// DashCast.Ford DashCastAppIntents / DashCastAutomation (GPL-3.0-or-later):
// query the live process, not stored connection records. DerPlay keeps the
// existing scene-owned receiver; commands still require the foreground scene.
// AppIntents metadata extraction requires enums declared in this App target.
// These values adapt the live EasyConn state only; they own no runtime state.
@available(iOS 16.0, *)
enum DerPlayAutomotiveIntentState: String, AppEnum {
    case disconnected
    case connecting
    case negotiated
    case transmitting
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "汽车亿连状态"
    static var caseDisplayRepresentations: [DerPlayAutomotiveIntentState: DisplayRepresentation] = [
        .disconnected: "未连接", .connecting: "连接中", .negotiated: "已协商", .transmitting: "正在发送视频"
    ]
    init(_ state: AutomotiveEasyConnAdapter.ProjectionState) {
        switch state {
        case .disconnected: self = .disconnected
        case .connecting: self = .connecting
        case .negotiated: self = .negotiated
        case .transmitting: self = .transmitting
        }
    }
}
@available(iOS 16.0, *)
enum DerPlayCarPlayIntentState: String, AppEnum {
    case stopped
    case starting
    case videoReceived
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "CarPlay 视频源状态"
    static var caseDisplayRepresentations: [DerPlayCarPlayIntentState: DisplayRepresentation] = [
        .stopped: "未启动", .starting: "启动中", .videoReceived: "已收到画面"
    ]
    init(_ state: AutomotiveEasyConnAdapter.SourceState) {
        switch state {
        case .stopped: self = .stopped
        case .starting: self = .starting
        case .videoReceived: self = .videoReceived
        }
    }
}
@available(iOS 16.0, *)
struct GetDerPlayCarPlayStateIntent: AppIntent {
    static let title: LocalizedStringResource = "获取当前 CarPlay 状态"
    static let description = IntentDescription("查询本进程视频源状态，不打开 App 或启动连接。")
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<DerPlayCarPlayIntentState> {
        .result(value: DerPlayCarPlayIntentState(SceneDelegate.currentReceiver?.carPlayAutomationState ?? .stopped))
    }
}
@available(iOS 16.0, *)
struct GetDerPlayAutomotiveStateIntent: AppIntent {
    static let title: LocalizedStringResource = "获取当前汽车亿连状态"
    static let description = IntentDescription("查询实际亿连媒体协商与发送状态；发送不代表车机已显示。")
    static let openAppWhenRun = false
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<DerPlayAutomotiveIntentState> {
        .result(value: DerPlayAutomotiveIntentState(SceneDelegate.currentReceiver?.automotiveAutomationState ?? .disconnected))
    }
}
@available(iOS 16.0, *)
struct ConnectDerPlayAutomotiveTestIntent: AppIntent {
    static let title: LocalizedStringResource = "连接汽车亿连测试图案"
    static let description = IntentDescription("打开 DerPlay，按已保存的汽车亿连配置发送测试图案；不启动 CarPlay 或重复连接。")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.automotiveTestStart)
        return .result()
    }
}
@available(iOS 16.0, *)
struct DisconnectDerPlayAutomotiveTestIntent: AppIntent {
    static let title: LocalizedStringResource = "停止汽车亿连测试图案"
    static let description = IntentDescription("取消独立测试连接，不停止正常运行的 CarPlay。")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.automotiveTestStop)
        return .result()
    }
}

@available(iOS 16.0, *)
struct CarWithinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartLocalCarPlayIntent(), phrases: [
            "\(.applicationName) 启动本机 CarPlay"
        ], shortTitle: "启动本机 CarPlay", systemImageName: "play.fill")
        AppShortcut(intent: StopCarPlayIntent(), phrases: [
            "\(.applicationName) 停止 CarPlay"
        ], shortTitle: "停止 CarPlay", systemImageName: "stop.fill")
        AppShortcut(intent: GetDerPlayCarPlayStateIntent(), phrases: ["查询 \(.applicationName) 的 CarPlay 状态"], shortTitle: "CarPlay 状态", systemImageName: "car")
        AppShortcut(intent: GetDerPlayAutomotiveStateIntent(), phrases: ["查询 \(.applicationName) 的汽车亿连状态"], shortTitle: "汽车亿连状态", systemImageName: "display")
        AppShortcut(intent: ConnectDerPlayAutomotiveTestIntent(), phrases: ["连接 \(.applicationName) 的汽车亿连测试图案"], shortTitle: "连接车机测试", systemImageName: "link")
        AppShortcut(intent: DisconnectDerPlayAutomotiveTestIntent(), phrases: ["停止 \(.applicationName) 的汽车亿连测试图案"], shortTitle: "停止车机测试", systemImageName: "xmark.circle")
    }
}
#endif

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // System Screen Mirroring is handled by iOS. On iOS 16–26, AirPlay can
        // offer a second non-interactive external-display scene automatically.
        // Returning a configuration without our app SceneDelegate declines that
        // scene; attaching our own window there replaces normal mirroring with a
        // separate, non-interactive app window (the frozen-home-screen symptom).
        guard connectingSceneSession.role == .windowApplication else {
            NSLog("[ScreenMirror] Declining non-application scene role: %@", connectingSceneSession.role.rawValue as NSString)
            let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
            configuration.delegateClass = nil
            return configuration
        }
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: .windowApplication)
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
    private weak var receiverController: ReceiverViewController?
    private static var pendingProjection: ReceiverViewController.ProjectionCommand?

    @MainActor static var currentReceiver: ReceiverViewController? {
        UIApplication.shared.connectedScenes.compactMap {
            ($0.delegate as? SceneDelegate)?.receiverController
        }.first
    }
    @MainActor static func routeProjection(_ command: ReceiverViewController.ProjectionCommand) {
        // An intent can execute while Shortcuts is bringing the single main scene forward.
        if let receiver = currentReceiver {
            receiver.handleProjectionCommand(command)
        } else {
            pendingProjection = command
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        // Defensive second gate: only the built-in application scene owns the
        // interactive DerPlay window. Leave external-display scenes empty so
        // UIKit continues mirroring the primary iPhone window.
        guard session.role == .windowApplication,
              let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        // The composition root selects the engine; product UI does not construct it.
        // An engine-absent host can inject nil without starting a listener or outputs.
        #if DERPLAY_NO_LOCAL_SOURCE
        // Acceptance build: exercise the actual UI and BMS with no selected source.
        // This flag does not remove linked CarWithin code from the binary.
        let receiver = ReceiverAppHost.makeReceiver(includeCarWithin: false)
        #else
        let receiver = ReceiverAppHost.makeReceiver()
        #endif
        let bmsClient = ReceiverAppHost.makeBMSProvider(foregroundNotification: UIApplication.willEnterForegroundNotification,
                                                         isForeground: { UIApplication.shared.applicationState == .active })
        let controller = ReceiverViewController(receiver: receiver, antBMS: ANTBMSController(client: bmsClient))
        receiverController = controller
        let navigation = ReceiverNavigationController(rootViewController: controller)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        #if DERPLAY_EXCLUDE_LOCAL_ENGINE
        // Acceptance-only handshake with the disposable simulator launch test.
        // A process launch alone does not establish that the real scene loaded.
        DispatchQueue.main.async { [weak window, weak controller] in
            guard let window, let controller, !receiver.hasProjectionSource,
                  window.isKeyWindow, controller.isViewLoaded, controller.view.window === window,
                  controller.engineAbsentPresentationReady,
                  let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            do {
                try Data("source=absent\nscene=visible\nprojection=unavailable\nautostart=disabled\n".utf8).write(
                    to: cache.appendingPathComponent("DerPlayEngineAbsentReady.txt"), options: .atomic)
            } catch { NSLog("Engine-absent launch acceptance marker: %@", String(describing: error)) }
        }
        #endif
        if let command = Self.pendingProjection {
            Self.pendingProjection = nil
            controller.handleProjectionCommand(command)
        }
        if let url = connectionOptions.urlContexts.first?.url { controller.handleProjectionURL(url) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { receiverController?.handleProjectionURL(url) }
    }
}

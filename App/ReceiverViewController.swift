import UIKit
import SwiftUI
import AVKit
import CoreMedia
import Network
import NetworkExtension
import CoreLocation
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import Security

/// The arranged row can lay out independently of the root controller (UIStackView).
private final class PreviewGeometryAnchor: UIView {
    var onGeometryChanged: (() -> Void)?
    private var lastFrame: CGRect?
    private var lastBounds: CGRect?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard lastFrame != frame || lastBounds != bounds else { return }
        lastFrame = frame
        lastBounds = bounds
        onGeometryChanged?()
    }
}

/// Root-level video host. Empty space never intercepts the home dashboard.
/// The preview clip applies to both visual pixels and UIKit hit testing.
private final class PersistentVideoHost: UIView {
    private let previewMask = CAShapeLayer()
    private var viewport: CGRect?
    private var maskBounds: CGRect?

    func setPreviewViewport(_ rect: CGRect?) {
        guard viewport != rect || (rect != nil && maskBounds != bounds) else { return }
        viewport = rect
        maskBounds = rect == nil ? nil : bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let rect {
            previewMask.frame = bounds
            previewMask.path = UIBezierPath(rect: rect).cgPath
            layer.mask = previewMask
        } else {
            layer.mask = nil
        }
        CATransaction.commit()
    }

    func visibleRect(of child: UIView) -> CGRect? {
        let rect = child.convert(child.bounds, to: self).intersection(viewport ?? bounds)
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let viewport, !viewport.contains(point) { return nil }
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        return hit
    }
}

final class ReceiverViewController: UIViewController, CLLocationManagerDelegate, UIScrollViewDelegate, AVRoutePickerViewDelegate {
    private let receiver = NativeReceiver()
    // One controller-owned store backs remembered preview dimensions for each output mode.
    private let homePreviewDimensionMemory = HomePreviewDimensionMemory()
    private var preferenceScope: String?
    private var lastCarLifeGeometry: DeviceProfilePolicy.Evidence?
    // Temporary UI projection; the protocol default remains independent of the matched screen.
    private var carLifeProfileDefaultIndex: Int?
    private var carLifeProfileDefaultIconIndex: Int?
    private var carLifeProfileDefaultDrive: Int?
    private var carLifeProfileDefaultFPSIndex: Int?
    private var carLifeProfileDefaultCodecIndex: Int?
    private var carLifeProfileDock: DerPlayDockPosition?
    // A matched picture preference is separate from the protocol's startup mode.
    // Keeping the latter automatic lets the next receiver report its own geometry.
    private var matchedCarLifePictureIndex: Int? {
        guard outputMode == .carLife, let geometry = lastCarLifeGeometry,
              carLifeProfileDefaultIndex != nil else { return nil }
        return DeviceProfilePolicy().lookup(scope: currentPreferenceScope, evidence: geometry)?
            .pictureIndex(allowedRatios: availableAspectRatios.map(\.title))
    }
    private var pictureMenuIndex: Int {
        matchedCarLifePictureIndex ?? (followsCarScreen ? 0 : aspectRatioControl.selectedSegmentIndex + 1)
    }
    private var pictureMenuTitle: String {
        let options = ["自动适配", nativePresetRatioTitle] + availableAspectRatios.map(\.title)
        return options.indices.contains(pictureMenuIndex) ? options[pictureMenuIndex] : options[0]
    }
    // Keep the legacy native-tier preference intact; present its actual ratio instead of a duplicate label.
    private var nativePresetRatioTitle: String {
        let cap = selectedResolution()
        let portrait = UIDevice.current.userInterfaceIdiom == .pad && orientationControl.selectedSegmentIndex == 1 && matchedCarLifePictureIndex == nil
        if cap.width == 800 && cap.height == 480 { return portrait ? "3:5" : "5:3" }
        return portrait ? "9:16" : "16:9"
    }
    private var availableAspectRatios: [ReceiverConfiguration.AspectRatio] {
        var discovered = CarScreenStore.screens().compactMap { screen -> (width: Int, height: Int)? in
            guard let width = screen.nativeWidth, let height = screen.nativeHeight else { return nil }
            return (width, height)
        }
        if let saved = UserDefaults.standard.string(forKey: "displayAspectRatio"),
           let ratio = parseAspectRatio(saved) { discovered.append(ratio) }
        return ReceiverConfiguration.aspectRatios(discovered: discovered)
    }
    private func parseAspectRatio(_ title: String) -> (width: Int, height: Int)? {
        let parts = title.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              (1...16_384).contains(width), (1...16_384).contains(height) else { return nil }
        return (width, height)
    }
    private var effectiveDock: DerPlayDockPosition { carLifeProfileDock ?? DerPlayDockPosition.saved() }
    private var currentPreferenceScope: String {
        DerPlayProtocolPreferences.scope(output: outputMode.rawValue, browserEnabled: videoOutputSwitch.isOn)
    }
    private let antBMS = ANTBMSController()
    private let bluetooth = BLEBootstrap()
    private let sameDevice = SameDeviceProbe()
    private let transportProbe = DirectAccessoryTransport()
    private let controlBrowser = CarPlayControlBrowser()
    private let receiverBrowser = TDSCarKitReceiverBrowser()
    private let receiverPicker = UIButton(type: .system)
    private var remoteTarget: TDSCarKitReceiverBrowser.Target?
    private let modeControl = UISegmentedControl(items: [CWL("接收其他设备"), CWL("本机 CarPlay"), CWL("投送到 iPad")])
    private let nameField = UITextField()
    private let ipField = UITextField()
    private let ssidField = UITextField()
    private let passwordField = UITextField()
    private var passwordLoadedForSSID: String?
    private var wifiPasswordReadID: UUID?
    private var wifiDeferredExitReadID: UUID?
    private var wifiPasswordReadPending: Bool { wifiPasswordReadID != nil }
    private let channelField = UITextField()
    private let openNetworkSwitch = UISwitch()
    // Advertise only audio paths actually supported by the selected receiver.
    // Capability declaration only: never select an iOS output route here.
    private func supportsCarPlayAudio(outputPort: UInt16?) -> Bool {
        guard carPlayAudioChannelEnabled, outputMode == .browser else { return false }
        if outputPort != nil { return true }
        // Same-device local receiver can advertise audio independently of route selection.
        if modeControl.selectedSegmentIndex == 1 && !videoOutputSwitch.isOn { return true }
        return modeControl.selectedSegmentIndex == 0 && UIDevice.current.userInterfaceIdiom == .pad
    }
    private var carPlayAudioChannelEnabled: Bool {
        UserDefaults.standard.object(forKey: "carPlayAudioChannelEnabled") as? Bool ?? true
    }
    private func carPlayAudioChannelSwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = carPlayAudioChannelEnabled
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle, self.connectionSettingsEditable else { return }
            UserDefaults.standard.set(toggle.isOn, forKey: "carPlayAudioChannelEnabled")
        }, for: .valueChanged)
        return toggle
    }
    private let videoOutputSwitch = UISwitch()
    private let videoOutputPortField = UITextField()
    private let secureVideoOutputPortField = UITextField()
    private let httpsMode = ChoiceMenu(items: [CWL("本地 IP"), "sslip.io", "DuckDNS"])
    private let httpsDomainField = UITextField()
    private let httpsTokenField = UITextField()
    private let httpsStatus = StatusLabel()
    private let portStatus = StatusLabel()
    private let pictureInPictureButton = UIButton(type: .system)
    private let driveControl = ChoiceMenu(items: [CWL("左舵"), CWL("右舵")])
    private let networkSummary = UILabel()
    private let locationManager = CLLocationManager()
    private var awaitingNetworkPermission = false
    private var wifiDraftPermissionCompletion: (() -> Void)?
    private var activeWiFiForm: UUID?
    private var wifiAddSavePending = false
    private let wifiAddSaveQueue = DispatchQueue(label: "derplay.wifi.add-save", qos: .userInitiated)
    private var fetchingNetwork = false
    private var wifiJoinPending = false
    private var startupWiFiTicket: UUID?
    private var startupWiFiVerified = false
    private var canDetectWiFiName: Bool { (Bundle.main.object(forInfoDictionaryKey: "TDSWiFiNameDetection") as? String) == "YES" }
    /// The settings sheet while it is shown.
    private weak var settingsNavigation: UINavigationController?
    private var opensCertificateAfterConnectionClose = false
    private let transportProbeButton = UIButton(type: .system)
    private let orientationControl = ChoiceMenu(items: [CWL("横屏"), CWL("竖屏")])
    private let wifiPathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var lastWiFiPathSatisfied: Bool?
    private var runtimeNetworkRecovery = DerPlayRuntimeNetworkRecoveryPolicy()
    private var runtimeNetworkRecoveryWork: DispatchWorkItem?
    private var backgroundNetworkAddress: String?
    private var networkStartupTask: Task<Void, Never>?
    private var waitingForNetwork = false { didSet { refreshDerPlayPanel() } }
    private var networkRestartCount = 0
    private var instrumentRecoveryProbe = DerPlayNetworkSessionProbe()
    private var instrumentRecoveryEpoch = UUID()
    private var instrumentRecoveryResult: DerPlayNetworkSessionProbe.Result?
    private var localStartupID: UUID?
    private let aspectRatioControl = ChoiceMenu(items: [CWL("预设比例")] + ReceiverConfiguration.aspectRatios.map(\.title))
    private let resolutionControl = ChoiceMenu(items: ReceiverConfiguration.resolutions.map(\.label))
    private let frameRateControl = ChoiceMenu(items: [CWL("自动"), "30 FPS", "60 FPS"])
    private let codecControl = ChoiceMenu(items: [CWL("自动"), "H.264", "H.265"])
    /// 0 = follow the head unit's screen, 1 = the fixed resolution.
    // The visible automatic picture choice uses reported width/height order.
    // Do not let an obsolete hidden direction preference override it; fixed ratios remain available.
    private var carLifeDirection: DerPlayCarLifeDisplay.Direction { .automatic }
    private let sizeModeControl = ChoiceMenu(items: [CWL("跟随车机"), CWL("固定尺寸")])
    private let iconSizeControl = ChoiceMenu(items: ReceiverConfiguration.iconSizes.map(\.title))
    private let autoRestartSwitch = UISwitch()
    private lazy var browserViewAreaProbeSwitch: UISwitch = {
        let toggle = UISwitch()
        toggle.addTarget(self, action: #selector(browserViewAreaProbeChanged), for: .valueChanged)
        return toggle
    }()
    private let performanceControl = ChoiceMenu(items: BrowserPerformance.allCases.map(\.title))
    private let showTouchesSwitch = UISwitch()
    private static let customVehicleIconKey = "customVehicleButtonPNG"
    private var customVehicleIcon: Data? { UserDefaults.standard.data(forKey: Self.customVehicleIconKey) }
    private var importingVehicleIcon = false
    /// 0 = off, 1 = when leaving the app (legacy 2 migrates to 1).
    private let pictureInPictureTiming = UISwitch()
    private weak var pipReturnContainer: UIView?
    private var pipReturnWasFullscreen = false
    private var pipReturnMask: UIInterfaceOrientationMask?
    private var pipReturnCaptured = false
    /// What the running session was started with; compared against what the head unit reports.
    private var liveDisplay: DisplayPlan?
    /// Screen reported by a browser in this run; saved history is diagnostic only.
    private var reportedScreen: CarScreen?
    private var browserGeometryResolvedForSession = false
    private var carLifeScreen: CarScreen?
    private var carLifeNegotiationTimeout: DispatchWorkItem?
    private var primaryViewer: UUID?
    private var screenAdaptation: DispatchWorkItem?
    private var screenAdaptationID: UUID?
    // A carried restart plan is not fresh evidence from the replacement viewer.
    private var browserReportSeenForSession = false
    /// Automatic restarts for lighter settings in this connection; at most two.
    private var autoRestarts = 0
    /// 0 = normal, 1 = 30 FPS, 2 = also at most 720p. Raised by CWL("自动重启") when a browser keeps hitching.
    private var lightLevel = 0
    private var restartingAutomatically = false
    private var pendingAutomaticRestart: UUID?
    private var pendingRestartReason: String?
    /// CarPlay keys under the inline video.
    private let controlBar = UIStackView()
    private let secureBrowserURLLabel = UILabel()
    private let secureBrowserCopyButton = UIButton(type: .system)
    private let secureBrowserRow = UIStackView()
    private let secureBrowserDisclosure = UIButton(type: .system)
    private let httpsExpandedKey = "browserHTTPSExpanded"
    private var httpsExpanded: Bool { UserDefaults.standard.bool(forKey: httpsExpandedKey) }
    private let browserCard = UIStackView()
    private let zeehoCard = UIStackView()
    private let zeehoCardStatus = UILabel()
    private let zeehoStatus = StatusLabel()
    private let zeehoAddressField = UITextField()
    private let zeehoSEPlusAddressField = UITextField()
    private let zeehoSEPlusAutomaticSwitch = UISwitch()
    private let zeeho62AutomaticSwitch = UISwitch()
    private let zeehoSEPlusFrameRateControl = ChoiceMenu(items: ZeehoFrameRate.allCases.map(\.title))
    private let zeehoSEPlusCanvasControl = ChoiceMenu(items: ZeehoCanvas.allCases.map(\.title))
    private let zeehoSEPlusVideoModeControl = ChoiceMenu(items: ZeehoVideoMode.allCases.map(\.title))
    private var selectedZeehoCanvas: ZeehoCanvas {
        ZeehoCanvas(rawValue: zeehoSEPlusCanvasControl.selectedSegmentIndex) ?? .wide
    }
    private var selectedZeehoVideoMode: ZeehoVideoMode {
        guard outputMode == .zeehoSEPlus else { return .transcode }
        let mode = ZeehoVideoMode(rawValue: zeehoSEPlusVideoModeControl.selectedSegmentIndex) ?? .transcode
        return mode.effective(for: selectedZeehoFrameRate)
    }
    private var audioPickerScope: String?
    private var audioPickerInitial: AudioOutputPreference?
    private var audioPickerPresented = false
    private var audioPickerTopologyChanged = false
    private var audioPreferenceScope: String {
        modeControl.selectedSegmentIndex == 1 ? currentPreferenceScope : "receiver-\(modeControl.selectedSegmentIndex)-\(currentPreferenceScope)"
    }
    private func observedAudioPreference() -> AudioOutputPreference? {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return SystemAudioRouteObservation(outputs: outputs).rememberablePreference
    }
    private func makeAudioRoutePicker() -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 48, height: 44))
        picker.prioritizesVideoDevices = false
        picker.tintColor = .systemBlue
        picker.activeTintColor = .systemBlue
        picker.accessibilityLabel = CWL("音频输出")
        picker.delegate = self
        return picker
    }
    func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        guard routePickerView !== airPlayRoutePicker else { return }
        audioPickerScope = audioPreferenceScope
        audioPickerInitial = observedAudioPreference()
        audioPickerTopologyChanged = false
        audioPickerPresented = true
    }
    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        guard routePickerView !== airPlayRoutePicker else { return }
        defer {
            audioPickerScope = nil; audioPickerInitial = nil; audioPickerPresented = false; audioPickerTopologyChanged = false
            reloadVisibleSettings()
        }
        guard !audioPickerTopologyChanged, let scope = audioPickerScope, scope == audioPreferenceScope,
              let current = observedAudioPreference(), current != audioPickerInitial else { return }
        // A route change while the system picker was open is observable, not proof of a tap.
        AudioOutputPreference.save(current, scope: scope)
    }
    private var audioRouteDescription: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map { "\($0.portName)（\($0.portType.rawValue)）" }.joined(separator: "、")
    }
    private var selectedZeehoFrameRate: ZeehoFrameRate {
        guard outputMode == .zeehoSEPlus else { return .fps25 }
        let rates = ZeehoFrameRate.allCases
        let index = max(0, min(zeehoSEPlusFrameRateControl.selectedSegmentIndex, rates.count - 1))
        return rates[index]
    }
    private var usesAutomaticZeehoAddress: Bool {
        if outputMode == .zeehoSEPlus { return zeehoSEPlusAutomaticSwitch.isOn }
        return (outputMode == .zeeho || outputMode == .zeehoAE2) && zeeho62AutomaticSwitch.isOn
    }
    private var activeZeehoAddressField: UITextField {
        outputMode == .zeehoSEPlus ? zeehoSEPlusAddressField : zeehoAddressField
    }
    private func updateZeehoStatus(_ message: String) {
        zeehoStatus.text = message
        zeehoCardStatus.text = message
        refreshDerPlayPanel()
    }
    private let cfmotoCard = UIStackView()
    private let cfmotoCardStatus = UILabel()
    private let cfmotoStatus = StatusLabel()
    private let cfmotoAddressField = UITextField()
    /// 春风 5 寸 / 6.2 寸共用地址与端口，只有画面规格不同。
    private var cfmotoProfile: CfmotoProfile? {
        switch outputMode {
        case .cfmoto5: return .fiveInch
        case .cfmoto62: return .sixInch
        default: return nil
        }
    }
    private func updateCfmotoStatus(_ message: String) {
        cfmotoStatus.text = message
        cfmotoCardStatus.text = message
        refreshDerPlayPanel()
    }
    private let ninebotCard = UIStackView()
    private var ninebotCardInstructions: UILabel?
    private static let ninebotFiveInstructions = CWL("连接仪表 Wi-Fi，先启动本机 CarPlay。没有画面时，再到九号出行开启投屏导航。")
    private static let ninebotOfficialInstructions = CWL("加入仪表 Wi-Fi 后，先在这里启动 CarPlay，再到九号出行开启投屏导航，并让九号出行留在后台。")
    private let ninebotCardStatus = UILabel()
    private let ninebotStatus = StatusLabel()
    private let ninebotAddressField = UITextField()
    private let ninebot43AddressField = UITextField()
    private var activeNinebotAddressField: UITextField { outputMode == .ninebot43 ? ninebot43AddressField : ninebotAddressField }
    private var ninebotInstructions: String {
        outputMode == .ninebot ? Self.ninebotFiveInstructions : Self.ninebotOfficialInstructions
    }
    private func updateNinebotStatus(_ message: String) {
        ninebotStatus.text = message
        ninebotCardStatus.text = message
        refreshDerPlayPanel()
    }
    private let tailingCard = UIStackView()
    private let tailingCardStatus = UILabel()
    private let tailingAddressField = UITextField()
    private let tailingStatus = StatusLabel()
    private func updateTailingStatus(_ message: String) {
        tailingStatus.text = message; tailingCardStatus.text = message
        refreshDerPlayPanel()
    }
    private let carLifeCard = UIStackView()
    private let airPlayCard = UIStackView()
    private let carLifeCardStatus = UILabel()
    private let airPlayCardStatus = UILabel()
    private let airPlayRoutePicker = AVRoutePickerView()
    private let airPlayRetryButton = UIButton(type: .system)
    private let browserURLLabel = UILabel()
    private let browserViewersLabel = StatusLabel()
    private let browserCopyButton = UIButton(type: .system)
    private let bluetoothSetupSwitch = UISwitch()
    private var needsNetworkDetails: Bool { modeControl.selectedSegmentIndex != 0 || bluetoothSetupSwitch.isOn }
    private let startButton = UIButton(type: .system)
    private var connectionControlLayer: ConnectionControlLayer?
    private var homeBackdropController: UIHostingController<DerPlayGlassBackdrop>?
    private let homeVisualContainer = UIView()
    private let derPlayTitle = UILabel()
    private let playbackHomeSlot = UIView()
    private let heading = UILabel()
    private let explanation = UILabel()
    private let statusLabel = StatusLabel()
    private let startupHint = StatusLabel()
    private var startupHintTask: DispatchWorkItem?
    private var startupHintGeneration = UUID()
    private let connectionHelp = UILabel()
    private let logView = UITextView()
    private let videoSurface = H264Surface()
    private let inlineVideoContainer = UIView()
    private let persistentVideoHost = PersistentVideoHost()
    private weak var homeVideoScroll: UIScrollView?
    private weak var homeFooter: UIView?
    private let homeViewportGuide = UILayoutGuide()
    private var homeViewportConstraints: [NSLayoutConstraint] = []
    private var frozenHomeViewportConstraints: [NSLayoutConstraint] = []
    private func freezeHomeViewport() {
        guard frozenHomeViewportConstraints.isEmpty else { return }
        view.layoutIfNeeded()
        // Freeze one safe-area viewport, not three independently sampled views.
        // The title, scroll and footer retain their native relative constraints.
        let frame = homeViewportGuide.layoutFrame
        guard let scroll = homeVideoScroll, scroll.bounds.width > 0, scroll.bounds.height > 0,
              frame.width > 0, frame.height > 0,
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) else { return }
        frozenHomeViewportConstraints = [
            homeViewportGuide.leadingAnchor.constraint(equalTo: homeVisualContainer.leadingAnchor, constant: frame.minX),
            homeViewportGuide.topAnchor.constraint(equalTo: homeVisualContainer.topAnchor, constant: frame.minY),
            homeViewportGuide.widthAnchor.constraint(equalToConstant: frame.width),
            homeViewportGuide.heightAnchor.constraint(equalToConstant: frame.height)
        ]
        NSLayoutConstraint.deactivate(homeViewportConstraints)
        NSLayoutConstraint.activate(frozenHomeViewportConstraints)
    }
    private func thawHomeViewport() {
        guard !frozenHomeViewportConstraints.isEmpty else { return }
        NSLayoutConstraint.deactivate(frozenHomeViewportConstraints)
        frozenHomeViewportConstraints = []
        NSLayoutConstraint.activate(homeViewportConstraints)
    }
    // The home column has a viewport-derived width. Keep it independent of the
    // SwiftUI dashboard's intrinsic width, which changes with status text.
    private var homeDashboardWidthConstraint: NSLayoutConstraint?
    private static let homePreviewCornerRadius: CGFloat = 22
    // UI-only target: never overwritten by session negotiation, decoded frames,
    // automatic restart or newly captured fullscreen safe-area evidence.
    private var homePreviewTarget: (width: Int, height: Int)?
    private var homePreviewTargetSettings: [String]?
    private var homePreviewHasCommitted = false
    private var homePreviewHasAppeared = false
    private var appliedInlineRaster: CGSize?
    private weak var homeDashboardHost: UIHostingController<DerPlayGlassDashboard>?
    private var homeDashboardLayoutPending = false
    private var dashboardStatusRefreshPending = false
    private var homeLayoutTransactionActive = false
    private var homeLayoutAnimator: UIViewPropertyAnimator?
    private var inlinePreviewRotated = false
    private var appliedInlineRotation = false
    private var rotatedCropCenterX: NSLayoutConstraint?
    private var rotatedCropCenterY: NSLayoutConstraint?
    private var rotatedCropCenterOffset: CGPoint = .zero
    private var homePreviewRecheckPending = false
    private var homePreviewAnimationID: UUID?
    private let inlineVideoShadow = PreviewGeometryAnchor()
    private var previewGeometrySyncPending = false
    private let derPlayPreviewPlaceholder = UIView()
    private let derPlayPreviewMessage = UILabel()
    private let glassDashboardState = DerPlayGlassDashboardState()
    private var browserCopyFeedbackGeneration = UUID()
    private let systemAppearanceObserver = DerPlaySystemAppearanceObserver(frame: .zero)
    private var inlineVideoConstraints: [NSLayoutConstraint] = []
    private let inlineCropLeft = UILayoutGuide()
    private let inlineCropTop = UILayoutGuide()
    private var appliedInlineCrop: CarPlayGeometryWire.Rect?
    private var sessionPreviewOperation: CarPlayGeometryWire.Rect?
    private lazy var pictureInPicture = CarPlayPictureInPicture(surface: videoSurface)
    private let keepAlive = BackgroundKeepAlive()
    private let headUnitOutput = ChoiceMenu(items: HeadUnitOutput.menuOrder.map(\.title))
    private enum HeadUnitOutput: Int {
        // Persisted in headUnitOutputV2. Append new modes after existing values.
        case browser, carLife, airPlay, tailing, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62
        // Display order is independent of the persisted raw values above.
        static let menuOrder: [Self] = [.airPlay, .browser, .carLife, .tailing, .ninebot43, .ninebot, .ninebotSeven, .zeeho, .zeehoSEPlus, .zeehoAE2, .cfmoto5, .cfmoto62]
        var menuIndex: Int { Self.menuOrder.firstIndex(of: self)! }
        var title: String {
            switch self {
            case .browser: return CWL("浏览器")
            case .carLife: return "CarLife"
            case .airPlay: return "AirPlay"
            case .ninebot43: return CWL("九号 4.3 寸")
            case .ninebot: return CWL("九号 5 寸")
            case .ninebotSeven: return CWL("九号 7 寸")
            case .tailing: return CWL("台铃 4.3 寸")
            case .zeeho: return CWL("极核 6.2 寸")
            case .zeehoSEPlus: return CWL("极核 SE+ 5/5.5 寸")
            case .zeehoAE2: return CWL("极核 AE2 Pro 5 寸")
            case .cfmoto5: return CWL("春风 5 寸")
            case .cfmoto62: return CWL("春风 6.2 寸")
            }
        }
        var ninebotMode: NinebotOutput.Mode? {
            switch self {
            case .ninebot: .fiveInch
            case .ninebotSeven: .sevenInch
            case .ninebot43: .fourThreeInch
            default: nil
            }
        }
        var zeehoProfile: TailingDisplayProfile? {
            switch self {
            case .zeeho: return .zeeho62
            case .zeehoAE2: return .zeehoAE2
            case .zeehoSEPlus: return .zeehoSEPlus
            default: return nil
            }
        }
        var cfmoto: Bool { self == .cfmoto5 || self == .cfmoto62 }
        var usesInstrumentWiFi: Bool { cfmoto || self == .tailing || zeehoProfile != nil || ninebotMode != nil }
    }
    private var airPlayStreamID: UUID?
    private var airPlayStreamURL: URL?
    private var airPlayPlayer: AVPlayer?
    private var airPlayRouteObservation: NSKeyValueObservation?
    private var airPlayItemObservation: NSKeyValueObservation?
    private var airPlayHealthTimer: Timer?
    private var airPlayLastVideoAt: TimeInterval?
    private var airPlayWaitingSince: TimeInterval?
    private var airPlaySourceWasStale = false
    private var airPlayTimeObservation: NSKeyValueObservation?
    private var airPlayDiagnostic = ""
    private var airPlayLastRecoveryAt: TimeInterval?
    private var airPlayRecoveryCount = 0
    private var airPlayTransportRecovery = DerPlayAirPlayRecoveryPolicy()
    private var airPlayBufferTelemetry = DerPlayAirPlayBufferTelemetry()
    private var airPlayTimelineTelemetry = DerPlayAirPlayTimelineTelemetry()
    private var airPlayProgressAnchor: (position: Double, uptime: TimeInterval)?
    private var airPlayTimelineStalled = false
    private static let lastAirPlayDeviceKey = "lastAirPlayDeviceName"
    private var airPlayReady = false
    private let airPlayStatus = StatusLabel()
    private func updateAirPlayStatus(_ message: String) {
        airPlayStatus.text = message
        airPlayCardStatus.text = message
        refreshDerPlayPanel()
        airPlayRoutePicker.isUserInteractionEnabled = airPlayReady
        airPlayRoutePicker.alpha = airPlayReady ? 1 : 0.45
        if airPlayReady {
            airPlayRoutePicker.accessibilityTraits.remove(.notEnabled)
        } else {
            airPlayRoutePicker.accessibilityTraits.insert(.notEnabled)
        }
    }
    private var outputMode: HeadUnitOutput {
        let index = headUnitOutput.selectedSegmentIndex
        return HeadUnitOutput.menuOrder.indices.contains(index) ? HeadUnitOutput.menuOrder[index] : .browser
    }
    private let carLifeAddressField = UITextField()
    private let carLifeStatus = StatusLabel()
    private func updateCarLifeStatus(_ message: String) {
        carLifeStatus.text = message
        carLifeCardStatus.text = message
        refreshDerPlayPanel()
    }
    struct DisplayPlan: Equatable {
        var width: Int; var height: Int; var fps: Int; var codec: VideoCodec; var iconWidthMM: Int
        var ratioAdjustedForMinimumSide = false
        var ratioUnsupported = false
        var localSafeAreaUsed = false
    }
    /// Local frames were dropped in the background; the display needs a new keyframe on return.
    private var skippedLocalVideo = false
    /// The session survives backgrounding through PiP or the silent keep-alive audio.
    private var canRunInBackground: Bool { keepAlive.isActuallyPlaying || pictureInPicture.canKeepSessionInBackground }
    private let passwordStatus = StatusLabel()
    private var videoHeight: NSLayoutConstraint!
    // R241: measured local fullscreen geometry is independent of external receiver profiles.
    private static let localDisplayEvidenceKey = "derplay.localPhoneFullscreenGeometry.v3"
    private var localDisplayEvidence: LocalPhoneGeometryEvidence?
    private var lastLocalDisplayCaptureReport: String?
    private var localDisplaySignatureSnapshot: LocalPhoneGeometryEvidence.ScreenSignature?
    private weak var localDisplayScene: UIWindowScene?
    // One native, pre-session measurement for a screen signature without valid cached insets.
    private var localCalibrationController: NativeVideoFullscreenController?
    private var localCalibrationID: UUID?
    private var localCalibrationPresented = false
    private var localCalibrationMayResume = false
    private var localCalibrationAttemptedSignature: LocalPhoneGeometryEvidence.ScreenSignature?
    private var localCalibrationResumeID: UUID?
    private var localCalibrationPortraitRequestID: UUID?
    private var localFullCanvasActive = false
    private var lastFullscreenGeometryEvidence: String?
    private var fullscreenGeometryHistory = FullscreenSafeAreaGeometry.EvidenceHistory()
    private var livePaneSnapshot: CarPlayGeometrySession.Snapshot?
    private var livePaneActive = false
    private var liveBMSWantsInteraction = false
    private var liveCardCoordinator = CarPlayContentCoordinator()
    private lazy var liveCardMount = CarPlayCardMount()
    private var liveCardGeneration: UUID?
    private var liveCardControlReady = false
    private weak var liveCardHost: UIView?

    private func stopLiveCards() {
        guard liveCardGeneration != nil else { return }
        liveCardGeneration = nil
        liveCardHost = nil
        liveCardCoordinator.stop()
        liveCardMount.stop()
    }

    private func refreshLiveCards(in container: UIView, plan: CarPlayGeometrySession.LayerPlan, projection: CarPlayPaneProjection) {
        guard liveCardControlReady, UIApplication.shared.applicationState == .active,
              container.window?.windowScene != nil,
              plan.backToFront.dropFirst(2).contains(where: { [.music, .phone, .navigationGuidance].contains($0.content) }),
              let snapshot = livePaneSnapshot,
              case let .defined(definition) = snapshot.definition else { stopLiveCards(); return }
        let safe = container.bounds.inset(by: container.safeAreaInsets)
        guard projection.display == plan.display, projection.bounds == container.bounds,
              projection.pixelError <= 0.5,
              plan.backToFront.dropFirst(2).allSatisfy({ entry in
                  projection.frame(entry.region).map { safe.contains($0) } == true
              }) else { stopLiveCards(); return }
        if liveCardHost !== container || liveCardGeneration.flatMap({ liveCardCoordinator.layout(generation: $0) }) != plan {
            stopLiveCards()
            // The installed video/BMS plan is authoritative. Do not start a
            // metadata generation for a different frozen preference plan.
            guard let panes = definition.panes,
                  CarPlayGeometrySession.LayerPlan.make(display: plan.display, panes: panes) == plan else { return }
            let token = liveCardCoordinator.start(display: plan.display, panes: panes)
            liveCardGeneration = token
            liveCardHost = container
            liveCardMount.start(generation: token, aboveSurfacesIn: container)
        }
        if let token = liveCardGeneration {
            liveCardMount.refresh(liveCardCoordinator, generation: token, projection: projection)
        }
    }
    // R397 local iPhone: the same preview container and renderer remain owned
    // by this root controller. No modal presentation or renderer reparenting.
    private var rootFullscreenMask: UIInterfaceOrientationMask?
    private var rootFullscreenMounted = false
    private var rootCardAnimationID: UUID?
    private var rootFullscreenHiddenAccessibilityViews: [(UIView, Bool)] = []
    private var fullscreenController: NativeVideoFullscreenController?
    // R440 candidate: let UIKit initiate cross-orientation presentation, not
    // a separate scene rotation followed by Zoom. A failed settled destination
    // disables this experiment for this controller; the next OEM entry uses R410.
    private var nativeCrossOrientationActive = false
    private var nativeCrossOrientationReady = false
    private var nativeCrossOrientationRejected = false
    private var nativeCrossOrientationReconciliationScheduled = false
    private var fullscreenStopPending = false
    private var inlineGeometryTransitionID: UUID?
    private var rootRotationDestinationSize: CGSize?
    private var inlinePortraitRecoveryPending = false
    private var inlinePortraitRecoveryID: UUID?
    private var inlinePortraitRecoveryRequestedID: UUID?
    private var inlinePortraitRecoveryFallbackID: UUID?
    private var settledPreviewReconciliationScheduled = false
    private var fullscreenContainer: UIView?
    private var fullscreenEntryID: UUID?
    private var fullscreenExitRotationID: UUID?
    // On iOS 18+, rotate the root scene first, then let UIKit perform its native
    // Zoom presentation from the same live preview card into the fullscreen host.
    private var localZoomOrientationPendingID: UUID?
    private var localZoomOrientationMask: UIInterfaceOrientationMask?
    private weak var localZoomOrientationScene: UIWindowScene?
    private var localZoomPresentation: (() -> Void)?
    private var fullscreenSurfaceConstraints: [NSLayoutConstraint] = []
    private var sessionHasVehicleButton = false
    override var prefersStatusBarHidden: Bool { rootFullscreenMounted }
    override var prefersHomeIndicatorAutoHidden: Bool { rootFullscreenMounted }
    private var displayedVideo = false
    private var identity: AccessoryIdentity?
    private weak var derPlayIdentityPicker: UIDocumentPickerViewController?
    private var derPlayIdentityImporting = false
    private var running = false { didSet { refreshDerPlayPanel() } }
    private var lastSettingsPlaybackState: [Bool] = []
    private var settingsPlaybackRefreshPending = false
    private var checkingForUpdates = false
    private var updateCheckTask: Task<Void, Never>?
    private var updateTimer: Timer?
    private weak var updateSheet: UIViewController?
    private var updateSheetAutomatic = false
    private static let projectURL = URL(string: "https://github.com/personroad/DerPlay")!
    private static let authorURL = URL(string: "https://v.douyin.com/x64M2NbYj0A/")!
    private var lines: [String] = []
    private var lastInlineTouchGateReport: String?
    private var launchedTransportTest = false

    private func updateHomeDashboardColumnWidth() {
        guard let scroll = homeVideoScroll, let widthConstraint = homeDashboardWidthConstraint else { return }
        let viewportWidth = scroll.bounds.width
        guard viewportWidth.isFinite, viewportWidth > 0 else { return }
        // Match the established home gutters and tablet cap, but make this a
        // required, concrete width instead of a priority-999 lower bound.
        // A short SwiftUI status label must never shrink the preview, menu card
        // and footer into a narrow intrinsic-content column.
        let targetWidth = min(max(0, viewportWidth - 32), 720)
        if abs(widthConstraint.constant - targetWidth) > 0.5 {
            widthConstraint.constant = targetWidth
            // An explicit proposal width lets the hosting controller report a
            // width-correct intrinsic height even for multiline/Dynamic Type rows.
            if targetWidth > 0, glassDashboardState.layoutWidth != targetWidth {
                glassDashboardState.layoutWidth = targetWidth
                homeDashboardHost?.view.invalidateIntrinsicContentSize()
            }
            log("R425 home column viewport=\(Int(viewportWidth.rounded()))pt width=\(Int(targetWidth.rounded()))pt")
        }
    }

    private var committingRootHomeDestination: Bool {
        homeLayoutTransactionActive && rootFullscreenMask != nil && !rootFullscreenMounted
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The root exit transaction commits the final preview explicitly.
        // Do not publish intermediate geometry from nested UIKit layout passes.
        guard !committingRootHomeDestination else { return }
        let homeGeometryIsFrozen = rootFullscreenMask != nil || inlineGeometryTransitionID != nil || inlinePortraitRecoveryPending || nativeCrossOrientationActive
        if !homeGeometryIsFrozen {
            updateHomeDashboardColumnWidth()
            if UIDevice.current.userInterfaceIdiom == .phone, let scene = viewIfLoaded?.window?.windowScene {
                prepareLocalDisplayGeometry(for: scene)
            }
            // Resolve the initial target in the first usable layout, not in a
            // deferred animation from the temporary construction-time ratio.
            if homePreviewTarget == nil, videoHeight != nil,
               viewIfLoaded?.window != nil, (homeDashboardWidthConstraint?.constant ?? 0) > 0 {
                updateVideoAspect()
            }
            scheduleHomeDashboardLayout()
            scheduleHomePreviewSpaceRecheck()
        }
        // The persistent host still follows the system-owned root bounds. The
        // dashboard, footer and control layer are not independently reconciled
        // while the root fullscreen session owns the scene geometry.
        layoutPersistentVideoCard()
        updateFullscreenSurfaceGeometry()
        if !homeGeometryIsFrozen {
            connectionControlLayer?.reconcileSettledLayout()
            updateInlinePreviewShadow()
        }
        refreshInlineInteraction()
        if rootFullscreenMounted { refreshFullscreenInteraction() }
        scheduleSettledPreviewReconciliation()
        scheduleNativeCrossOrientationReconciliation()
        if let pending = localZoomOrientationPendingID, let scene = localZoomOrientationScene,
           let mask = localZoomOrientationMask, inlineGeometryTransitionID == nil,
           rootOrientationMatches(mask, scene: scene), rootViewportMatches(mask) {
            DispatchQueue.main.async { [weak self] in
                self?.completeLocalZoomOrientation(pending, cancelled: false)
            }
        }
        captureLocalDisplayEvidence()
        scheduleLocalCalibrationResumeIfNeeded()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateFullscreenSurfaceGeometry()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let id = UUID()
        inlineGeometryTransitionID = id
        finishHomeLayoutForSystemTransition()
        rootRotationDestinationSize = rootFullscreenMask != nil ? size : nil
        if rootFullscreenMask != nil || inlinePortraitRecoveryPending || nativeCrossOrientationActive {
            connectionControlLayer?.setLayoutReconciliationSuspended(true)
        }
        // R445: keep the native backdrop visible in the common visual hierarchy.
        refreshInlineInteraction()
        if rootFullscreenMask != nil || nativeCrossOrientationActive { refreshFullscreenInteraction() }
        let rootFullscreenTransition = rootFullscreenMask != nil || nativeCrossOrientationActive
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self, self.inlineGeometryTransitionID == id else { return }
            // UIKit owns the root direction change and the destination layout.
            if !rootFullscreenTransition { self.updateVideoAspect() }
            else if self.rootFullscreenMask != nil { self.applyRootFullscreenRotationDestination() }
            self.view.layoutIfNeeded()
            self.layoutPersistentVideoCard()
            self.updateFullscreenSurfaceGeometry(force: true)
            self.fullscreenContainer?.layoutIfNeeded()
            if !rootFullscreenTransition { self.updateInlinePreviewShadow() }
        }) { [weak self] context in
            guard let self, self.inlineGeometryTransitionID == id else { return }
            self.finishInlineGeometryTransition(id)
            if let pending = self.localZoomOrientationPendingID {
                let cancelled = context.isCancelled
                DispatchQueue.main.async { [weak self] in
                    self?.completeLocalZoomOrientation(pending, cancelled: cancelled)
                }
            }
            self.scheduleNativeCrossOrientationReconciliation()
            self.settleRootFullscreen(cancelled: context.isCancelled)
        }
        if !registered {
            finishInlineGeometryTransition(id)
            if let pending = localZoomOrientationPendingID {
                completeLocalZoomOrientation(pending, cancelled: false)
            }
            settleRootFullscreen(cancelled: false)
            scheduleNativeCrossOrientationReconciliation()
        }
    }

    // The system coordinator owns both directions of the cross-orientation
    // layout change. No second card animation follows its completion.
    private func applyRootFullscreenRotationDestination() {
        view.layoutIfNeeded()
        if fullscreenExitRotationID != nil {
            unmountRootFullscreen()
            restoreRootPreviewHostOrder()
            connectionControlLayer?.reconcileRootTransitionLayout()
        } else if fullscreenEntryID != nil {
            mountRootFullscreen()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if navigationController?.topViewController === self {
            navigationController?.setNavigationBarHidden(true, animated: false)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        homePreviewHasAppeared = true
        applySoftwareAppearance()
        scheduleSettledPreviewReconciliation()
        refreshInlineInteraction()
        startForegroundMaintenance()
        installSystemAppearanceObserver()
        if !running { modeChanged() }
        scheduleLocalCalibrationResumeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.checkForUpdates(manual: false)
        }
        #if DEBUG
        if !launchedTransportTest, ProcessInfo.processInfo.arguments.contains("--test-same-device-transport") {
            launchedTransportTest = true
            revealSettings()
            testSameDeviceTransport()
        } else if !launchedTransportTest, ProcessInfo.processInfo.arguments.contains("--test-local-transport") {
            launchedTransportTest = true
            modeControl.selectedSegmentIndex = 1; modeChanged(); toggleReceiver()
        } else if !launchedTransportTest, let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--open-settings") {
            // Screenshots: --open-settings [display|screens|wifi|presets|vehicle|output|web|log|about|usage]
            launchedTransportTest = true
            revealSettings()
            let arguments = ProcessInfo.processInfo.arguments
            let pages: [String: () -> UIViewController] = [
                "display": displayPage, "screens": screensPage, "wifi": wifiPage, "presets": presetsPage,
                "vehicle": vehiclePage, "output": headUnitPage,
                "tailing": { [unowned self] in self.headUnitOutput.selectedSegmentIndex = HeadUnitOutput.tailing.menuIndex; self.headUnitOutputChanged(); return self.headUnitPage() },
                "web": headUnitPage, "log": logPage, "about": aboutPage,
                "usage": usagePage, "updates": aboutPage, "https": httpsSettingsPage,
                "thanks": { ContributionsViewController() }, "support": { DeveloperSupportViewController(openAlipayOnEntry: false) }, "support-auto": { DeveloperSupportViewController() },
                "support-info": { SupportInformationViewController() }]
            if arguments.indices.contains(index + 1), let make = pages[arguments[index + 1]] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    self?.settingsNavigation?.pushViewController(make(), animated: false)
                    if arguments[index + 1] == "updates" { self?.checkForUpdates() }
                }
            } else if arguments.indices.contains(index + 1), arguments[index + 1] == "history" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    self?.showVersionHistory()
                }
            }
        }
        #endif
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "DerPlay"
        derPlayTitle.text = "DerPlay"
        derPlayTitle.font = UIFont.systemFont(ofSize: 36, weight: .bold)
        derPlayTitle.textColor = DerPlayGlassPalette.accent
        derPlayTitle.adjustsFontSizeToFitWidth = true
        derPlayTitle.minimumScaleFactor = 0.75
        DerPlayGlassPalette.shadow(derPlayTitle, radius: 6, offset: 3)
        derPlayTitle.layer.shadowOpacity = 0.16
        derPlayTitle.textAlignment = .center; derPlayTitle.accessibilityTraits = .header
        // The title belongs to the home visual hierarchy, not an independently
        // animated navigation bar. Settings retains its own native navigation.
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .clear
        view.isOpaque = false
        view.tintColor = DerPlayGlassPalette.accent
        navigationItem.rightBarButtonItem = nil
        let navigationAppearance = UINavigationBarAppearance()
        navigationAppearance.configureWithTransparentBackground()
        navigationItem.standardAppearance = navigationAppearance
        navigationItem.scrollEdgeAppearance = navigationAppearance
        navigationItem.compactAppearance = navigationAppearance
        let backdrop = UIHostingController(rootView: DerPlayGlassBackdrop())
        homeBackdropController = backdrop
        addChild(backdrop)
        backdrop.view.backgroundColor = .clear
        backdrop.view.isUserInteractionEnabled = false
        backdrop.view.accessibilityElementsHidden = true
        backdrop.view.translatesAutoresizingMaskIntoConstraints = false
        homeVisualContainer.translatesAutoresizingMaskIntoConstraints = false
        homeVisualContainer.backgroundColor = .clear
        view.addSubview(homeVisualContainer)
        NSLayoutConstraint.activate([
            homeVisualContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            homeVisualContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            homeVisualContainer.topAnchor.constraint(equalTo: view.topAnchor),
            homeVisualContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        homeVisualContainer.insertSubview(backdrop.view, at: 0)
        derPlayTitle.translatesAutoresizingMaskIntoConstraints = false
        homeVisualContainer.addSubview(derPlayTitle)
        NSLayoutConstraint.activate([
            backdrop.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdrop.view.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        backdrop.didMove(toParent: self)
        locationManager.delegate = self
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.numberOfLines = 0

        explanation.font = .preferredFont(forTextStyle: .body); explanation.textColor = .secondaryLabel; explanation.numberOfLines = 0
        [heading, explanation, statusLabel, connectionHelp, networkSummary].forEach { $0.adjustsFontForContentSizeCategory = true; $0.lineBreakMode = .byWordWrapping }
        statusLabel.font = .preferredFont(forTextStyle: .headline); statusLabel.numberOfLines = 0
        statusLabel.textColor = .secondaryLabel
        for label in [carLifeStatus, airPlayStatus] {
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel; label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        let savedName = UserDefaults.standard.string(forKey: "receiverName")
        // Earlier default names follow the rename; a name the user typed is kept.
        let legacyDefaults: Set<String> = ["TDS Car Kit", "CarPlays", "CarWithin"]
        nameField.text = savedName.map { legacyDefaults.contains($0) ? "DerPlay" : $0 } ?? "DerPlay"
        ipField.text = ReceiverConfiguration.localIPv4Addresses().first
        let selectedPreset = WiFiPresetStore.selected()
        ssidField.text = selectedPreset?.ssid ?? UserDefaults.standard.string(forKey: "wifiSSID")
        ssidField.addTarget(self, action: #selector(networkNameChanged), for: .editingChanged)
        ssidField.addTarget(self, action: #selector(loadWiFiPassword), for: .editingDidEnd)
        passwordField.addTarget(self, action: #selector(wifiPasswordEdited), for: .editingChanged)
        openNetworkSwitch.addTarget(self, action: #selector(wifiPasswordEdited), for: .valueChanged)
        channelField.text = String(Int(selectedPreset?.channel ?? WiFiPresetStore.legacyChannel()))
        openNetworkSwitch.isOn = selectedPreset?.isOpen ?? false
        channelField.keyboardType = .numberPad
        channelField.placeholder = CWL("默认 36，一般无需修改")
        bluetoothSetupSwitch.addTarget(self, action: #selector(userConnectionModeChanged), for: .valueChanged)
        modeControl.selectedSegmentIndex = UIDevice.current.userInterfaceIdiom == .phone ? 1 : 0
        modeControl.isHidden = UIDevice.current.userInterfaceIdiom == .phone
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 1)
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 2)
        modeControl.addTarget(self, action: #selector(userConnectionModeChanged), for: .valueChanged)
        connectionHelp.font = .preferredFont(forTextStyle: .body)
        connectionHelp.textColor = .secondaryLabel; connectionHelp.numberOfLines = 0
        receiverPicker.configuration = DerPlayGlassPalette.nativeButtonConfiguration() ?? .bordered(); receiverPicker.showsMenuAsPrimaryAction = true
        startupHint.font = .preferredFont(forTextStyle: .footnote)
        startupHint.textColor = .secondaryLabel
        startupHint.numberOfLines = 0
        startupHint.adjustsFontForContentSizeCategory = true
        startupHint.isHidden = true
        let dashboardHost = makeDerPlayConnectionPanel()
        homeDashboardHost = dashboardHost
        NotificationCenter.default.addObserver(self, selector: #selector(dashboardStatusChanged(_:)), name: StatusLabel.didChange, object: nil)
        let stack = UIStackView(arrangedSubviews: [dashboardHost.view])
        configureSettingsControls()
        applySoftwareAppearance()
        installSystemAppearanceObserver()
        applyAppearance()
        refreshVideoOutputSummary()

        startButton.configuration = DerPlayGlassPalette.nativeButtonConfiguration(prominent: true) ?? .filled()
        startButton.addTarget(self, action: #selector(connectionPlaybackTapped), for: .touchUpInside)
        startButton.configuration?.cornerStyle = .capsule
        startButton.configuration?.baseBackgroundColor = DerPlayGlassPalette.startGreen
        startButton.configuration?.baseForegroundColor = .white
        startButton.tintColor = DerPlayGlassPalette.startGreen
        if !DerPlayGlassPalette.usesNativeButtonGlass {
            DerPlayGlassPalette.shadow(startButton, radius: 16, offset: 8)
        }
        startButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attributes = incoming
            attributes.font = .systemFont(ofSize: 22, weight: .semibold)
            return attributes
        }
        startButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        startButton.configuration?.image = UIImage(systemName: "play.fill")
        startButton.configuration?.imagePadding = 12
        startButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24)
        

        let browserIcon = UIImageView(image: UIImage(systemName: "globe"))
        browserIcon.tintColor = .systemGreen; browserIcon.contentMode = .scaleAspectFit
        browserIcon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let browserTitle = UILabel(); browserTitle.text = CWL("局域网浏览器访问")
        browserTitle.font = .preferredFont(forTextStyle: .headline); browserTitle.adjustsFontForContentSizeCategory = true
        let browserHeader = UIStackView(arrangedSubviews: [browserIcon, browserTitle])
        browserHeader.spacing = 8; browserHeader.alignment = .center
        browserURLLabel.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        browserURLLabel.adjustsFontSizeToFitWidth = true; browserURLLabel.minimumScaleFactor = 0.65
        browserURLLabel.textColor = .label
        browserViewersLabel.font = .preferredFont(forTextStyle: .footnote); browserViewersLabel.textColor = .secondaryLabel
        browserViewersLabel.numberOfLines = 0
        browserCopyButton.configuration = .tinted()
        browserCopyButton.configuration?.image = UIImage(systemName: "doc.on.doc")
        browserCopyButton.configuration?.imagePadding = 6
        browserCopyButton.setTitle(CWL("复制"), for: .normal)
        browserCopyButton.addTarget(self, action: #selector(copyVideoURL), for: .touchUpInside)
        browserCopyButton.setContentHuggingPriority(.required, for: .horizontal)
        browserCopyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let urlRow = UIStackView(arrangedSubviews: [browserURLLabel, browserCopyButton])
        urlRow.spacing = 10; urlRow.alignment = .center
        secureBrowserURLLabel.font = browserURLLabel.font
        secureBrowserURLLabel.adjustsFontSizeToFitWidth = true; secureBrowserURLLabel.minimumScaleFactor = 0.65
        secureBrowserCopyButton.configuration = .tinted()
        secureBrowserCopyButton.configuration?.image = UIImage(systemName: "doc.on.doc")
        secureBrowserCopyButton.configuration?.imagePadding = 6
        secureBrowserCopyButton.setTitle(CWL("复制"), for: .normal)
        secureBrowserCopyButton.addTarget(self, action: #selector(copySecureVideoURL), for: .touchUpInside)
        secureBrowserCopyButton.setContentHuggingPriority(.required, for: .horizontal)
        secureBrowserCopyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        secureBrowserRow.addArrangedSubview(secureBrowserURLLabel)
        secureBrowserRow.addArrangedSubview(secureBrowserCopyButton)
        secureBrowserRow.spacing = 10; secureBrowserRow.alignment = .center
        var disclosure = UIButton.Configuration.plain()
        disclosure.title = CWL("HTTPS（低延迟）")
        disclosure.imagePlacement = .trailing
        disclosure.imagePadding = 6
        disclosure.contentInsets = .zero
        secureBrowserDisclosure.configuration = disclosure
        secureBrowserDisclosure.contentHorizontalAlignment = .leading
        secureBrowserDisclosure.addTarget(self, action: #selector(toggleHTTPSAddress), for: .touchUpInside)
        func caption(_ text: String) -> UILabel {
            let label = UILabel(); label.text = text
            label.font = .preferredFont(forTextStyle: .caption1); label.textColor = .secondaryLabel
            return label
        }
        browserCard.addArrangedSubview(browserHeader)
        browserCard.addArrangedSubview(caption(CWL("兼容模式（HTTP）")))
        browserCard.addArrangedSubview(urlRow)
        browserCard.addArrangedSubview(secureBrowserDisclosure)
        browserCard.addArrangedSubview(secureBrowserRow)
        browserCard.addArrangedSubview(browserViewersLabel)
        configureOutputCard(browserCard)
        configureConnectionCard(carLifeCard, title: CWL("CarLife 连接"), symbol: "car.rear.fill", color: .systemGreen,
            instructions: CWL("让车机和 iPhone 连同一个 Wi-Fi。打开车机上的 CarLife，再启动本机 CarPlay。"),
            status: carLifeCardStatus)
        let carLifeSettings = UIButton(type: .system)
        carLifeSettings.configuration = .tinted()
        carLifeSettings.configuration?.title = CWL("连接模式")
        carLifeSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        carLifeCard.addArrangedSubview(carLifeSettings)

        configureConnectionCard(zeehoCard, title: "极核仪表连接", symbol: "scooter", color: .systemBlue,
            instructions: CWL("让 iPhone 加入极核仪表 Wi-Fi，打开仪表投屏后启动 CarPlay。"), status: zeehoCardStatus)
        let zeehoSettings = UIButton(type: .system)
        zeehoSettings.configuration = .tinted()
        zeehoSettings.configuration?.title = CWL("连接模式")
        zeehoSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        zeehoCard.addArrangedSubview(zeehoSettings)

        configureConnectionCard(cfmotoCard, title: "春风仪表连接", symbol: "scooter", color: .systemBlue,
            instructions: "让 iPhone 加入春风仪表 Wi-Fi，打开仪表投屏后启动 CarPlay。春风和极核同一套 PXC 协议（TCP 10920/10921/10922 + 10930 通知），由仪表回连后再逐帧拉画面。", status: cfmotoCardStatus)
        let cfmotoSettings = UIButton(type: .system)
        cfmotoSettings.configuration = .tinted()
        cfmotoSettings.configuration?.title = CWL("连接模式")
        cfmotoSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        cfmotoCard.addArrangedSubview(cfmotoSettings)
        ninebotCardInstructions = configureConnectionCard(ninebotCard, title: CWL("九号仪表连接"), symbol: "scooter", color: .systemBlue,
            instructions: Self.ninebotFiveInstructions, status: ninebotCardStatus)
        let ninebotSettings = UIButton(type: .system)
        ninebotSettings.configuration = .tinted()
        ninebotSettings.configuration?.title = CWL("连接模式")
        ninebotSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        ninebotCard.addArrangedSubview(ninebotSettings)
        configureConnectionCard(tailingCard, title: CWL("台铃 4.3 寸连接"), symbol: "scooter", color: .systemOrange,
            instructions: CWL("iPhone 加入仪表的 Wi-Fi，打开仪表投屏，再启动本机 CarPlay。画面在仪表上显示，操作在 iPhone 上完成。"),
            status: tailingCardStatus)
        let tailingSettings = UIButton(type: .system)
        tailingSettings.configuration = .tinted()
        tailingSettings.configuration?.title = CWL("连接模式")
        tailingSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        tailingCard.addArrangedSubview(tailingSettings)

        configureConnectionCard(airPlayCard, title: CWL("AirPlay 连接"), symbol: "airplayvideo", color: .systemBlue,
            instructions: CWL("接收设备与 iPhone 连同一 Wi-Fi。启动 CarPlay 后，可在这里选择设备。"),
            status: airPlayCardStatus)
        airPlayRoutePicker.prioritizesVideoDevices = true
        // Native route picker appearance is supplied by the SwiftUI overlay on iOS.
        airPlayRoutePicker.tintColor = .clear
        airPlayRoutePicker.activeTintColor = .clear
        airPlayRoutePicker.backgroundColor = .clear
        airPlayRoutePicker.layer.cornerRadius = 22
        airPlayRoutePicker.layer.masksToBounds = true
        airPlayRoutePicker.accessibilityLabel = CWL("选择 AirPlay 设备")
        airPlayRoutePicker.isUserInteractionEnabled = false
        airPlayRoutePicker.alpha = 0.45
        airPlayRoutePicker.accessibilityTraits.insert(.notEnabled)
        airPlayRetryButton.configuration = DerPlayGlassPalette.nativeButtonConfiguration() ?? .tinted()
        airPlayRetryButton.configuration?.title = CWL("重试 AirPlay")
        airPlayRetryButton.addAction(UIAction { [weak self] _ in self?.retryAirPlayTransport() }, for: .touchUpInside)
        airPlayRetryButton.isHidden = true
        airPlayCard.addArrangedSubview(airPlayRetryButton)

        inlineVideoContainer.isHidden = true
        inlineVideoContainer.clipsToBounds = true
        inlineVideoContainer.addLayoutGuide(inlineCropLeft)
        inlineVideoContainer.addLayoutGuide(inlineCropTop)
        inlineVideoContainer.layer.cornerRadius = Self.homePreviewCornerRadius
        inlineVideoContainer.backgroundColor = .black
        inlineVideoContainer.layer.cornerCurve = .continuous
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        restoreInlineVideoSurface()
        videoHeight = inlineVideoShadow.heightAnchor.constraint(equalTo: inlineVideoShadow.widthAnchor,
                                                                    multiplier: displayAspectHeight)
        videoHeight.priority = UILayoutPriority(999)
        videoHeight.isActive = true
        inlineVideoShadow.backgroundColor = .clear
        inlineVideoShadow.layer.cornerRadius = Self.homePreviewCornerRadius
        inlineVideoShadow.layer.cornerCurve = .continuous
        DerPlayGlassPalette.previewShadow(inlineVideoShadow)
        // One permanent arranged row owns the real CarPlay aspect ratio.
        // Placeholder and live renderer occupy this exact same geometry; only
        // their visibility changes, never the stack's arranged-subview list.
        inlineVideoContainer.translatesAutoresizingMaskIntoConstraints = true
        persistentVideoHost.addSubview(inlineVideoContainer)
        stack.insertArrangedSubview(inlineVideoShadow, at: 0)
        inlineVideoShadow.onGeometryChanged = { [weak self] in self?.schedulePreviewGeometrySync() }
        configureDerPlayPreview()
        updateInlineSurfaceGeometry()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshHomeButtonMaterials), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        logView.isEditable = false; logView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logView.backgroundColor = .secondarySystemBackground; logView.layer.cornerRadius = 12
        logView.heightAnchor.constraint(equalToConstant: 220).isActive = true
        transportProbeButton.addTarget(self, action: #selector(testSameDeviceTransport), for: .touchUpInside)
        stack.axis = .vertical; stack.alignment = .fill; stack.distribution = .fill
        stack.spacing = stackSpacing; stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // The SwiftUI host must fill the same column as the UIKit preview and footer.
        // Do not let its intrinsic content width shrink the entire dashboard column.
        dashboardHost.view.translatesAutoresizingMaskIntoConstraints = false
        dashboardHost.view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        dashboardHost.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .interactive
        scroll.delaysContentTouches = false
        // The video host is a sibling of the scroll, so the scroll pan never
        // participates in touches whose hit view is the video. No failure chain.
        homeVideoScroll = scroll
        scroll.delegate = self
        homeVisualContainer.addSubview(scroll); scroll.addSubview(stack)
        dashboardHost.didMove(toParent: self)
        // Keep the primary action reachable independently of dashboard scrolling.
        let footer = UIView()
        footer.backgroundColor = .clear
        footer.translatesAutoresizingMaskIntoConstraints = false
        playbackHomeSlot.translatesAutoresizingMaskIntoConstraints = false
        playbackHomeSlot.isUserInteractionEnabled = false
        homeVisualContainer.addSubview(footer); footer.addSubview(playbackHomeSlot)
        homeFooter = footer
        homeVisualContainer.addLayoutGuide(homeViewportGuide)
        homeViewportConstraints = [
            homeViewportGuide.leadingAnchor.constraint(equalTo: homeVisualContainer.leadingAnchor),
            homeViewportGuide.trailingAnchor.constraint(equalTo: homeVisualContainer.trailingAnchor),
            homeViewportGuide.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            homeViewportGuide.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ]
        NSLayoutConstraint.activate(homeViewportConstraints)
        NSLayoutConstraint.activate([
            derPlayTitle.topAnchor.constraint(equalTo: homeViewportGuide.topAnchor),
            derPlayTitle.leadingAnchor.constraint(equalTo: homeViewportGuide.leadingAnchor, constant: 16),
            derPlayTitle.trailingAnchor.constraint(equalTo: homeViewportGuide.trailingAnchor, constant: -16),
            derPlayTitle.heightAnchor.constraint(equalToConstant: 44),
            footer.leadingAnchor.constraint(equalTo: homeViewportGuide.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: homeViewportGuide.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: homeViewportGuide.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: derPlayTitle.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: homeViewportGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: homeViewportGuide.trailingAnchor),
            playbackHomeSlot.topAnchor.constraint(equalTo: footer.topAnchor, constant: 8),
            playbackHomeSlot.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -8),
            playbackHomeSlot.centerXAnchor.constraint(equalTo: footer.centerXAnchor),
            playbackHomeSlot.widthAnchor.constraint(equalTo: stack.widthAnchor),
            playbackHomeSlot.heightAnchor.constraint(equalToConstant: 80)
        ])
        // Pin the home column to the viewport-derived width. The width is
        // updated in viewDidLayoutSubviews and capped at 720pt on iPad.
        let homeColumnWidth = stack.widthAnchor.constraint(equalToConstant: 0)
        homeDashboardWidthConstraint = homeColumnWidth
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            dashboardHost.view.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.centerXAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerXAnchor),
            homeColumnWidth
        ])
        let connectionLayer = ConnectionControlLayer(button: startButton, homeSlot: playbackHomeSlot)
        connectionLayer.translatesAutoresizingMaskIntoConstraints = false
        homeVisualContainer.addSubview(persistentVideoHost)
        homeVisualContainer.addSubview(connectionLayer)
        NSLayoutConstraint.activate([
            connectionLayer.topAnchor.constraint(equalTo: view.topAnchor),
            connectionLayer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            connectionLayer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            connectionLayer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        connectionControlLayer = connectionLayer
        connectionLayer.onBeginOpening = { [weak self] in self?.prepareConnectionLayer() ?? false }
        connectionLayer.onClosed = { [weak self] in self?.finishConnectionLayer() }
        connectionLayer.canDrag = { [weak self] in
            guard let self, self.presentedViewController == nil, !self.opensCertificateAfterConnectionClose else { return false }
            guard let navigation = self.settingsNavigation else { return true }
            return navigation.parent === self && navigation.presentedViewController == nil && navigation.transitionCoordinator == nil
        }
        receiver.onLog = { [weak self] in self?.log($0) }; bluetooth.onLog = { [weak self] in self?.log($0) }
        receiver.onControlConnected = { [weak self] in
            self?.sameDevice.didConnectControl()
            self?.liveCardControlReady = true
            self?.updateFullscreenSurfaceGeometry()
        }
        receiver.onControlRetired = { [weak self] in
            self?.sameDevice.didRetireControl()
            // Connection callbacks do not carry per-peer identity. Fail closed on any retirement.
            self?.liveCardControlReady = false
            self?.stopLiveCards()
        }
        receiver.onVideo = { [weak self] units, codec in
            guard let self, self.running else { return }
            if self.outputMode == .airPlay { self.airPlayLastVideoAt = ProcessInfo.processInfo.systemUptime }
            // Nothing local is visible in the background without PiP: save the decoding work.
            // The browser output is fed before this callback and keeps running.
            if (self.outputMode == .zeehoSEPlus && UIApplication.shared.applicationState != .active)
                || (UIApplication.shared.applicationState == .background && !self.pictureInPicture.canKeepSessionInBackground) {
                self.skippedLocalVideo = true; return
            }
            let previousCanvasMatch = self.localFullCanvasRasterMatches
            let previousRaster = self.videoSurface.reportedVideoRaster
            let previousPresentation = self.videoSurface.reportedVideoPresentationSize
            let previouslyDisplayed = self.displayedVideo
            defer {
                if previouslyDisplayed && (previousRaster != self.videoSurface.reportedVideoRaster
                    || previousPresentation != self.videoSurface.reportedVideoPresentationSize) {
                    self.updateVideoAspect()
                    if self.videoSurface.superview === self.inlineVideoContainer {
                        self.refreshInlineInteraction()
                    }
                }
                if previousCanvasMatch != self.localFullCanvasRasterMatches {
                    self.updateFullscreenSurfaceGeometry()
                } else if previousRaster != self.videoSurface.reportedVideoRaster
                    || previousPresentation != self.videoSurface.reportedVideoPresentationSize
                    || previouslyDisplayed != self.displayedVideo {
                    // A format change or first frame can affect the live pane even
                    // when full-canvas eligibility stays false. Re-evaluate once.
                    self.updateFullscreenSurfaceGeometry()
                }
            }
            do {
                try self.videoSurface.enqueue(accessUnit: units, codec: codec)
                if !self.displayedVideo {
                    if self.homeLayoutAnimator == nil { self.view.layoutIfNeeded() }
                    let fadePreview = UIDevice.current.userInterfaceIdiom == .phone
                        && self.viewIfLoaded?.window != nil && UIApplication.shared.applicationState == .active
                        && self.presentedViewController == nil && !UIAccessibility.isReduceMotionEnabled
                    if fadePreview { self.videoSurface.alpha = 0 }
                    self.inlineVideoContainer.isHidden = false
                    self.displayedVideo = true; self.statusLabel.text = CWL("CarPlay窗口已开启")
                    // The arranged anchor must be visible before its geometry is read.
                    self.performHomeLayoutMutation(animated: self.homeDashboardCanAnimateContent) {
                        self.refreshDerPlayPanel()
                        self.refreshDashboardStatus()
                        self.updateVideoAspect()
                    }
                    self.refreshInlineInteraction()
                    self.schedulePreviewGeometrySync()
                    if fadePreview {
                        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                            self.videoSurface.alpha = 1
                        }
                    }
                    self.startRuntimeNetworkRecoveryIfNeeded()
                    self.clearStartupHint()
                    self.networkStartupTask?.cancel()
                    self.networkStartupTask = nil
                    self.log(CWL("视频已送入本机显示层"))
                    if UIDevice.current.userInterfaceIdiom == .pad { self.showFullscreen() }
                    self.updatePictureInPicturePolicy()
                    if self.outputMode == .browser { self.scheduleScreenAdaptation() }
                }
                self.pictureInPicture.sourceMayBeReady()
            } catch {
                self.statusLabel.text = CWL("视频显示异常")
                self.log(CWL("视频显示失败：{1}", [String(describing: error.localizedDescription)]))
            }
        }
        antBMS.onLog = { [weak self] in self?.log($0) }
        antBMS.onImage = { [weak self] image, configuration in
            self?.receiver.setBMSOverlay(image, configuration: configuration)
        }
        antBMS.onDisplayEnabledChanged = { [weak self] in
            // Only a user enable/disable changes the split, not incoming telemetry.
            self?.updateFullscreenSurfaceGeometry()
        }
        antBMS.attach(to: videoSurface)
        antBMS.setPreviewCardSuppressed(usesLocalPhoneGeometry)
        videoSurface.onLog = { [weak self] in self?.log($0) }
        videoSurface.onKeyframeNeeded = { [weak self] reason in
            guard let self else { return }
            if self.outputMode == .zeehoSEPlus, UIApplication.shared.applicationState != .active { return }
            // In the background without PiP nothing is drawn locally; asking for keyframes then
            // would only bloat the browser stream with repeated IDRs.
            guard UIApplication.shared.applicationState != .background || self.pictureInPicture.canKeepSessionInBackground else { return }
            self.receiver.requestKeyFrame(reason: reason)
        }
        videoSurface.onTouches = { [weak self] points in
            self?.receiver.touches(source: "local", points)
        }
        receiver.onZeehoState = { [weak self] message in
            guard let self, self.running, self.outputMode.zeehoProfile != nil else { return }
            self.updateZeehoStatus(message)
        }
        receiver.onCfmotoState = { [weak self] message in
            guard let self, self.running, self.outputMode.cfmoto else { return }
            self.updateCfmotoStatus(message)
        }
        receiver.onNinebotState = { [weak self] message in
            guard let self, self.running, self.outputMode.ninebotMode != nil else { return }
            self.updateNinebotStatus(message)
        }
        receiver.onTailingState = { [weak self] message in
            guard let self, self.running, self.outputMode == .tailing else { return }
            self.updateTailingStatus(message)
        }
        receiver.onCarLifeState = { [weak self] message in
            guard let self, self.running, self.outputMode == .carLife else { return }
            self.updateCarLifeStatus(message)
        }
        // R252: the OEM vehicle icon controls only the live preview/fullscreen transition.
        // It never opens settings or changes the active CarPlay session.
        receiver.onCarUIRequested = { [weak self] in self?.handleCarPlayVehicleButtonRequest() }
        receiver.onAirPlayReady = { [weak self] id in
            guard let self, self.running, self.outputMode == .airPlay,
                  self.airPlayStreamID == id, !self.airPlayReady else { return }
            self.airPlayReady = true
            self.startAirPlayTransport()
        }
        receiver.onVideoOutputState = { [weak self] message in
            self?.portStatus.text = message
            self?.browserViewersLabel.text = message
            self?.refreshDerPlayPanel()
            if let self, self.outputMode == .airPlay, self.running, !self.airPlayReady { self.updateAirPlayStatus(message) }
        }
        pictureInPicture.onLog = { [weak self] in self?.log($0) }
        pictureInPicture.onFailure = { [weak self] in
            guard let self, self.running else { return }
            if UIApplication.shared.applicationState == .background {
                if !self.keepAlive.isRunning { self.stop() }
            } else {
                self.statusLabel.text = CWL("画中画未开启，可点「画中画」重试")
            }
        }
        pictureInPicture.onStopped = { [weak self] in
            guard let self, self.running else { return }
            if UIApplication.shared.applicationState == .background {
                if !self.keepAlive.isRunning { self.stop() }
            } else {
                self.resumeLocalVideo()
                self.reconcilePictureInPicturePresentation()
                self.pipReturnCaptured = false
                self.pipReturnContainer = nil
                self.pipReturnMask = nil
            }
        }
        keepAlive.onLog = { [weak self] in self?.log($0) }
        pictureInPicture.onRestore = { [weak self] completion in
            guard let self else { completion(false); return }
            self.restorePictureInPicturePresentation(completion: completion)
        }
        receiver.onFailure = { [weak self] in self?.stop() }

        bluetooth.onFailure = { [weak self] message in
            self?.stop()
            self?.statusLabel.text = message
        }
        bluetooth.onAdvertising = { [weak self] in
            guard let self, self.running else { return }
            self.statusLabel.text = CWL("蓝牙广播已开启，正在等待 iPhone")
        }
        controlBrowser.onLog = { [weak self] in self?.log($0) }
        receiverBrowser.onLog = { [weak self] in self?.log($0) }
        receiverBrowser.onTargets = { [weak self] targets in
            guard let self, !self.running, self.modeControl.selectedSegmentIndex == 2 else { return }
            if let selected = self.remoteTarget, !targets.contains(selected) { self.remoteTarget = nil }
            self.receiverPicker.isEnabled = !targets.isEmpty
            self.receiverPicker.setTitle(self.remoteTarget.map { "\($0.name) · \($0.address)" }
                ?? (targets.isEmpty ? CWL("正在搜索 iPad 接收端…") : CWL("选择 iPad 接收端")), for: .normal)
            self.receiverPicker.menu = UIMenu(children: targets.map { target in
                UIAction(title: target.name, subtitle: "\(target.address):\(target.port)") { [weak self] _ in
                    self?.remoteTarget = target
                    self?.receiverPicker.setTitle("\(target.name) · \(target.address)", for: .normal)
                }
            })
        }
        sameDevice.onStage = { [weak self] message in
            guard let self, self.running, !self.displayedVideo else { return }
            if self.modeControl.selectedSegmentIndex == 2 {
                self.statusLabel.text = CWL("正在连接 iPad…")
            } else {
                self.statusLabel.text = CWL("正在连接 CarPlay…")
                self.scheduleStartupHint()
            }
        }
        sameDevice.onLog = { [weak self] in self?.log($0) }
        sameDevice.onFinished = { [weak self] message in
            self?.stop()
            self?.statusLabel.text = message
        }
        #if DEBUG
        // Clears screens recorded by automated tests with a simulated browser.
        if ProcessInfo.processInfo.arguments.contains("--reset-car-screens") {
            CarScreenStore.screens().forEach { CarScreenStore.remove($0.key) }
            refreshScreenMenu()
        }
        #endif
        wifiPathMonitor.pathUpdateHandler = { [weak self] path in
            let wifiAvailable = path.status == .satisfied
            DispatchQueue.main.async {
                guard let self else { return }
                self.handleRuntimeWiFiPathChange(wifiAvailable)
                self.refreshNetworkAddresses()
            }
        }
        wifiPathMonitor.start(queue: DispatchQueue(label: "CarWithin.wifiPath"))
        loadIdentity()
        loadWiFiPassword()
        modeChanged()
        #if targetEnvironment(macCatalyst)
        log(CWL("正在 Mac Catalyst 上运行原生 UIKit 接收端"))
        #elseif targetEnvironment(simulator)
        log(CWL("模拟器无法验证蓝牙和 CoreAccessories 真机能力"))
        #else
        log(CWL("正在 iPhone/iPad 真机上运行"))
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(foregrounded), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(airPlayAudioRouteChanged(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil)
    }
    deinit {
        wifiPathMonitor.cancel()
        networkStartupTask?.cancel()
        updateTimer?.invalidate()
        airPlayHealthTimer?.invalidate()
        runtimeNetworkRecoveryWork?.cancel()
    }

    /// Periodic UI maintenance is foreground-only; background audio/PiP owns its own session.
    private func startForegroundMaintenance() {
        guard UIApplication.shared.applicationState == .active else { return }
        if updateTimer == nil {
            updateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                self?.checkForUpdates(manual: false)
            }
        }
        startAirPlayHealthTimerIfNeeded()
        if runtimeNetworkRecovery.hasPendingRecovery { scheduleRuntimeNetworkRecoveryCheck() }
    }

    private func pauseForegroundMaintenance() {
        airPlayTimelineTelemetry.reset()
        updateTimer?.invalidate(); updateTimer = nil
        updateCheckTask?.cancel(); updateCheckTask = nil
        airPlayHealthTimer?.invalidate(); airPlayHealthTimer = nil
        cancelScreenAdaptation()
        runtimeNetworkRecoveryWork?.cancel(); runtimeNetworkRecoveryWork = nil
    }

    private func startAirPlayHealthTimerIfNeeded() {
        guard UIApplication.shared.applicationState == .active,
              running, outputMode == .airPlay, airPlayPlayer != nil, airPlayHealthTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshAirPlayPlaybackStatus() }
        RunLoop.main.add(timer, forMode: .common)
        airPlayHealthTimer = timer
    }

    /// Presets are listed on their own settings page; refresh it if it is open.
    private func refreshWiFiPresetMenu() { reloadVisibleSettings() }
    private func applyWiFiPreset(_ preset: WiFiPreset) {
        WiFiPresetStore.select(preset.ssid)
        ssidField.text = preset.ssid
        channelField.text = String(preset.channel)
        openNetworkSwitch.isOn = preset.isOpen
        passwordField.text = ""
        passwordLoadedForSSID = nil
        loadWiFiPassword()
        refreshWiFiPresetMenu(); refreshNetworkSummary()
    }
    private func saveCurrentWiFiPreset(completion: @escaping (Bool) -> Void) {
        guard !wifiAddSavePending, !wifiPasswordReadPending else { completion(false); return }
        let ssid = ssidField.text ?? ""
        let channelText = channelField.text ?? ""
        let channel = channelText.isEmpty ? UInt8(36) : UInt8(channelText)
        guard !ssid.isEmpty, ssid.utf8.count <= 32, let channel, (1...196).contains(channel) else {
            passwordStatus.text = CWL("请输入有效的 Wi-Fi 名称和 1–196 的兼容信道。"); completion(false); return
        }
        let password = openNetworkSwitch.isOn ? "" : (passwordField.text ?? "")
        guard openNetworkSwitch.isOn || (8...63).contains(password.utf8.count) else {
            passwordStatus.text = CWL("Wi-Fi 密码需要 8–63 字节。"); completion(false); return
        }
        let isOpen = openNetworkSwitch.isOn
        wifiAddSavePending = true
        wifiAddSaveQueue.async { [weak self] in
            let result: Result<Bool, Error> = Result {
                try WiFiCredentials.save(password, for: ssid)
                return WiFiCredentials.isTemporary(for: ssid)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wifiAddSavePending = false
                switch result {
                case .success(let temporary):
                    WiFiPresetStore.upsert(ssid: ssid, channel: channel, isOpen: isOpen)
                    self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已保存 Wi-Fi 预设“{1}”", [ssid])
                    completion(true)
                case .failure(let error):
                    self.passwordStatus.text = CWL("保存 Wi-Fi 预设失败：{1}", [error.localizedDescription])
                    completion(false)
                }
                self.refreshWiFiPresetMenu()
            }
        }
    }
    @objc private func displaySettingChanged() {
        guard !running, !waitingForNetwork else { return }
        if !followsCarScreen { clearCarLifeProfileProjection() }
        saveDisplaySettings()
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
        // Do not detach a native pull-down menu's source during its dismissal.
        // Connection-page display choices do not change the row structure.
        if let page = settingsNavigation?.topViewController as? SettingsPageController,
           page.title == CWL("连接设置") {
            page.refreshDetails()
        } else {
            reloadVisibleSettings()
        }
    }
    private func clearCarLifeProfileProjection() {
        if let index = carLifeProfileDefaultIndex { resolutionControl.selectedSegmentIndex = index }
        carLifeProfileDefaultIndex = nil
        if let index = carLifeProfileDefaultIconIndex { iconSizeControl.selectedSegmentIndex = index }
        carLifeProfileDefaultIconIndex = nil
        if let index = carLifeProfileDefaultDrive { driveControl.selectedSegmentIndex = index }
        carLifeProfileDefaultDrive = nil
        carLifeProfileDock = nil
        if let index = carLifeProfileDefaultFPSIndex { frameRateControl.selectedSegmentIndex = index }
        carLifeProfileDefaultFPSIndex = nil
        if let index = carLifeProfileDefaultCodecIndex { codecControl.selectedSegmentIndex = index }
        carLifeProfileDefaultCodecIndex = nil
        lastCarLifeGeometry = nil
        applyAppearance()
    }
    @objc private func rememberCarLifeResolution() {
        guard !running, !waitingForNetwork, outputMode == .carLife, followsCarScreen,
              modeControl.selectedSegmentIndex == 1, carLifeProfileDefaultIndex != nil,
              lastCarLifeGeometry != nil else { return }
        saveMatchedCarLifeLayout()
    }
    @discardableResult
    private func saveMatchedCarLifeLayout() -> Bool {
        guard outputMode == .carLife, followsCarScreen, modeControl.selectedSegmentIndex == 1,
              carLifeProfileDefaultIndex != nil, let geometry = lastCarLifeGeometry else { return false }
        let index = resolutionControl.selectedSegmentIndex
        let iconIndex = iconSizeControl.selectedSegmentIndex
        guard ReceiverConfiguration.resolutions.indices.contains(index),
              ReceiverConfiguration.iconSizes.indices.contains(iconIndex) else { return false }
        let store = DeviceProfilePolicy()
        let old = store.lookup(scope: currentPreferenceScope, evidence: geometry)
            ?? .init(resolutionIndex: index, aspectRatio: "auto", sizeMode: 0)
        return store.save(old.replacingLayout(resolutionIndex: index,
            iconWidthMM: ReceiverConfiguration.iconSizes[iconIndex].widthMM,
            appearance: 0, dockPosition: effectiveDock.rawValue,
            rightHandDrive: driveControl.selectedSegmentIndex == 1,
            carButton: true)
            .replacingVideo(fps: [0, 30, 60][max(0, frameRateControl.selectedSegmentIndex)],
                            codec: ["auto", "h264", "h265"][max(0, codecControl.selectedSegmentIndex)]),
            scope: currentPreferenceScope, evidence: geometry)
    }
    private func saveDisplaySettings() {
        let defaults = UserDefaults.standard
        defaults.set(carLifeProfileDefaultIndex ?? resolutionControl.selectedSegmentIndex, forKey: "displayResolutionIndex")
        defaults.set(aspectRatioControl.selectedTitle, forKey: "displayAspectRatio")
        defaults.set([0, 30, 60][max(0, carLifeProfileDefaultFPSIndex ?? frameRateControl.selectedSegmentIndex)], forKey: "displayMaxFPS")
        defaults.set(["auto", "h264", "h265"][max(0, carLifeProfileDefaultCodecIndex ?? codecControl.selectedSegmentIndex)], forKey: "videoCodec")
        defaults.set(sizeModeControl.selectedSegmentIndex, forKey: "displaySizeMode")
        defaults.set(ReceiverConfiguration.iconSizes[max(0, carLifeProfileDefaultIconIndex ?? iconSizeControl.selectedSegmentIndex)].widthMM, forKey: "widthPhysicalMM")
        defaults.set(selectedPerformance.rawValue, forKey: "browserPerformance")
        defaults.set(autoRestartSwitch.isOn, forKey: "autoRestart")
        defaults.set(showTouchesSwitch.isOn, forKey: "showTouches")
    }
    private var selectedPerformance: BrowserPerformance { BrowserPerformance.allCases[max(0, performanceControl.selectedSegmentIndex)] }
    private var followsCarScreen: Bool { sizeModeControl.selectedSegmentIndex == 0 }
    /// Only current-session reports are actual external screens. Saved browser ratio is a separate provisional input.
    private var targetScreen: CarScreen? {
        if outputMode == .carLife { return carLifeScreen }
        return outputMode == .browser && videoOutputSwitch.isOn ? reportedScreen : nil
    }

    // History is only provisional geometry, never a live viewer or codec capability.
    private func browserHistoricalRatio() -> (width: Int, height: Int)? {
        guard outputMode == .browser, videoOutputSwitch.isOn, followsCarScreen,
              modeControl.selectedSegmentIndex == 1 else { return nil }
        return BrowserInitialGeometry.savedRatio(history: CarScreenStore.preferred(), landscapeBounds: displayGeometryBounds())
    }

    // Only the local iPhone mode uses measured landscape safe-area evidence.
    // The screen signature is available independently of any CarPlay session;
    // a cache miss can be resolved by a real preconnection landscape layout.
    private var usesLocalPhoneGeometry: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && isLocalCarPlayOnly
    }
    private var usesLocalPhoneAutoGeometry: Bool {
        usesLocalPhoneGeometry && followsCarScreen
    }

    private func localDisplaySignature(for scene: UIWindowScene) -> LocalPhoneGeometryEvidence.ScreenSignature {
        let screen = scene.screen
        let logical = screen.bounds.size, native = screen.nativeBounds.size
        return .init(logicalShortSide: Double(min(logical.width, logical.height)),
                     logicalLongSide: Double(max(logical.width, logical.height)),
                     nativeShortSide: Double(min(native.width, native.height)),
                     nativeLongSide: Double(max(native.width, native.height)),
                     scale: Double(screen.scale), nativeScale: Double(screen.nativeScale),
                     systemVersion: ProcessInfo.processInfo.operatingSystemVersionString)
    }

    /// Capture device-level display facts as soon as the app window is attached.
    /// Landscape safe-area insets remain a separate measurement and are only
    /// accepted from a settled, real fullscreen landscape layout.
    @discardableResult
    private func prepareLocalDisplayGeometry(for scene: UIWindowScene) -> LocalPhoneGeometryEvidence.ScreenSignature {
        let signature = localDisplaySignature(for: scene)
        localDisplayScene = scene
        guard localDisplaySignatureSnapshot != signature else { return signature }
        localDisplaySignatureSnapshot = signature
        localDisplayEvidence = nil
        if let data = UserDefaults.standard.data(forKey: Self.localDisplayEvidenceKey), data.count <= 4096,
           let saved = try? JSONDecoder().decode(LocalPhoneGeometryEvidence.self, from: data),
           saved.signature == signature,
           saved.measurementDirection == UIInterfaceOrientation.landscapeLeft.rawValue || saved.measurementDirection == UIInterfaceOrientation.landscapeRight.rawValue,
           saved.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil {
            localDisplayEvidence = saved
        }
        log("R320 local display profile captured before CarPlay: logical=\(Int(signature.logicalLongSide))x\(Int(signature.logicalShortSide)) native=\(Int(signature.nativeLongSide))x\(Int(signature.nativeShortSide)) scale=\(signature.scale)/\(signature.nativeScale)")
        return signature
    }

    private func captureLocalDisplayEvidence() {
        guard usesLocalPhoneGeometry else { return }
        guard fullscreenEntryID == nil, fullscreenExitRotationID == nil else { return }
        let measurement: (UIViewController, UIView)
        if rootFullscreenMounted, let container = fullscreenContainer, inlineGeometryTransitionID == nil {
            measurement = (self, container)
        } else if let controller = fullscreenController, let container = fullscreenContainer {
            guard !controller.geometryTransitioning else { return }
            measurement = (controller, container)
        } else if localCalibrationPresented, localCalibrationMayResume, let controller = localCalibrationController,
                  let container = controller.viewIfLoaded {
            // This is a genuine native landscape view before the receiver starts,
            // not a rotated portrait safe area or a transformed video surface.
            measurement = (controller, container)
        } else { return }
        let (controller, container) = measurement
        guard (controller as? NativeVideoFullscreenController)?.geometryTransitioning != true, !controller.isBeingDismissed,
              !controller.isBeingPresented, (rootFullscreenMounted || controller.viewIfLoaded === container),
              let window = container.window, let scene = window.windowScene,
              scene === localDisplayScene else { return }
        // A fullScreen presentation can detach the presenting home view. Read
        // the active destination's window, not the detached source's window.
        let signature = prepareLocalDisplayGeometry(for: scene)
        guard scene.activationState == .foregroundActive, scene.interfaceOrientation.isLandscape,
              container.bounds.width > container.bounds.height,
              container.bounds.size == window.bounds.size,
              scene.statusBarManager?.isStatusBarHidden == true,
              controller.transitionCoordinator == nil else {
            let report = "R396 safe-area measurement deferred: active=\(scene.activationState == .foregroundActive) orientation=\(scene.interfaceOrientation.rawValue) landscapeBounds=\(container.bounds.width > container.bounds.height) windowMatch=\(container.bounds.size == window.bounds.size) statusHidden=\(scene.statusBarManager?.isStatusBarHidden == true) transition=\(controller.transitionCoordinator != nil)"
            if report != lastLocalDisplayCaptureReport {
                lastLocalDisplayCaptureReport = report
                log(report)
            }
            return
        }
        lastLocalDisplayCaptureReport = nil
        guard let geometry = FullscreenSafeAreaGeometry.plan(
            bounds: container.bounds,
            safeAreaInsets: FullscreenSafeAreaGeometry.Insets(top: container.safeAreaInsets.top,
                left: container.safeAreaInsets.left, bottom: container.safeAreaInsets.bottom,
                right: container.safeAreaInsets.right),
            orientation: .landscape) else { return }
        let content = geometry.contentRect
        let evidence = LocalPhoneGeometryEvidence(signature: signature, width: Double(content.width), height: Double(content.height),
            containerWidth: Double(container.bounds.width), containerHeight: Double(container.bounds.height),
            measuredInsets: .init(top: Double(container.safeAreaInsets.top), left: Double(container.safeAreaInsets.left),
                                  bottom: Double(container.safeAreaInsets.bottom), right: Double(container.safeAreaInsets.right)),
            measurementDirection: scene.interfaceOrientation.rawValue)
        guard evidence.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil else { return }
        // R442: use one coherent current measurement, never a union of historical maxima.
        guard localDisplayEvidence != evidence else { return }
        localDisplayEvidence = evidence
        if let data = try? JSONEncoder().encode(evidence) {
            UserDefaults.standard.set(data, forKey: Self.localDisplayEvidenceKey)
            // Keep the raw directional record for diagnostics, not for geometry merging.
            UserDefaults.standard.set(data, forKey: Self.localDisplayEvidenceKey + ".direction.\(scene.interfaceOrientation.rawValue)")
        }
        log("R442 measured orientation=\(scene.interfaceOrientation.rawValue) containerTLBR=\(container.safeAreaInsets) windowTLBR=\(window.safeAreaInsets) activeSession=\(running); measurement applies to next session")
        log("R253 local fullscreen geometry edge=\(geometry.edge.rawValue) confidence=\(geometry.confidence.rawValue) content=\(Int(content.width))x\(Int(content.height))")
    }

    /// A cache miss must not force the first CarPlay session to use an unknown
    /// landscape safe area. Measure with UIKit before /info, only on explicit start.
    /// Never rotate on every app launch, during an active session, or for external outputs.
    private func beginLocalCalibrationIfNeeded() -> Bool {
        guard usesLocalPhoneAutoGeometry, !running, !waitingForNetwork, !restartingAutomatically,
              localCalibrationID == nil, localCalibrationResumeID == nil,
              let scene = viewIfLoaded?.window?.windowScene,
              scene.activationState == .foregroundActive else { return false }
        let signature = prepareLocalDisplayGeometry(for: scene)
        let plan = planDisplay(for: targetScreen)
        guard plan.localSafeAreaUsed, !plan.ratioUnsupported,
              localDisplayEvidence?.protocolSafeArea(for: signature, rasterWidth: plan.width, rasterHeight: plan.height) == nil,
              localCalibrationAttemptedSignature != signature else { return false }
        guard presentedViewController == nil, navigationController?.presentedViewController == nil,
              settingsNavigation?.presentedViewController == nil, transitionCoordinator == nil,
              inlineGeometryTransitionID == nil, !isBeingDismissed else {
            log("R396 preconnection safe-area measurement unavailable: presentation busy; preserving device canvas ratio")
            return false
        }
        let id = UUID()
        let controller = NativeVideoFullscreenController(orientationMask: .landscape)
        localCalibrationID = id
        localCalibrationController = controller
        localCalibrationAttemptedSignature = signature
        localCalibrationMayResume = true
        localCalibrationPresented = false
        updateCheckTask?.cancel()
        let container = controller.view!
        container.backgroundColor = .systemBackground
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.startAnimating()
        indicator.accessibilityLabel = CWL("请稍候")
        container.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.centerXAnchor.constraint(equalTo: container.safeAreaLayoutGuide.centerXAnchor),
            indicator.centerYAnchor.constraint(equalTo: container.safeAreaLayoutGuide.centerYAnchor)
        ])
        let recheck: () -> Void = { [weak self, weak controller] in
            DispatchQueue.main.async {
                guard let self, let controller else { return }
                self.checkLocalCalibration(id, controller: controller)
            }
        }
        controller.layoutChanged = recheck
        controller.geometryTransitionChanged = recheck
        log("R396 preconnection native landscape safe-area measurement started")
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        present(controller, animated: true) { [weak self, weak controller] in
            guard let self, let controller, self.localCalibrationID == id,
                  self.localCalibrationController === controller else { return }
            self.localCalibrationPresented = true
            guard let actualScene = controller.viewIfLoaded?.window?.windowScene,
                  actualScene === self.localDisplayScene else {
                self.finishLocalCalibration(id, controller: controller, measured: false)
                return
            }
            if !actualScene.interfaceOrientation.isLandscape, actualScene.activationState == .foregroundActive {
                controller.setNeedsUpdateOfSupportedInterfaceOrientations()
                actualScene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { [weak self, weak controller] error in
                    DispatchQueue.main.async {
                        guard let self, let controller, self.localCalibrationController === controller,
                              self.localCalibrationID == id else { return }
                        self.log("R396 preconnection native landscape request rejected: \(error)")
                    }
                }
            }
            recheck()
            // Bounded fallback after UIKit finishes presenting. Never dismiss
            // from inside the presentation transition or invent missing insets.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak controller] in
                guard let self, let controller, self.localCalibrationID == id,
                      self.localCalibrationController === controller else { return }
                self.finishLocalCalibration(id, controller: controller, measured: false)
            }
        }
        // A rejected presentation can have no UIKit completion. Release that
        // gate only if there is no actual presenting relationship or transition.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak controller] in
            guard let self, let controller, self.localCalibrationID == id,
                  self.localCalibrationController === controller, !self.localCalibrationPresented,
                  controller.presentingViewController == nil, !controller.isBeingPresented else { return }
            self.finishLocalCalibration(id, controller: controller, measured: false)
        }
        return true
    }

    private func checkLocalCalibration(_ id: UUID, controller: NativeVideoFullscreenController) {
        guard localCalibrationID == id, localCalibrationController === controller,
              localCalibrationPresented, localCalibrationMayResume,
              !running, !waitingForNetwork, usesLocalPhoneAutoGeometry,
              !controller.geometryTransitioning, controller.transitionCoordinator == nil,
              let scene = controller.viewIfLoaded?.window?.windowScene,
              scene === localDisplayScene, scene.activationState == .foregroundActive else { return }
        captureLocalDisplayEvidence()
        let signature = prepareLocalDisplayGeometry(for: scene)
        let plan = planDisplay(for: targetScreen)
        guard localDisplayEvidence?.protocolSafeArea(for: signature, rasterWidth: plan.width, rasterHeight: plan.height) != nil else { return }
        finishLocalCalibration(id, controller: controller, measured: true)
    }

    private func finishLocalCalibration(_ id: UUID, controller: NativeVideoFullscreenController, measured: Bool) {
        guard localCalibrationID == id, localCalibrationController === controller else { return }
        localCalibrationPresented = false
        localCalibrationController = nil
        controller.layoutChanged = nil
        controller.geometryTransitionChanged = nil
        log("R396 preconnection native landscape safe-area measurement=\(measured ? "verified" : "unavailable"); returning to home before connection")
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let settled: () -> Void = { [weak self] in
            guard let self, self.localCalibrationID == id else { return }
            self.localCalibrationID = nil
            guard self.localCalibrationMayResume else { return }
            self.localCalibrationMayResume = false
            self.localCalibrationResumeID = id
            self.localCalibrationPortraitRequestID = nil
            self.scheduleLocalCalibrationResumeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.localCalibrationResumeID == id else { return }
                self.localCalibrationResumeID = nil
                self.localCalibrationPortraitRequestID = nil
                self.log("R396 preconnection portrait recovery not settled; explicit start required")
            }
        }
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: settled)
        } else { settled() }
    }

    private func scheduleLocalCalibrationResumeIfNeeded() {
        guard let id = localCalibrationResumeID else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.localCalibrationResumeID == id,
                  let scene = self.viewIfLoaded?.window?.windowScene,
                  scene.activationState == .foregroundActive,
                  self.inlineGeometryTransitionID == nil, self.transitionCoordinator == nil,
                  self.presentedViewController == nil, self.navigationController?.presentedViewController == nil else { return }
            // Let the actual home transition settle first. If UIKit did not
            // restore portrait, request its native geometry once for this ID.
            if scene.interfaceOrientation.isLandscape {
                guard self.localCalibrationPortraitRequestID != id else { return }
                self.localCalibrationPortraitRequestID = id
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self, self.localCalibrationResumeID == id else { return }
                        self.log("R396 preconnection portrait recovery rejected: \(error)")
                    }
                }
                return
            }
            guard scene.interfaceOrientation == .portrait,
                  self.view.bounds.width <= self.view.bounds.height else { return }
            self.localCalibrationResumeID = nil
            self.localCalibrationPortraitRequestID = nil
            guard !self.running, !self.waitingForNetwork, self.usesLocalPhoneAutoGeometry,
                  self.identity != nil else { return }
            self.log("R396 preconnection home restored; resuming explicit connection request")
            self.toggleReceiver()
            self.scheduleSettingsPlaybackRefresh()
        }
    }

    private func localPhoneAutoRatio() -> (width: Int, height: Int)? {
        guard usesLocalPhoneAutoGeometry,
              let scene = viewIfLoaded?.window?.windowScene ?? localDisplayScene else { return nil }
        // Device canvas metrics and measured landscape content insets are separate
        // inputs. The signature is captured at app layout, before CarPlay starts.
        let signature = prepareLocalDisplayGeometry(for: scene)
        // R396: a verified screen ratio is available before any landscape
        // safe-area measurement. Never substitute the smaller content ratio.
        return signature.landscapeCanvasRatio
    }

    /// Size, frame rate and codec for the next session from the settings, the known head-unit
    /// screen and any lighter level chosen by CWL("自动重启").
    private func planDisplay(for screen: CarScreen?) -> DisplayPlan {
        if let cfmoto = cfmotoProfile {
            let icon = ReceiverConfiguration.iconSizes[max(0, iconSizeControl.selectedSegmentIndex)].widthMM
            // 按偶数对齐：H.264 4:2:0 不接受 515 这样的奇数高度。
            return DisplayPlan(width: cfmoto.encodeWidth, height: cfmoto.encodeHeight,
                               fps: cfmoto.fps, codec: .h264, iconWidthMM: icon)
        }
        if let profile = outputMode.zeehoProfile {
            let icon = ReceiverConfiguration.iconSizes[max(0, iconSizeControl.selectedSegmentIndex)].widthMM
            let size = profile == .zeehoSEPlus ? selectedZeehoCanvas.size : profile.preferredSize
            return DisplayPlan(width: size.width, height: size.height, fps: selectedZeehoFrameRate.sourceFPS,
                               codec: .h264, iconWidthMM: icon)
        }
        if let mode = outputMode.ninebotMode {
            let icon = ReceiverConfiguration.iconSizes[max(0, iconSizeControl.selectedSegmentIndex)].widthMM
            let dimensions: (Int, Int)
            switch mode {
            case .fiveInch: dimensions = (NinebotOutput.width, NinebotOutput.height)
            case .sevenInch: dimensions = (NinebotOutput.sevenInchFormat.width, NinebotOutput.sevenInchFormat.height)
            case .fourThreeInch: dimensions = (NinebotOutput.fourThreeFormat.width * 2, NinebotOutput.fourThreeFormat.height * 2)
            }
            // CarPlay advertises at least 30 FPS. NinebotOutput limits the instrument independently.
            return DisplayPlan(width: dimensions.0, height: dimensions.1, fps: 30, codec: .h264, iconWidthMM: icon)
        }
        if outputMode == .tailing {
            // CarPlay requires at least 320 per side; render 2× the instrument then downsample.
            let icon = ReceiverConfiguration.iconSizes[max(0, iconSizeControl.selectedSegmentIndex)].widthMM
            return DisplayPlan(width: 960, height: 544, fps: 30, codec: .h264, iconWidthMM: icon)
        }
        let cap = selectedResolution()
        let capArea = min(cap.width * cap.height, outputMode == .browser ? 3840 * 2160 : 1920 * 1080)
        let candidates = displayGeometryBounds()
        let maxLandscapeWidth = candidates[0].width
        let maxLandscapeHeight = candidates[0].height

        // CarLife's first-frame negotiation has its own receiver-specific sizing protocol.
        // Keep that established path untouched; all other modes use independent hard bounds.
        // Unusable local evidence must not turn the initial automatic session into a failure.
        let localRatio = localPhoneAutoRatio()
        let localFit = localRatio.flatMap {
            DisplayGeometry.fitPreservingRatio(ratioWidth: $0.width, ratioHeight: $0.height,
                                               landscapeBounds: candidates)
        }
        let requestedRatio: (width: Int, height: Int)
        if let ratio = localRatio, localFit != nil {
            requestedRatio = ratio
        } else if followsCarScreen, let screen, outputMode != .carLife, !isLocalCarPlayOnly {
            requestedRatio = (screen.width, screen.height)
        } else if screen == nil, let ratio = browserHistoricalRatio() {
            requestedRatio = ratio
        } else if !followsCarScreen, let ratio = selectedAspectRatio {
            requestedRatio = (ratio.width, ratio.height)
        } else if UIDevice.current.userInterfaceIdiom == .pad && orientationControl.selectedSegmentIndex == 1 {
            requestedRatio = (cap.height, cap.width)
        } else {
            requestedRatio = (cap.width, cap.height)
        }
        let portrait = requestedRatio.height > requestedRatio.width
        let bounds = DisplayGeometry.orientedBounds(width: maxLandscapeWidth, height: maxLandscapeHeight, portrait: portrait)
        var width: Int
        var height: Int
        var ratioAdjustedForMinimumSide = false
        var ratioUnsupported = false
        if outputMode == .carLife, followsCarScreen, let screen,
           let size = DerPlayCarLifeDisplay.size(width: screen.width, height: screen.height, area: capArea, direction: carLifeDirection) {
            width = size.width; height = size.height
        } else if let fit = localFit ?? DisplayGeometry.fitPreservingRatio(ratioWidth: requestedRatio.width, ratioHeight: requestedRatio.height,
                                                               landscapeBounds: candidates,
                                                               absoluteBounds: outputMode == .carLife ? .init(width: 1920, height: 1080) : nil) {
            width = fit.size.width; height = fit.size.height
            ratioAdjustedForMinimumSide = fit.adjustedForMinimumSide
        } else {
            width = bounds.width; height = bounds.height // preview placeholder only
            ratioUnsupported = true
        }
        var fps: Int
        switch frameRateControl.selectedSegmentIndex {
        case 1: fps = 30
        case 2: fps = 60
        default: fps = screen.map { (1..<45).contains($0.refreshHz) ? 30 : 60 } ?? 60
        }
        if lightLevel >= 1 { fps = min(fps, 30) }
        if outputMode != .browser { fps = min(fps, 30) }
        var codec: VideoCodec
        switch codecControl.selectedSegmentIndex {
        case 1: codec = .h264
        case 2: codec = .h265
        default: codec = screen?.supportsH265 == true ? .h265 : .h264
        }
        if outputMode != .browser { codec = .h264 }
        let defaultIconWidth = ReceiverConfiguration.iconSizes[max(0, iconSizeControl.selectedSegmentIndex)].widthMM
        let iconWidth = followsCarScreen ? screen?.iconWidthMM ?? defaultIconWidth : defaultIconWidth
        return DisplayPlan(width: width, height: height, fps: fps, codec: codec, iconWidthMM: iconWidth,
                           ratioAdjustedForMinimumSide: ratioAdjustedForMinimumSide, ratioUnsupported: ratioUnsupported,
                           localSafeAreaUsed: localFit != nil)
    }
    private func displayGeometryBounds() -> [DisplayGeometry.Size] {
        let tiers = ReceiverConfiguration.resolutions
        let selected = resolutionControl.selectedSegmentIndex
        let index = tiers.indices.contains(selected) ? selected : ReceiverConfiguration.defaultResolutionIndex
        let ceilingWidth = lightLevel >= 2 ? 1280 : (outputMode == .browser ? 3840 : 1920)
        let ceilingHeight = lightLevel >= 2 ? 720 : (outputMode == .browser ? 2160 : 1080)
        return tiers[index...].map { DisplayGeometry.Size(width: min($0.width, ceilingWidth), height: min($0.height, ceilingHeight)) }
    }
    private func actualOutputResolutionLabel(for plan: DisplayPlan) -> String {
        if followsCarScreen && modeControl.selectedSegmentIndex == 1 {
            if outputMode == .browser && videoOutputSwitch.isOn && (!running || liveDisplay == nil) { return CWL("连接后识别") }
            if outputMode == .carLife && liveDisplay == nil { return CWL("连接后识别") }
        }
        let actual = running ? (liveDisplay ?? plan) : plan
        if actual.ratioUnsupported { return CWL("当前协议不支持此画面比例") }
        let dimensions = "\(actual.width) × \(actual.height)"
        return dimensions + (actual.ratioAdjustedForMinimumSide ? CWL(" · 已自动提高清晰度") : "")
    }
    private func refreshScreenMenu() {
        let selected = aspectRatioControl.selectedTitle
        let items = [CWL("预设比例")] + availableAspectRatios.map(\.title)
        aspectRatioControl.replaceItems(items)
        if let index = items.firstIndex(of: selected) { aspectRatioControl.selectedSegmentIndex = index }
        reloadVisibleSettings()
    }
    private var selectedAspectRatio: ReceiverConfiguration.AspectRatio? {
        availableAspectRatios.first { $0.title == aspectRatioControl.selectedTitle }
    }
    private func selectedResolution() -> (width: Int, height: Int) {
        let options = ReceiverConfiguration.resolutions
        let index = resolutionControl.selectedSegmentIndex
        let option = options.indices.contains(index) ? options[index] : options[ReceiverConfiguration.defaultResolutionIndex]
        return (option.width, option.height)
    }
    private func reloadVisibleSettings() {
        guard !audioPickerPresented else { return }
        (settingsNavigation?.topViewController as? SettingsPageController)?.reload()
    }
    // Rebuild the visible settings after synchronous start/stop mutations settle.
    // SettingsPageController.reload() already defers while a text field is editing.
    private func scheduleSettingsPlaybackRefresh() {
        guard let navigation = settingsNavigation, !settingsPlaybackRefreshPending else { return }
        settingsPlaybackRefreshPending = true
        DispatchQueue.main.async { [weak self, weak navigation] in
            guard let self else { return }
            self.settingsPlaybackRefreshPending = false
            guard let navigation, self.settingsNavigation === navigation,
                  let page = navigation.topViewController as? SettingsPageController,
                  page.isViewLoaded else { return }
            self.reloadVisibleSettings()
        }
    }
    // The home preview always uses the full available column width. Portrait
    // content is rotated in the preview (not in the protocol) before its natural
    // height would consume the settings card / pinned start-button space.
    private static func homePreviewPresentation(width: CGFloat, height: CGFloat,
        columnWidth: CGFloat, availableHeight: CGFloat?) -> (ratio: CGFloat, rotated: Bool, rowAspect: CGFloat) {
        guard width.isFinite, height.isFinite, width > 0, height > 0,
              columnWidth.isFinite, columnWidth > 0 else { return (1, false, 1) }
        let sourceRatio = width / height
        let naturalRowAspect = 1 / sourceRatio
        guard sourceRatio < 1, let availableHeight, availableHeight.isFinite else {
            return (sourceRatio, false, naturalRowAspect)
        }
        let naturalHeight = columnWidth * naturalRowAspect
        if naturalHeight > max(0, availableHeight) {
            // After a quarter turn, display ratio is reciprocal and row height
            // becomes columnWidth * sourceRatio. Width remains unchanged.
            return (1 / sourceRatio, true, sourceRatio)
        }
        return (sourceRatio, false, naturalRowAspect)
    }

    private func homePreviewPresentation(width: Int, height: Int) -> (ratio: CGFloat, rotated: Bool, rowAspect: CGFloat) {
        let columnWidth = homeDashboardWidthConstraint?.constant ?? 0
        var available: CGFloat?
        if let scroll = homeVideoScroll, scroll.bounds.height > 0 {
            // Use the dashboard's current natural height, not a stale fixed
            // allowance. The footer is outside the scroll and remains pinned.
            let measured = homeDashboardHost?.view.intrinsicContentSize.height ?? UIView.noIntrinsicMetric
            let dashboardHeight = measured.isFinite && measured > 0 ? measured : 220
            available = scroll.bounds.height - dashboardHeight - 16 - 32 - stackSpacing
        }
        return Self.homePreviewPresentation(width: CGFloat(width), height: CGFloat(height),
            columnWidth: columnWidth, availableHeight: available)
    }

    private var stackSpacing: CGFloat { 24 }

    // Only compare the user-controlled geometry selections on explicit edits.
    // Negotiated screen reports, liveDisplay and automatic lightLevel changes
    // do not invalidate this target. New app launch may adopt saved evidence.
    private func homePreviewSettingsKey() -> [String] {
        [currentPreferenceScope, String(outputMode.rawValue), String(modeControl.selectedSegmentIndex),
         String(carLifeProfileDefaultIndex ?? resolutionControl.selectedSegmentIndex),
         String(sizeModeControl.selectedSegmentIndex), selectedAspectRatio?.title ?? "auto",
         String(orientationControl.selectedSegmentIndex), String(selectedZeehoCanvas.rawValue)]
    }

    private func invalidateHomePreviewForUserGeometryChange(force: Bool = false) {
        let key = homePreviewSettingsKey()
        guard force || homePreviewTargetSettings != key else { return }
        homePreviewTarget = nil
        homePreviewTargetSettings = key
    }

    private func homePreviewMemoryKey() -> String {
        homePreviewDimensionMemory.key(scope: currentPreferenceScope, mode: outputMode.rawValue)
    }

    private func rememberedHomePreviewDimensions() -> (width: Int, height: Int)? {
        homePreviewDimensionMemory.read(scope: currentPreferenceScope, mode: outputMode.rawValue)
    }

    private func liveHomePreviewDimensions() -> (width: Int, height: Int)? {
        guard running, displayedVideo else { return nil }
        if let crop = eligibleInlineCrop,
           let dimensions = HomePreviewDimensionMemory.validated(width: crop.width, height: crop.height) {
            return dimensions
        }
        guard let size = videoSurface.reportedVideoPresentationSize,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return HomePreviewDimensionMemory.validated(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    private func rememberHomePreviewDimensions(_ dimensions: (width: Int, height: Int)) {
        homePreviewDimensionMemory.save(width: dimensions.width, height: dimensions.height,
            scope: currentPreferenceScope, mode: outputMode.rawValue)
    }

    private func stableHomePreviewDimensions() -> (width: Int, height: Int) {
        let settings = homePreviewSettingsKey()
        if homePreviewTargetSettings != settings {
            homePreviewTarget = nil
            homePreviewTargetSettings = settings
        }
        // During a live session, the decoded presentation dimensions (or a
        // verified operation crop) are the only source of preview geometry.
        if let live = liveHomePreviewDimensions() {
            homePreviewTarget = live
            homePreviewHasCommitted = true
            rememberHomePreviewDimensions(live)
            return live
        }
        // Before startup and after stop, reuse this mode's last real picture.
        if let remembered = rememberedHomePreviewDimensions() {
            homePreviewTarget = remembered
            homePreviewHasCommitted = true
            return remembered
        }
        if let target = homePreviewTarget { return target }
        // First-ever connection for this mode: use the actual selected mode's
        // planned output/crop dimensions until the first decoded frame arrives.
        let plan = planDisplay(for: targetScreen)
        let crop = plannedHomePreviewCrop(for: plan)
        let target = (width: crop?.width ?? plan.width, height: crop?.height ?? plan.height)
        if viewIfLoaded?.window != nil, (homeDashboardWidthConstraint?.constant ?? 0) > 0 {
            homePreviewTarget = target
            homePreviewHasCommitted = true
            homePreviewTargetSettings = settings
            log("R451 home preview default=\(target.width)x\(target.height) mode=\(outputMode.title)")
        }
        return target
    }

    // R446: SwiftUI supplies the natural height through the hosting controller.
    // UIKit only reconciles sibling geometry; it never measures or pins height.
    private var homeDashboardCanAnimateContent: Bool {
        homePreviewHasAppeared && viewIfLoaded?.window != nil
            && UIApplication.shared.applicationState == .active
            && presentedViewController == nil && !UIAccessibility.isReduceMotionEnabled
            && rootFullscreenMask == nil && inlineGeometryTransitionID == nil
            && !inlinePortraitRecoveryPending && fullscreenContainer == nil
            && fullscreenEntryID == nil && fullscreenExitRotationID == nil
    }

    // Commit mutations and the resulting sibling geometry in the same UIKit
    // animation block. No caller may publish the new height and then defer animation.
    private func performHomeLayoutMutation(animated: Bool, _ mutation: @escaping () -> Void) {
        if homeLayoutTransactionActive {
            mutation()
            return
        }
        // Never flush the model destination as a new starting frame while an
        // animator is running. UIKit owns the current presentation geometry.
        if homeLayoutAnimator == nil {
            homeLayoutTransactionActive = true
            view.layoutIfNeeded()
            homeLayoutTransactionActive = false
        }
        let applyLayout = { [weak self] in
            guard let self else { return }
            self.homeLayoutTransactionActive = true
            defer { self.homeLayoutTransactionActive = false }
            mutation()
            self.homeDashboardHost?.view.layoutIfNeeded()
            self.view.layoutIfNeeded()
            self.layoutPersistentVideoCard()
            self.updateInlinePreviewShadow()
        }
        if let animator = homeLayoutAnimator, animated,
           animator.state == .active, animator.isRunning {
            // Add the new destination to the live UIKit transaction rather
            // than finish the old destination and launch a second animation.
            animator.addAnimations(applyLayout)
            return
        }
        // A system-owned transition or reduced-motion update must not leave
        // an old completion capable of restoring stale preview geometry.
        finishHomeLayoutForSystemTransition()
        guard animated else {
            applyLayout()
            refreshInlineInteraction()
            scheduleHomePreviewSpaceRecheck()
            return
        }
        let animationID = UUID()
        homePreviewAnimationID = animationID
        refreshInlineInteraction()
        let animator = UIViewPropertyAnimator(duration: 0.38, curve: .easeInOut, animations: applyLayout)
        homeLayoutAnimator = animator
        animator.addCompletion { [weak self] _ in
            guard let self, self.homePreviewAnimationID == animationID else { return }
            self.homeLayoutTransactionActive = false
            self.homeLayoutAnimator = nil
            self.homePreviewAnimationID = nil
            self.layoutPersistentVideoCard()
            self.updateInlinePreviewShadow()
            self.refreshInlineInteraction()
            self.scheduleHomeDashboardLayout()
            self.scheduleHomePreviewSpaceRecheck()
        }
        animator.startAnimation()
    }

    // Only for a lifecycle/geometry handoff, never for ordinary live retargets.
    private func finishHomeLayoutForSystemTransition() {
        guard let animator = homeLayoutAnimator else { return }
        homeLayoutAnimator = nil
        homePreviewAnimationID = nil
        if animator.state == .active { animator.stopAnimation(true) }
        homeLayoutTransactionActive = false
        UIView.performWithoutAnimation {
            view.layoutIfNeeded()
            layoutPersistentVideoCard()
            updateInlinePreviewShadow()
        }
        refreshInlineInteraction()
    }

    private func scheduleHomeDashboardLayout() {
        guard !homeDashboardLayoutPending, !homeLayoutTransactionActive, homeLayoutAnimator == nil,
              rootFullscreenMask == nil, inlineGeometryTransitionID == nil,
              !inlinePortraitRecoveryPending, fullscreenContainer == nil else { return }
        homeDashboardLayoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.homeDashboardLayoutPending = false
            guard !self.homeLayoutTransactionActive, self.homeLayoutAnimator == nil,
                  self.rootFullscreenMask == nil, self.inlineGeometryTransitionID == nil,
                  !self.inlinePortraitRecoveryPending, self.fullscreenContainer == nil else { return }
            self.updateVideoAspect()
            self.scheduleHomePreviewSpaceRecheck()
        }
    }

    private func scheduleHomePreviewSpaceRecheck() {
        guard videoHeight != nil, !homePreviewRecheckPending, !homeDashboardLayoutPending, !homeLayoutTransactionActive, !rootFullscreenMounted,
              fullscreenContainer == nil, fullscreenEntryID == nil, fullscreenExitRotationID == nil,
              inlineGeometryTransitionID == nil, rootFullscreenMask == nil, !inlinePortraitRecoveryPending, homePreviewAnimationID == nil else { return }
        let target = stableHomePreviewDimensions()
        let next = homePreviewPresentation(width: target.width, height: target.height)
        guard next.rotated != inlinePreviewRotated || abs(videoHeight.multiplier - next.rowAspect) > 0.0001 else { return }
        homePreviewRecheckPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.homePreviewRecheckPending = false
            guard !self.rootFullscreenMounted, self.fullscreenContainer == nil,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  self.inlineGeometryTransitionID == nil, self.rootFullscreenMask == nil,
                  !self.inlinePortraitRecoveryPending, !self.homeDashboardLayoutPending,
                  !self.homeLayoutTransactionActive, self.homePreviewAnimationID == nil else { return }
            self.updateVideoAspect()
        }
    }

    private func updateVideoAspect() {
        antBMS.aspectRatio = outputMode == .ninebotSeven ? 1024 / 600 : 848 / 480
        guard videoHeight != nil else { return }
        guard !rootFullscreenMounted else { return }
        if nativeCrossOrientationActive && fullscreenExitRotationID == nil { return }
        let initial = !homePreviewHasCommitted
        let target = stableHomePreviewDimensions()
        let presentation = homePreviewPresentation(width: target.width, height: target.height)
        let aspect = presentation.rowAspect
        let changed = presentation.rotated != inlinePreviewRotated
            || abs(videoHeight.multiplier - aspect) > 0.0001
        guard changed else {
            if homeLayoutAnimator != nil && !homeLayoutTransactionActive {
                performHomeLayoutMutation(animated: homeDashboardCanAnimateContent) { [weak self] in
                    self?.updateInlineSurfaceGeometry()
                }
            } else {
                updateInlineSurfaceGeometry()
            }
            return
        }
        let animate = !initial && homeDashboardCanAnimateContent
            && !rootFullscreenMounted && fullscreenEntryID == nil && fullscreenExitRotationID == nil
        let commit = { [weak self] in
            guard let self else { return }
            if self.videoSurface.superview === self.inlineVideoContainer { self.videoSurface.releaseAllTouches() }
            self.videoHeight.isActive = false
            self.videoHeight = self.inlineVideoShadow.heightAnchor.constraint(equalTo: self.inlineVideoShadow.widthAnchor,
                multiplier: aspect)
            self.videoHeight.priority = UILayoutPriority(999)
            self.videoHeight.isActive = true
            self.inlinePreviewRotated = presentation.rotated
            self.updateInlineSurfaceGeometry()
        }
        if homeLayoutTransactionActive {
            commit()
        } else {
            performHomeLayoutMutation(animated: animate, commit)
        }
    }

    private var systemAppearanceIsDark: Bool {
        // The parent navigation controller is intentionally never overridden.
        let style = navigationController?.traitCollection.userInterfaceStyle
            ?? view.window?.windowScene?.traitCollection.userInterfaceStyle ?? .light
        return style == .dark
    }
    private func installSystemAppearanceObserver() {
        guard let parentView = navigationController?.viewIfLoaded,
              systemAppearanceObserver.superview !== parentView else { return }
        systemAppearanceObserver.onChange = { [weak self] in
            guard let self else { return }
            self.applyAppearance()
            if let title = self.settingsNavigation?.topViewController?.title,
               title == CWL("Dock 栏") { self.reloadVisibleSettings() }
        }
        parentView.addSubview(systemAppearanceObserver)
    }
    private func applySoftwareAppearance() {
        let style = DerPlaySoftwareAppearance.saved().style
        overrideUserInterfaceStyle = style
        // Resolve only the backing color, never override the system trait
        // ancestor used by CarPlay day/night detection.
        let backing = style == .unspecified ? DerPlayGlassPalette.canvas
            : DerPlayGlassPalette.canvas.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        navigationController?.view.backgroundColor = .clear
        navigationController?.view.isOpaque = false
        viewIfLoaded?.backgroundColor = .clear
        viewIfLoaded?.isOpaque = false
        viewIfLoaded?.window?.backgroundColor = backing
        if let backdrop = viewIfLoaded?.window?.subviews.first(where: { $0 is DerPlayWindowBackdropView }) as? DerPlayWindowBackdropView {
            backdrop.overrideUserInterfaceStyle = style
            backdrop.setNeedsLayout()
        }
        navigationController?.navigationBar.overrideUserInterfaceStyle = style
        settingsNavigation?.overrideUserInterfaceStyle = style
    }
    /// Sends the wanted day/night state; the receiver keeps it for the next session too.
    private func applyAppearance() {
        // iOS flips light/dark while taking the app-switcher snapshot; ignore changes off screen.
        guard UIApplication.shared.applicationState != .background else { return }
        let night = systemAppearanceIsDark
        receiver.setNightMode(night)
    }
    private func makeControlButton(_ control: CarPlayControl) -> UIButton {
        var configuration = UIButton.Configuration.tinted()
        configuration.image = UIImage(systemName: control.symbol)
        configuration.cornerStyle = .capsule
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            DerPlayHaptics.lightImpact()
            self?.receiver.press(control)
        })
        let minimumHeight = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        minimumHeight.priority = UILayoutPriority(999)
        minimumHeight.isActive = true
        DerPlayGlassPalette.styleAction(button, radius: 16)
        button.accessibilityLabel = control.title
        button.showsLargeContentViewer = true; button.largeContentTitle = control.title
        return button
    }
    /// The keys worth a button on a touch screen; knob up/down/select stay on keyboards.
    private static let barControls: [CarPlayControl] = [.home, .back, .siri, .previous, .playPause, .next, .hookSwitch]
    @objc private func videoOutputSettingChanged() {
        guard !running, !waitingForNetwork else { return }
        refreshVideoOutputSummary()
        (settingsNavigation?.topViewController as? SettingsPageController)?.refreshDetails()
    }
    @objc private func saveBrowserPorts() {
        guard !running, !waitingForNetwork, let browserPort else { return }
        let defaults = UserDefaults.standard
        if outputMode == .airPlay {
            defaults.set(Int(browserPort), forKey: "videoOutputPort")
            return
        }
        guard browserPortError == nil else { return }
        defaults.set(Int(browserPort), forKey: "videoOutputPort")
        if secureVideoOutputPortField.text?.isEmpty == false, let secureBrowserPort {
            defaults.set(Int(secureBrowserPort), forKey: "secureVideoOutputPort")
        } else {
            defaults.removeObject(forKey: "secureVideoOutputPort")
        }
    }
    @objc private func videoOutputToggled() {
        guard !running, !waitingForNetwork else { return }
        restoreProtocolPreferences()
        UserDefaults.standard.set(videoOutputSwitch.isOn, forKey: "videoOutputEnabled")
        refreshVideoOutputSummary()
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
        reloadVisibleSettings()
    }
    private var browserAddress: String? {
        ReceiverConfiguration.wifiIPv4Address()
            ?? (UIDevice.current.userInterfaceIdiom == .phone ? nil : ReceiverConfiguration.localIPv4Addresses().first)
    }
    private func portNumber(_ text: String?) -> UInt16? {
        guard let text, let port = UInt16(text), port > 0 else { return nil }
        return port
    }
    private var browserPort: UInt16? { portNumber(videoOutputPortField.text) }
    private var defaultSecurePort: UInt16 {
        guard let browserPort, browserPort < UInt16.max else { return 9889 }
        return browserPort + 1
    }
    private var secureBrowserPort: UInt16? {
        if secureVideoOutputPortField.text?.isEmpty != false { return defaultSecurePort }
        return portNumber(secureVideoOutputPortField.text)
    }
    private var browserPortError: String? {
        guard let browserPort else { return CWL("HTTP 端口请输入 1–65535。") }
        guard let secureBrowserPort else { return CWL("HTTPS 端口请输入 1–65535，或留空使用默认值。") }
        guard browserPort != secureBrowserPort else { return CWL("HTTP 和 HTTPS 端口不能相同。") }
        return nil
    }
    private var browserURL: String? {
        guard let address = browserAddress, let browserPort else { return nil }
        return "http://\(address):\(browserPort)"
    }
    private var localBrowserURL: URL? {
        browserPort.flatMap { URL(string: "http://127.0.0.1:\($0)/") }
    }
    private var secureBrowserURL: String? {
        guard let address = browserAddress, let port = secureBrowserPort, port != browserPort else { return nil }
        guard let host = HTTPSConfiguration.host(address: address) else { return nil }
        return "https://\(host):\(port)"
    }
    private func configureOutputCard(_ card: UIStackView) {
        card.axis = .vertical
        card.spacing = 10
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18)
        DerPlayGlassPalette.decorate(card, radius: 23)
    }

    @discardableResult
    private func configureConnectionCard(_ card: UIStackView, title: String, symbol: String, color: UIColor,
                                         instructions: String, status: UILabel) -> UILabel {
        configureOutputCard(card)
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = color
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        let header = UIStackView(arrangedSubviews: [icon, titleLabel])
        header.spacing = 8; header.alignment = .center
        let help = UILabel()
        help.text = instructions
        help.font = .preferredFont(forTextStyle: .subheadline)
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        for label in [help, status] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        card.addArrangedSubview(header)
        card.addArrangedSubview(help)
        card.addArrangedSubview(status)
        return help
    }

    private func refreshBrowserAddressLabels() {
        browserURLLabel.text = browserURL ?? (browserPort == nil ? CWL("HTTP 端口无效") : CWL("未连接 Wi-Fi"))
        browserCopyButton.isEnabled = browserURL != nil
        secureBrowserURLLabel.text = secureBrowserURL ?? (browserPortError == nil ? CWL("未连接 Wi-Fi") : CWL("请检查 HTTPS 端口"))
        secureBrowserCopyButton.isEnabled = secureBrowserURL != nil
    }

    private func refreshVideoOutputSummary() {
        refreshDerPlayPanel()
        videoOutputSwitch.isEnabled = !running && !waitingForNetwork && outputMode == .browser
        videoOutputPortField.isEnabled = !running && !waitingForNetwork && outputMode == .browser && videoOutputSwitch.isOn
        secureVideoOutputPortField.isEnabled = videoOutputPortField.isEnabled
        if outputMode == .airPlay {
            videoOutputPortField.isEnabled = !running && !waitingForNetwork
            if !running {
                updateAirPlayStatus(browserPort == nil ? CWL("播放端口请输入 1–65535。") : CWL("等待启动 CarPlay。"))
            }
        }
        secureVideoOutputPortField.placeholder = String(defaultSecurePort)
        portStatus.text = browserPortError ?? (running ? CWL("停止 CarPlay 后可修改端口。") : CWL("启动 CarPlay 后即可打开上方地址。"))
        let showsLocalOutput = modeControl.selectedSegmentIndex != 2
        zeehoCard.isHidden = !showsLocalOutput || outputMode.zeehoProfile == nil
        if !running && !waitingForNetwork {
            let address = usesAutomaticZeehoAddress ? "自动查找仪表 IP" : "仪表 IP：\(activeZeehoAddressField.text ?? "192.168.0.1")"
            updateZeehoStatus("等待启动 CarPlay · \(address)")
        }
        ninebotCard.isHidden = !showsLocalOutput || outputMode.ninebotMode == nil
        ninebotCardInstructions?.text = ninebotInstructions
        if !running { updateNinebotStatus("等待启动 CarPlay · 仪表 IP：\(activeNinebotAddressField.text ?? "")") }
        cfmotoCard.isHidden = !showsLocalOutput || !outputMode.cfmoto
        if !running {
            updateCfmotoStatus("等待启动 CarPlay · 仪表 IP：\(cfmotoAddressField.text?.isEmpty == false ? cfmotoAddressField.text! : "自动取网关")")
        }
        tailingCard.isHidden = !showsLocalOutput || outputMode != .tailing
        if !running { updateTailingStatus(CWL("等待启动 CarPlay · 仪表 IP：{1}", [String(describing: tailingAddressField.text ?? "192.168.1.1")])) }
        carLifeCard.isHidden = !showsLocalOutput || outputMode != .carLife
        airPlayCard.isHidden = !showsLocalOutput || outputMode != .airPlay
        browserCard.isHidden = outputMode != .browser || !videoOutputSwitch.isOn
        guard outputMode == .browser, videoOutputSwitch.isOn else { return }
        refreshBrowserAddressLabels()
        secureBrowserDisclosure.configuration?.image = UIImage(systemName: httpsExpanded ? "chevron.up" : "chevron.down")
        secureBrowserDisclosure.accessibilityValue = httpsExpanded ? CWL("已展开") : CWL("已折叠")
        secureBrowserRow.isHidden = !httpsExpanded
        if !running {
            browserViewersLabel.text = CWL("启动后最多 {1} 台同时观看。", [String(describing: VideoOutputServer.maximumViewers)])
        }
    }
    @objc private func toggleHTTPSAddress() {
        UserDefaults.standard.set(!httpsExpanded, forKey: httpsExpandedKey)
        refreshVideoOutputSummary()
    }
    @objc private func copyVideoURL() { copy(browserURL, button: browserCopyButton) }
    @objc private func copySecureVideoURL() { copy(secureBrowserURL, button: secureBrowserCopyButton) }
    private func copy(_ url: String?, button: UIButton) {
        guard let url else { return }
        UIPasteboard.general.string = url
        button.setTitle(CWL("已复制"), for: .normal)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { button.setTitle(CWL("复制"), for: .normal) }
    }
    @objc private func startPictureInPicture() {
        guard pictureInPictureTiming.isOn, running, displayedVideo else { return }
        finishHomeLayoutForSystemTransition()
        pipReturnCaptured = false
        updatePictureInPicturePolicy()
        if !pictureInPicture.start() { statusLabel.text = CWL("暂时无法开启画中画") }
    }
    private var eligibleInlineCrop: CarPlayGeometryWire.Rect? {
        guard running, displayedVideo, usesLocalPhoneGeometry,
              let crop = sessionPreviewOperation, let plan = liveDisplay,
              FullscreenSafeAreaGeometry.matchesProtocolRaster(videoSurface.reportedVideoRaster, width: plan.width, height: plan.height),
              FullscreenSafeAreaGeometry.matchesCanvasAspect(videoSurface.reportedVideoPresentationSize, width: plan.width, height: plan.height, relativeTolerance: 0.000001) else { return nil }
        return crop
    }
    private func configureStartupGeometry(_ config: inout ReceiverConfiguration, plan: DisplayPlan) {
        // R327: capture only the current mode's evidence, independently of raster.
        // External receiver topology has no verified physical display measurement here.
        var observed = CarPlayDisplayGeometry.Geometry()
        if usesLocalPhoneGeometry, let scene = viewIfLoaded?.window?.windowScene {
            let native = scene.screen.nativeBounds.size
            observed = CarPlayGeometrySession.nativeLandscapeDisplay(width: Double(native.width), height: Double(native.height))
        }
        let scope = currentPreferenceScope
        config.officialGeometrySnapshot = CarPlayGeometrySession.Snapshot(
            mode: scope, observed: observed,
            definition: CarPlayGeometrySession.Store().read(scope),
            rasterWidth: plan.width, rasterHeight: plan.height)
        // Never carry a local-only protocol rectangle into another output mode.
        config.localProtocolSafeArea = nil
        if usesLocalPhoneAutoGeometry, plan.localSafeAreaUsed, let scene = viewIfLoaded?.window?.windowScene {
            config.localProtocolSafeArea = localDisplayEvidence?.protocolSafeArea(for: localDisplaySignature(for: scene),
                rasterWidth: plan.width, rasterHeight: plan.height)
        }
    }

    // Only predict the waiting-card geometry. Actual cropping and HID remain
    // gated by the verified decoded raster in eligibleInlineCrop.
    private func plannedHomePreviewCrop(for plan: DisplayPlan) -> CarPlayGeometryWire.Rect? {
        guard usesLocalPhoneGeometry else { return nil }
        // Preview-only geometry calculation; this configuration is never sent.
        var config = ReceiverConfiguration(address: "", ssid: "", password: "", deviceID: "")
        config.width = plan.width; config.height = plan.height
        configureStartupGeometry(&config, plan: plan)
        let measured = config.localProtocolSafeArea.map {
            CarPlayGeometryWire.Rect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
        }
        // The local-only mode has no browser output and cannot be dynamic.
        let decision = CarPlayGeometryWire.decide(config.officialGeometrySnapshot,
            width: plan.width, height: plan.height, dynamic: false)
        return CarPlayGeometryWire.previewOperation(measured: measured,
            width: plan.width, height: plan.height, decision: decision, dynamic: false)
    }

    private var displayAspectHeight: CGFloat {
        let target = stableHomePreviewDimensions()
        return homePreviewPresentation(width: target.width, height: target.height).rowAspect
    }
    private func configureDisplay(_ config: inout ReceiverConfiguration) {
        let screen = targetScreen
        let plan = planDisplay(for: screen)
        config.rightHandDrive = driveControl.selectedSegmentIndex == 1
        config.dockPosition = DerPlayDockPosition.saved()
        config.width = plan.width; config.height = plan.height
        configureStartupGeometry(&config, plan: plan)
        config.displayRatioUnsupported = plan.ratioUnsupported
        config.browserGeometryBounds = displayGeometryBounds()
        config.maxFPS = plan.fps; config.videoCodec = plan.codec
        config.widthPhysicalMM = plan.iconWidthMM
        config.experimentalBrowserViewAreas = outputMode == .browser && UserDefaults.standard.bool(forKey: ReceiverConfiguration.experimentalBrowserViewAreasKey)
        // R240: initial raster is provisional; a browser must never gate startup.
        config.browserAutoAdaptBeforeCarPlay = false
        config.browserPerformance = selectedPerformance
        config.showTouches = showTouchesSwitch.isOn
        // OEM is always advertised; legacy visibility preferences are ignored.
        config.oemIconPNG = customVehicleIcon ?? defaultVehicleIcon()
        config.oemIconLabel = String((nameField.text ?? "").prefix(12)).isEmpty ? "DerPlay" : String((nameField.text ?? "").prefix(12))
        if outputMode == .browser, videoOutputSwitch.isOn, followsCarScreen, screen == nil {
            log("R242: browser initial geometry source=\(browserHistoricalRatio() == nil ? "default" : "saved viewport ratio") raster=\(plan.width)x\(plan.height)")
        }
        let source = plan.localSafeAreaUsed ? "iPhone screen canvas" : outputMode != .browser ? headUnitOutput.selectedTitle
            : followsCarScreen ? (screen.map { CWL("车机屏幕 {1}", [String(describing: $0.title)]) } ?? (browserHistoricalRatio() == nil ? CWL("默认分辨率") : "saved browser viewport ratio")) : CWL("固定尺寸")
        if outputMode == .carLife && followsCarScreen && modeControl.selectedSegmentIndex == 1 {
            log("CarLife：等待接收端尺寸协商，尚未确定输出画面。")
        } else {
        log(CWL("画面计划：{1}×{2} @ {3} FPS {4}（{5}{6}）", [String(describing: plan.width), String(describing: plan.height), String(describing: plan.fps), String(describing: plan.codec.displayName), String(describing: source), String(describing: lightLevel > 0 ? CWL("，减轻档 {1}", [String(describing: lightLevel)]) : "")]))
        }
        if usesLocalPhoneAutoGeometry {
            log("R241: local automatic geometry source=\(plan.localSafeAreaUsed ? "screen signature; safe area=" + (config.localProtocolSafeArea != nil ? "measured" : "unknown") : "initial default; no usable screen ratio")")
        }
        // Install a sink for incoming CarPlay audio, not a command to switch the phone route.
        config.browserAudio = config.audioEnabled && config.videoOutputPort != nil && outputMode == .browser
        log("CarPlay audio capability: enabled=\(config.audioEnabled), browserSinkAvailable=\(config.browserAudio), receiver=\(modeControl.selectedSegmentIndex), route=\(audioRouteDescription)")
        if outputMode == .airPlay, config.videoOutputPort != nil { config.airPlayStreamID = UUID() }
        if let profile = outputMode.zeehoProfile {
            config.zeehoProfile = profile
            config.zeehoFrameRate = selectedZeehoFrameRate
            config.zeehoVideoMode = selectedZeehoVideoMode
            config.zeehoAutomaticAddress = usesAutomaticZeehoAddress
            config.zeehoAddress = (activeZeehoAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let profile = cfmotoProfile {
            config.cfmotoAddress = (cfmotoAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.cfmotoProfile = profile
        }
        if let mode = outputMode.ninebotMode {
            config.ninebotAddress = (activeNinebotAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.ninebotMode = mode
        }
        if outputMode.usesInstrumentWiFi {
            let screen = view.window?.screen ?? UIScreen.main
            let orientation = view.window?.windowScene?.interfaceOrientation
            let rotation: Int
            switch orientation {
            case .landscapeLeft: rotation = 1
            case .portraitUpsideDown: rotation = 2
            case .landscapeRight: rotation = 3
            default: rotation = 0
            }
            config.tailingPhoneInfo = TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                model: UIDevice.current.model, systemVersion: UIDevice.current.systemVersion,
                width: Int(screen.bounds.width * screen.scale), height: Int(screen.bounds.height * screen.scale), rotation: rotation)
        }
        if outputMode == .tailing {
            config.tailingAddress = (tailingAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        }
        config.carLifeEnabled = outputMode == .carLife
        let carLifeAddress = (carLifeAddressField.text ?? "").trimmingCharacters(in: .whitespaces)
        config.carLifeAddress = !config.carLifeEnabled || carLifeAddress.isEmpty ? nil : carLifeAddress
    }
    @objc private func toggleSettings() { revealSettings() }

    @objc private func connectionPlaybackTapped() {
        guard connectionControlLayer?.acceptsPlaybackTap == true,
              presentedViewController == nil,
              settingsNavigation?.presentedViewController == nil else { return }
        guard !derPlayIdentityImporting else { return }
        DerPlayHaptics.lightImpact()
        if !running && !waitingForNetwork && carLifeNegotiationTimeout == nil && identity == nil {
            if settingsNavigation?.parent === self {
                opensCertificateAfterConnectionClose = true
                closeGlassSettings()
            } else {
                revealSettings(certificate: true)
            }
            return
        }
        toggleReceiver()
        scheduleSettingsPlaybackRefresh()
    }

    @objc private func driveChanged() {
        if carLifeProfileDefaultDrive != nil {
            saveMatchedCarLifeLayout()
        } else {
            UserDefaults.standard.set(driveControl.selectedSegmentIndex == 1, forKey: "rightHandDrive")
        }
    }
    @objc private func orientationChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(orientationControl.selectedSegmentIndex == 1, forKey: "portraitDisplay")
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
        reloadVisibleSettings()
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        // R396: let the root navigation interface participate in UIKit's
        // landscape transition instead of keeping the source portrait-only.
        if localCalibrationController != nil { return UIInterfaceOrientationMask.portrait.union(.landscape) }
        if let mask = rootFullscreenMask { return fullscreenExitRotationID == nil ? mask : .portrait }
        if fullscreenExitRotationID == nil, let mask = localZoomOrientationMask { return mask }
        // While UIKit is starting the cross-orientation presentation, allow
        // both masks on the source. Never force the source to rotate first.
        if nativeCrossOrientationActive, fullscreenExitRotationID == nil, fullscreenEntryID != nil {
            return UIInterfaceOrientationMask.portrait.union(.landscape)
        }
        if usesLocalPhoneGeometry, fullscreenExitRotationID == nil, let controller = fullscreenController { return controller.orientationMask }
        guard let controller = fullscreenController, fullscreenExitRotationID == nil else { return .portrait }
        return UIInterfaceOrientationMask.portrait.union(controller.orientationMask)
    }
    private func refreshConnectionButtonMaterials() {
        // Preserve the discovered target title and existing menu/action bindings.
        var receiverConfiguration = DerPlayGlassPalette.nativeButtonConfiguration() ?? .bordered()
        receiverConfiguration.title = receiverPicker.title(for: .normal) ?? receiverPicker.configuration?.title
        receiverPicker.configuration = receiverConfiguration
        var retryConfiguration = DerPlayGlassPalette.nativeButtonConfiguration() ?? .tinted()
        retryConfiguration.title = CWL("重试 AirPlay")
        airPlayRetryButton.configuration = retryConfiguration
    }

    @objc private func refreshHomeButtonMaterials() {
        refreshConnectionButtonMaterials()
        if let previous = startButton.configuration {
            var replacement = DerPlayGlassPalette.nativeButtonConfiguration(prominent: true) ?? .filled()
            replacement.cornerStyle = previous.cornerStyle
            replacement.baseBackgroundColor = previous.baseBackgroundColor
            replacement.baseForegroundColor = previous.baseForegroundColor
            replacement.title = previous.title
            replacement.image = previous.image
            replacement.titleTextAttributesTransformer = previous.titleTextAttributesTransformer
            replacement.preferredSymbolConfigurationForImage = previous.preferredSymbolConfigurationForImage
            replacement.imagePadding = previous.imagePadding
            replacement.imageColorTransformer = previous.imageColorTransformer
            replacement.contentInsets = previous.contentInsets
            startButton.configuration = replacement
            if DerPlayGlassPalette.usesNativeButtonGlass {
                startButton.layer.shadowOpacity = 0
            } else {
                DerPlayGlassPalette.shadow(startButton, radius: 16, offset: 8)
            }
        }

    }

    private func handleCarPlayVehicleButtonRequest() {
        let action = CarPlayVehicleButtonPolicy.fullscreenAction(
            running: running,
            displayedVideo: displayedVideo,
            vehicleButtonEnabled: sessionHasVehicleButton,
            appActive: UIApplication.shared.applicationState == .active,
            isFullscreen: fullscreenContainer != nil,
            transitionInProgress: fullscreenEntryID != nil || fullscreenExitRotationID != nil || fullscreenController?.geometryTransitioning == true || inlineGeometryTransitionID != nil || inlinePortraitRecoveryPending
        )
        switch action {
        case .enter:
            log("R252: OEM vehicle button requested fullscreen entry")
            showFullscreen()
        case .exit:
            log("R252: OEM vehicle button requested fullscreen exit")
            exitFullscreenAnimated()
        case .ignore:
            log("R252: OEM vehicle button request ignored; session, video or transition not ready")
        }
    }

    private func showFullscreen() {
        // OEM is the only local exit control. Never enter without an advertised OEM icon.
        guard sessionHasVehicleButton else { return }
        guard running, displayedVideo, fullscreenContainer == nil, presentedViewController == nil,
              fullscreenEntryID == nil, fullscreenExitRotationID == nil, rootFullscreenMask == nil,
              videoSurface.superview === inlineVideoContainer, videoSurface.window != nil,
              navigationController?.presentedViewController == nil, view.window != nil,
              !isBeingDismissed, transitionCoordinator == nil,
              inlineGeometryTransitionID == nil, !inlinePortraitRecoveryPending,
              homeLayoutAnimator == nil else { return }
        videoSurface.releaseAllTouches()
        view.endEditing(true)
        view.layoutIfNeeded()
        let plan = liveDisplay ?? planDisplay(for: targetScreen)
        let mask: UIInterfaceOrientationMask = plan.height > plan.width ? .portrait : .landscape
        // R445: cross-orientation is owned by the persistent root. UIKit
        // Zoom remains available for stable same-orientation presentations.
        guard let scene = view.window?.windowScene else { return }
        if !rootOrientationMatches(mask, scene: scene) || !rootViewportMatches(mask)
            || (usesLocalPhoneGeometry && !canUseSettledLocalNativeZoom(mask: mask)) {
            beginRootFullscreen(mask: mask)
            return
        }
        if usesLocalPhoneGeometry { log("R445 local same-orientation native Zoom") }
        let controller = NativeVideoFullscreenController(orientationMask: mask)
        let entryID = UUID()
        fullscreenEntryID = entryID
        fullscreenStopPending = false
        fullscreenController = controller
        let container = controller.view!
        container.backgroundColor = .black
        fullscreenContainer = container
        // Disable remote input before transferring the live renderer.
        videoSurface.isUserInteractionEnabled = false
        // R295: UIKit owns Zoom in both directions. The rounded card remains
        // the stable source even when the single live surface changes owners.
        if #available(iOS 18.0, macCatalyst 18.0, *) {
            let options = UIViewController.Transition.ZoomOptions()
            // OEM-only exit: normal CarPlay swipes must remain remote input.
            options.interactiveDismissShouldBegin = { _ in false }
            controller.preferredTransition = .zoom(options: options) { [weak self] _ in
                guard let self, self.running, self.displayedVideo,
                      !self.inlineVideoContainer.isHidden,
                      !self.inlineVideoContainer.bounds.isEmpty else { return nil }
                return self.inlineVideoContainer
            }
        }
        controller.entryWillAppear = { [weak self, weak controller] coordinator in
            guard let self, let controller, self.fullscreenEntryID == entryID,
                  self.fullscreenController === controller else { return }
            self.coordinateNativeZoomEntry(coordinator, controller: controller, id: entryID)
        }
        controller.systemDismissalWillBegin = { [weak self, weak controller] coordinator in
            guard let self, let controller, self.fullscreenController === controller,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  coordinator.viewController(forKey: .from) === controller else { return }
            self.dismissNativeFullscreen(animated: true, systemInitiated: true)
        }
        controller.layoutChanged = { [weak self, weak controller] in
            guard let controller, self?.fullscreenController === controller else { return }
            self?.updateFullscreenSurfaceGeometry()
            self?.captureLocalDisplayEvidence()
            self?.scheduleNativeCrossOrientationReconciliation()
        }
        controller.geometryTransitionChanged = { [weak self, weak controller] in
            guard let self, let controller, self.fullscreenController === controller else { return }
            self.refreshFullscreenInteraction()
            if controller.geometryTransitioning { self.stopLiveCards() }
            if !controller.geometryTransitioning {
                self.updateFullscreenSurfaceGeometry()
                self.captureLocalDisplayEvidence()
                self.retrySettledLocalDisplayCapture(controller)
                self.scheduleNativeCrossOrientationReconciliation()
            }
        }
        // Keep the UIKit presentation block in this entry method so all existing
        // OEM/Zoom cleanup contracts remain anchored to one presentation path.
        let presentNativeZoom: () -> Void = { [weak self, weak controller] in
            guard let self, let controller else { return }
            guard self.fullscreenEntryID == entryID, self.fullscreenController === controller,
                  !self.fullscreenStopPending, self.running, self.displayedVideo,
                  self.presentedViewController == nil,
                  self.navigationController?.presentedViewController == nil else {
                self.abortNativeFullscreenEntry(entryID, controller: controller)
                return
            }
            if !self.nativeCrossOrientationActive {
                self.setNeedsUpdateOfSupportedInterfaceOrientations()
                self.navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            // The destination declares landscape. UIKit chooses orientation as
            // part of present(), rather than a pre-presentation geometry request.
            container.layoutIfNeeded()
            self.present(controller, animated: true) { [weak self, weak controller] in
                guard let self, let controller, self.fullscreenEntryID == entryID,
                      self.fullscreenController === controller else { return }
                controller.entryWillAppear = nil
                // A coordinator may be unavailable. Preserve the final destination;
                // this fallback is not evidence of continuous live playback.
                if self.videoSurface.superview !== container {
                    self.log("R295: UIKit coordinator unavailable; completion handoff")
                    self.installFullscreenSurface(in: container)
                }
                self.fullscreenEntryID = nil
                if self.fullscreenStopPending || !self.displayedVideo {
                    self.hideFullscreen()
                    return
                }
                self.updateFullscreenSurfaceGeometry(force: true)
                self.refreshFullscreenInteraction()
                if self.nativeCrossOrientationActive {
                    self.scheduleNativeCrossOrientationReconciliation()
                } else {
                    self.recoverFullscreenSceneOrientation(controller)
                }
                self.captureLocalDisplayEvidence()
                self.retrySettledLocalDisplayCapture(controller)
            }
        }
        presentNativeZoom()
    }

    // A clipped, moving or off-window source is not a reliable Zoom origin.
    private func canUseSettledLocalNativeZoom(mask: UIInterfaceOrientationMask) -> Bool {
        guard #available(iOS 18.0, macCatalyst 18.0, *) else { return false }
        guard let scene = view.window?.windowScene,
              scene.activationState == .foregroundActive,
              navigationController?.transitionCoordinator == nil,
              homePreviewAnimationID == nil, !homeLayoutTransactionActive,
              inlineVideoContainer.window === view.window,
              !inlineVideoContainer.isHidden, !inlineVideoContainer.bounds.isEmpty,
              let visible = persistentVideoHost.visibleRect(of: inlineVideoContainer) else { return false }
        guard rootOrientationMatches(mask, scene: scene), rootViewportMatches(mask) else { return false }
        let source = inlineVideoContainer.convert(inlineVideoContainer.bounds, to: persistentVideoHost)
        return visible.contains(source) && source.width.isFinite && source.height.isFinite
    }

    private func canAttemptNativeCrossOrientation(scene: UIWindowScene) -> Bool {
        // The candidate is device-testable from a normal IPA. Developers can
        // force the known root path with the launch argument for A/B comparison.
        guard UIDevice.current.userInterfaceIdiom == .phone,
              !nativeCrossOrientationRejected,
              !ProcessInfo.processInfo.arguments.contains("--disable-cross-orientation-zoom"),
              scene.interfaceOrientation == .portrait, rootViewportMatches(.portrait),
              homePreviewHasCommitted, homePreviewHasAppeared,
              !homeDashboardLayoutPending, !homePreviewRecheckPending,
              !UIAccessibility.isReduceMotionEnabled,
              frozenHomeViewportConstraints.isEmpty,
              let scroll = homeVideoScroll, let footer = homeFooter else { return false }
        return scroll.bounds.width > 0 && scroll.bounds.height > 0 && !footer.bounds.isEmpty
    }

    private func nativeCrossOrientationDestinationMatches(_ controller: NativeVideoFullscreenController) -> Bool {
        guard let container = controller.viewIfLoaded, let window = container.window,
              let scene = window.windowScene,
              rootOrientationMatches(controller.orientationMask, scene: scene),
              container.bounds.width > container.bounds.height else { return false }
        return FullscreenSafeAreaGeometry.matchesFullWindowDestination(container.bounds,
            window: window.bounds, scene: scene.coordinateSpace.bounds)
    }

    private func scheduleNativeCrossOrientationReconciliation() {
        guard nativeCrossOrientationActive, !nativeCrossOrientationReady,
              !nativeCrossOrientationReconciliationScheduled, fullscreenEntryID == nil,
              fullscreenExitRotationID == nil, let controller = fullscreenController else { return }
        nativeCrossOrientationReconciliationScheduled = true
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let self, let controller, self.fullscreenController === controller else { return }
            self.nativeCrossOrientationReconciliationScheduled = false
            guard self.nativeCrossOrientationActive, !self.nativeCrossOrientationReady,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  !self.fullscreenStopPending, self.running, self.displayedVideo,
                  controller.viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive else { return }
            if let coordinator = controller.transitionCoordinator ?? self.transitionCoordinator ?? self.navigationController?.transitionCoordinator {
                self.nativeCrossOrientationReconciliationScheduled = true
                let registered = coordinator.animate(alongsideTransition: nil) { [weak self, weak controller] _ in
                    guard let self, let controller, self.fullscreenController === controller else { return }
                    self.nativeCrossOrientationReconciliationScheduled = false
                    self.scheduleNativeCrossOrientationReconciliation()
                }
                if !registered { self.nativeCrossOrientationReconciliationScheduled = false }
                return
            }
            guard self.inlineGeometryTransitionID == nil, !controller.geometryTransitioning,
                  !controller.isBeingPresented, !controller.isBeingDismissed else { return }
            guard self.nativeCrossOrientationDestinationMatches(controller) else {
                // Never follow a failed Zoom with a second forced rotation.
                // Restore the home; a subsequent OEM request uses the known root route.
                self.nativeCrossOrientationRejected = true
                self.log("R440 native Zoom destination mismatch; restoring home, root route on next OEM entry")
                self.dismissNativeFullscreen(animated: false)
                return
            }
            self.nativeCrossOrientationReady = true
            self.log("R440 native Zoom destination settled; root=\(self.view.bounds.size) modal=\(controller.view.bounds.size)")
            self.updateFullscreenSurfaceGeometry(force: true)
            controller.view.layoutIfNeeded()
            self.refreshFullscreenInteraction()
            self.captureLocalDisplayEvidence()
        }
    }

    private func releaseNativeCrossOrientationHomeFreeze() {
        guard nativeCrossOrientationActive else { return }
        nativeCrossOrientationActive = false
        nativeCrossOrientationReady = false
        nativeCrossOrientationReconciliationScheduled = false
        thawHomeViewport()
        refreshDashboardStatus()
        if inlineGeometryTransitionID == nil && !inlinePortraitRecoveryPending {
            updateHomeDashboardColumnWidth()
            connectionControlLayer?.setLayoutReconciliationSuspended(false)
            connectionControlLayer?.reconcileSettledLayout()
        }
    }

    /// Rotate the visible root interface before presenting the fullscreen host.
    /// The existing Zoom transition then animates the same preview card to the
    /// fullscreen destination; the renderer is handed off by UIKit's coordinator.
    private func beginLocalZoomOrientation(_ id: UUID, mask: UIInterfaceOrientationMask,
                                           scene: UIWindowScene, onReady: @escaping () -> Void) {
        guard fullscreenEntryID == id, let controller = fullscreenController,
              scene.activationState == .foregroundActive else {
            if let controller = fullscreenController { abortNativeFullscreenEntry(id, controller: controller) }
            return
        }
        localZoomOrientationPendingID = id
        localZoomOrientationMask = mask
        localZoomOrientationScene = scene
        localZoomPresentation = onReady
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if rootOrientationMatches(mask, scene: scene), inlineGeometryTransitionID == nil {
            completeLocalZoomOrientation(id, cancelled: false)
        } else if inlineGeometryTransitionID == nil {
            log("R401 local root orientation requested before native Zoom mask=\(mask.rawValue)")
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self, weak controller] error in
                DispatchQueue.main.async {
                    guard let self, let controller, self.localZoomOrientationPendingID == id,
                          self.fullscreenController === controller else { return }
                    self.log("R401 local root orientation rejected: \(error)")
                    self.localZoomOrientationPendingID = nil
                    self.localZoomOrientationMask = nil
                    self.localZoomOrientationScene = nil
                    self.localZoomPresentation = nil
                    self.abortNativeFullscreenEntry(id, controller: controller)
                }
            }
        }
        // Bounded fallback for scenes that accept the request without delivering
        // a transition callback. It never presents while UIKit is still rotating.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.completeLocalZoomOrientation(id, cancelled: false, finalAttempt: true)
        }
    }

    private func completeLocalZoomOrientation(_ id: UUID, cancelled: Bool, finalAttempt: Bool = false) {
        guard localZoomOrientationPendingID == id, fullscreenEntryID == id,
              let controller = fullscreenController, let scene = localZoomOrientationScene,
              let mask = localZoomOrientationMask, inlineGeometryTransitionID == nil else { return }
        guard !cancelled, scene.activationState == .foregroundActive,
              rootOrientationMatches(mask, scene: scene), !fullscreenStopPending,
              running, displayedVideo else {
            localZoomOrientationPendingID = nil
            localZoomOrientationMask = nil
            localZoomOrientationScene = nil
            localZoomPresentation = nil
            log("R401 local root orientation did not settle; native Zoom entry cancelled")
            abortNativeFullscreenEntry(id, controller: controller)
            return
        }
        // Do not start Zoom until the home coordinate system has the target
        // orientation. UIKit may update interfaceOrientation before the root view.
        guard transitionCoordinator == nil, navigationController?.transitionCoordinator == nil else { return }
        view.layoutIfNeeded()
        guard rootViewportMatches(mask) else {
            if finalAttempt { abortNativeFullscreenEntry(id, controller: controller) }
            return
        }
        localZoomOrientationPendingID = nil
        localZoomOrientationMask = nil
        localZoomOrientationScene = nil
        let presentation = localZoomPresentation
        localZoomPresentation = nil
        log("R401 local root orientation settled; presenting native Zoom")
        presentation?()
    }

    private func rootViewportMatches(_ mask: UIInterfaceOrientationMask) -> Bool {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return false }
        return mask == .portrait ? size.height >= size.width : size.width > size.height
    }

    // The system rotates the root interface first; its transition coordinator
    // lays out the live card in the same controller. A same-orientation change
    // requires only layout. Never create a snapshot or another renderer.
    private func beginRootFullscreen(mask: UIInterfaceOrientationMask) {
        guard let scene = view.window?.windowScene, scene.activationState == .foregroundActive else { return }
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        let id = UUID()
        fullscreenEntryID = id
        fullscreenStopPending = false
        freezeHomeViewport()
        rootFullscreenMask = mask
        connectionControlLayer?.setLayoutReconciliationSuspended(true)
        // Keep the same live preview host above home chrome for the system
        // transition; the coordinator expands it to the destination bounds.
        homeVisualContainer.bringSubviewToFront(persistentVideoHost)
        updateRootFullscreenAppearance()
        requestRootFullscreenGeometry(id: id, mask: mask, scene: scene)
    }

    private func updateRootFullscreenChrome() {
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func updateRootFullscreenAppearance() {
        updateRootFullscreenChrome()
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    private func rootOrientationMatches(_ mask: UIInterfaceOrientationMask, scene: UIWindowScene) -> Bool {
        scene.interfaceOrientation != .unknown && (mask == .portrait
            ? scene.interfaceOrientation == .portrait : scene.interfaceOrientation.isLandscape)
    }

    private func requestRootFullscreenGeometry(id: UUID, mask: UIInterfaceOrientationMask, scene: UIWindowScene) {
        if rootOrientationMatches(mask, scene: scene), rootViewportMatches(mask), inlineGeometryTransitionID == nil {
            animateRootCardWithoutRotation(id: id)
            return
        }
        // Arm recovery even if a mask update already started UIKit rotation.
        // The callback may be lost, but an active coordinator always wins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.reconcileRootTransition(id, allowMismatch: true)
        }
        // A mask update may already have started UIKit's root rotation. Do
        // not issue a competing geometry request while its coordinator owns it.
        guard inlineGeometryTransitionID == nil else { return }
        log("R397 root geometry requested mask=\(mask.rawValue)")
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.fullscreenEntryID == id || self.fullscreenExitRotationID == id else { return }
                self.log("R397 root geometry rejected: \(error)")
                self.reconcileRootTransition(id, allowMismatch: true)
            }
        }
    }

    private func reconcileRootTransition(_ id: UUID, allowMismatch: Bool) {
        guard let mask = rootFullscreenMask else { return }
        let target: UIInterfaceOrientationMask = fullscreenExitRotationID == id ? .portrait : mask
        let scene = viewIfLoaded?.window?.windowScene
        let matches = scene.map { rootOrientationMatches(target, scene: $0) && rootViewportMatches(target) } ?? false
        // Only a rejected request or the existing bounded recovery may settle
        // at the actual fallback viewport, and never during a UIKit animation.
        let action = RootFullscreenReconciliation.decide(
            current: fullscreenEntryID == id || fullscreenExitRotationID == id,
            cardAnimating: rootCardAnimationID != nil,
            activeCoordinator: transitionCoordinator != nil || navigationController?.transitionCoordinator != nil,
            targetMatches: matches, allowMismatch: allowMismatch)
        guard action != .wait else { return }
        if let rotation = inlineGeometryTransitionID { finishInlineGeometryTransition(rotation) }
        settleRootFullscreen(cancelled: action == .settleFallback)
    }

    /// For portrait-to-portrait (or an already rotated scene), UIKit has no
    /// geometry coordinator. Animate the actual card, not a screenshot.
    private func animateRootCardWithoutRotation(id: UUID) {
        guard rootCardAnimationID == nil, fullscreenEntryID == id || fullscreenExitRotationID == id else { return }
        guard !UIAccessibility.isReduceMotionEnabled, running, displayedVideo else {
            settleRootFullscreen(cancelled: false)
            return
        }
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        let entering = fullscreenEntryID == id
        if !entering {
            rootCardAnimationID = id
            UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
                self.unmountRootFullscreen()
                self.restoreRootPreviewHostOrder()
                self.connectionControlLayer?.reconcileRootTransitionLayout()
            }, completion: { [weak self] _ in
                guard let self, self.rootCardAnimationID == id else { return }
                self.rootCardAnimationID = nil
                self.settleRootFullscreen(cancelled: false)
            })
            return
        }
        let source = inlineVideoContainer.convert(inlineVideoContainer.bounds, to: view)
        rootCardAnimationID = id
        mountRootFullscreen()
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        let destination = inlineVideoContainer.convert(inlineVideoContainer.bounds, to: view)
        guard source.width > 0, source.height > 0, destination.width > 0, destination.height > 0 else {
            rootCardAnimationID = nil
            settleRootFullscreen(cancelled: false)
            return
        }
        let parent = inlineVideoContainer.superview ?? view
        let from = view.convert(source, to: parent)
        let to = view.convert(destination, to: parent)
        inlineVideoContainer.transform = CGAffineTransform(translationX: from.midX - to.midX, y: from.midY - to.midY)
            .scaledBy(x: from.width / to.width, y: from.height / to.height)
        UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
            self.inlineVideoContainer.transform = .identity
        }, completion: { [weak self] _ in
            guard let self, self.rootCardAnimationID == id else { return }
            self.rootCardAnimationID = nil
            self.settleRootFullscreen(cancelled: false)
        })
    }

    private func mountRootFullscreen() {
        guard rootFullscreenMask != nil, !rootFullscreenMounted else { return }
        rootFullscreenMounted = true
        fullscreenContainer = inlineVideoContainer
        // Change only geometry and z-order, not either view's parent.
        homeVisualContainer.bringSubviewToFront(persistentVideoHost)
        rootFullscreenHiddenAccessibilityViews = homeVisualContainer.subviews.filter { $0 !== persistentVideoHost }.map { ($0, $0.accessibilityElementsHidden) }
        for (child, _) in rootFullscreenHiddenAccessibilityViews { child.accessibilityElementsHidden = true }
        inlineVideoContainer.layer.cornerRadius = 0
        updateRootFullscreenChrome()
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        installFullscreenSurface(in: inlineVideoContainer)
    }

    private func unmountRootFullscreen() {
        guard rootFullscreenMounted else {
            // A coordinated exit has already restored the home. Do not
            // republish its content or lay out the card a second time.
            if !frozenHomeViewportConstraints.isEmpty {
                thawHomeViewport()
                refreshDashboardStatus()
            }
            return
        }
        // Switch ownership before thawing the home. Do not lay out an intermediate
        // state with fullscreen geometry and an already-restored home viewport.
        homeLayoutTransactionActive = true
        defer { homeLayoutTransactionActive = false }
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        restoreLivePanePlacement()
        NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)
        fullscreenSurfaceConstraints = []
        fullscreenContainer = nil
        rootFullscreenMounted = false
        inlineVideoContainer.layer.cornerRadius = Self.homePreviewCornerRadius
        inlineVideoContainer.layer.cornerCurve = .continuous
        for (child, previous) in rootFullscreenHiddenAccessibilityViews { child.accessibilityElementsHidden = previous }
        rootFullscreenHiddenAccessibilityViews = []
        updateRootFullscreenChrome()
        // Commit the home safe-area viewport only after restoring chrome and
        // removing fullscreen ownership. UIKit then supplies the destination width.
        thawHomeViewport()
        refreshDashboardStatus()
        view.layoutIfNeeded()
        updateHomeDashboardColumnWidth()
        homeDashboardHost?.view.invalidateIntrinsicContentSize()
        view.layoutIfNeeded()
        restoreInlineVideoSurface(reconcileGeometry: false)
        updateVideoAspect()
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        updateInlinePreviewShadow()
        // The settled preview gate alone re-enables raw surface input.
        videoSurface.resetTouchPresentationEvidence()
        receiver.resetLocalTouchPresentationEvidence()
        lastInlineTouchGateReport = nil
    }

    private func restoreRootPreviewHostOrder() {
        if let layer = connectionControlLayer, layer.superview === homeVisualContainer {
            let children = homeVisualContainer.subviews
            if let hostIndex = children.firstIndex(of: persistentVideoHost),
               let layerIndex = children.firstIndex(of: layer), hostIndex + 1 != layerIndex {
                homeVisualContainer.insertSubview(persistentVideoHost, belowSubview: layer)
            }
        }
        layoutPersistentVideoCard()
    }

    private func settleRootFullscreen(cancelled: Bool) {
        guard let mask = rootFullscreenMask, inlineGeometryTransitionID == nil, rootCardAnimationID == nil else { return }
        if fullscreenExitRotationID != nil {
            // Even a rejected portrait request must recover input on the
            // actual viewport. The root remains the authoritative orientation.
            if rootFullscreenMounted || !frozenHomeViewportConstraints.isEmpty {
                unmountRootFullscreen()
            }
            fullscreenExitRotationID = nil
            rootFullscreenMask = nil
            fullscreenStopPending = false
            restoreRootPreviewHostOrder()
            inlinePortraitRecoveryPending = false
            inlinePortraitRecoveryID = nil
            inlinePortraitRecoveryRequestedID = nil
            inlinePortraitRecoveryFallbackID = nil
            updateRootFullscreenAppearance()
            updateInlineSurfaceGeometry()
            view.layoutIfNeeded()
            layoutPersistentVideoCard()
            connectionControlLayer?.setLayoutReconciliationSuspended(false)
            connectionControlLayer?.reconcileSettledLayout()
            scheduleHomeDashboardLayout()
            refreshInlineInteraction()
            pictureInPicture.sourceMayBeReady()
            log("R397 root preview restored cancelled=\(cancelled) orientation=\(view.window?.windowScene?.interfaceOrientation.rawValue ?? 0) rootSize=\(view.bounds.size)")
        } else if fullscreenEntryID != nil {
            let orientationMatches = (view.window?.windowScene).map { rootOrientationMatches(mask, scene: $0) } ?? false
            if cancelled || !orientationMatches || !rootViewportMatches(mask) || fullscreenStopPending || !running || !displayedVideo {
                unmountRootFullscreen()
                fullscreenEntryID = nil
                rootFullscreenMask = nil
                fullscreenStopPending = false
                restoreRootPreviewHostOrder()
                updateRootFullscreenAppearance()
                if let scene = view.window?.windowScene, scene.interfaceOrientation.isLandscape {
                    let id = UUID()
                    inlinePortraitRecoveryID = id
                    inlinePortraitRecoveryPending = true
                    inlinePortraitRecoveryRequestedID = id
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [weak self] error in
                        DispatchQueue.main.async { self?.handleInlinePortraitRecoveryError(id, error: error) }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        guard let self, self.inlinePortraitRecoveryID == id, self.inlineGeometryTransitionID == nil else { return }
                        self.inlinePortraitRecoveryID = nil
                        self.inlinePortraitRecoveryPending = false
                        self.refreshInlineInteraction()
                        self.connectionControlLayer?.setLayoutReconciliationSuspended(self.rootFullscreenMask != nil)
                        if self.rootFullscreenMask == nil { self.connectionControlLayer?.reconcileSettledLayout() }
                    }
                }
                refreshInlineInteraction()
                let keepControlLayerFrozen = inlinePortraitRecoveryPending
                connectionControlLayer?.setLayoutReconciliationSuspended(keepControlLayerFrozen)
                if !keepControlLayerFrozen { connectionControlLayer?.reconcileSettledLayout() }
                log("R397 root fullscreen entry cancelled")
                return
            }
            mountRootFullscreen()
            fullscreenEntryID = nil
            updateFullscreenSurfaceGeometry(force: true)
            view.layoutIfNeeded()
            fullscreenContainer?.layoutIfNeeded()
            refreshFullscreenInteraction()
            captureLocalDisplayEvidence()
            DispatchQueue.main.async { [weak self] in self?.captureLocalDisplayEvidence() }
            log("R397 root fullscreen settled")
        } else {
            updateFullscreenSurfaceGeometry(force: true)
            refreshFullscreenInteraction()
        }
    }

    private func exitRootFullscreen() {
        guard rootFullscreenMask != nil, fullscreenExitRotationID == nil else { return }
        let id = UUID()
        fullscreenExitRotationID = id
        refreshLiveBMSInteraction()
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        stopLiveCards()
        updateRootFullscreenAppearance()
        if let scene = view.window?.windowScene {
            requestRootFullscreenGeometry(id: id, mask: .portrait, scene: scene)
        } else {
            settleRootFullscreen(cancelled: true)
        }
    }

    private func retrySettledLocalDisplayCapture(_ controller: NativeVideoFullscreenController) {
        // UIKit's coordinator may still exist inside its completion callback.
        // Recheck once on the next main-queue turn, with all measurement gates
        // intact. No polling timer, no automatic reconnect, no guessed insets.
        DispatchQueue.main.async { [weak self, weak controller] in
            guard let self, let controller, self.fullscreenController === controller,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  !self.fullscreenStopPending, self.running, self.displayedVideo else { return }
            self.captureLocalDisplayEvidence()
        }
    }

    private func recoverFullscreenSceneOrientation(_ controller: NativeVideoFullscreenController) {
        // One call from the matching presentation completion only. Do not
        // request from layout callbacks or invent a safe area on rejection.
        guard fullscreenController === controller, fullscreenEntryID == nil,
              fullscreenExitRotationID == nil, !fullscreenStopPending,
              let scene = controller.viewIfLoaded?.window?.windowScene,
              scene.interfaceOrientation != .unknown,
              scene.interfaceOrientation.isLandscape != (controller.orientationMask == .landscape) else { return }
        log("R396 fullscreen scene orientation mismatch: actual=\(scene.interfaceOrientation.rawValue) target=\(controller.orientationMask.rawValue); requesting native scene geometry")
        controller.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: controller.orientationMask)) { [weak self, weak controller] error in
            DispatchQueue.main.async {
                guard let self, let controller, self.fullscreenController === controller,
                      self.fullscreenExitRotationID == nil else { return }
                self.log("R396 fullscreen scene geometry request rejected: \(error)")
            }
        }
    }

    private func installFullscreenSurface(in container: UIView) {
        finishHomeLayoutForSystemTransition()
        homePreviewAnimationID = nil
        videoSurface.resetTouchPresentationEvidence()
        receiver.resetLocalTouchPresentationEvidence()
        antBMS.setPreviewCardSuppressed(false)
        NSLayoutConstraint.deactivate(inlineVideoConstraints)
        videoSurface.setPreviewClip(false)
        videoSurface.setPreviewInteractionViewport(nil)
        NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)
        videoSurface.transform = .identity
        videoSurface.layer.cornerRadius = 0
        videoSurface.layer.cornerCurve = .circular
        videoSurface.clipsToBounds = false
        if videoSurface.superview !== container { container.addSubview(videoSurface) }
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        fullscreenSurfaceConstraints = [
            videoSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            videoSurface.topAnchor.constraint(equalTo: container.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor)]
        NSLayoutConstraint.activate(fullscreenSurfaceConstraints)
        updateFullscreenSurfaceGeometry(force: true)
        container.layoutIfNeeded()
    }

    private func coordinateNativeZoomEntry(_ coordinator: UIViewControllerTransitionCoordinator?,
        controller: NativeVideoFullscreenController, id: UUID) {
        // Do not move the renderer before presenting. UIKit resolves the source
        // view itself; its internal snapshot/live rendering policy is not public.
        guard let coordinator, coordinator.viewController(forKey: .to) === controller,
              fullscreenEntryID == id, fullscreenController === controller else { return }
        let registered = coordinator.animate(alongsideTransition: { [weak self, weak controller] context in
            guard let self, let controller, context.viewController(forKey: .to) === controller,
                  self.fullscreenEntryID == id,
                  self.fullscreenController === controller else { return }
            self.installFullscreenSurface(in: controller.view)
            self.log("R295: renderer handoff in UIKit transition coordinator")
        }, completion: { [weak self, weak controller] context in
            guard context.isCancelled, let self, let controller,
                  context.viewController(forKey: .to) === controller,
                  self.fullscreenEntryID == id, self.fullscreenController === controller else { return }
            self.abortNativeFullscreenEntry(id, controller: controller)
        })
        if !registered { log("R295: coordinator rejected registration; defer handoff") }
    }

    private func abortNativeFullscreenEntry(_ id: UUID, controller: NativeVideoFullscreenController) {
        guard fullscreenEntryID == id, fullscreenController === controller else { return }
        if localZoomOrientationPendingID == id {
            localZoomOrientationPendingID = nil
            localZoomOrientationMask = nil
            localZoomOrientationScene = nil
            localZoomPresentation = nil
        }
        controller.entryWillAppear = nil
        controller.layoutChanged = nil
        controller.geometryTransitionChanged = nil
        NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)
        fullscreenSurfaceConstraints = []
        fullscreenContainer = nil
        fullscreenController = nil
        fullscreenStopPending = false
        let recoveryScene = view.window?.windowScene
        inlinePortraitRecoveryPending = recoveryScene?.interfaceOrientation.isLandscape == true
        inlinePortraitRecoveryID = inlinePortraitRecoveryPending ? id : nil
        if nativeCrossOrientationActive { nativeCrossOrientationRejected = true }
        releaseNativeCrossOrientationHomeFreeze()
        videoSurface.transform = .identity
        videoSurface.layer.cornerRadius = 0
        videoSurface.layer.cornerCurve = .circular
        videoSurface.clipsToBounds = false
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        restoreInlineVideoSurface()
        updateVideoAspect()
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
        // Called after UIKit reports cancellation. A stale presentation
        // completion cannot install the renderer: identity was cleared above.
        fullscreenEntryID = nil
        scheduleSettledPreviewReconciliation()
        refreshInlineInteraction()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        setNeedsUpdateOfSupportedInterfaceOrientations()
        if let scene = recoveryScene, inlinePortraitRecoveryID == id,
           scene.interfaceOrientation.isLandscape, inlineGeometryTransitionID == nil,
           inlinePortraitRecoveryRequestedID != id {
            inlinePortraitRecoveryRequestedID = id
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [weak self] error in
                DispatchQueue.main.async { self?.handleInlinePortraitRecoveryError(id, error: error) }
            }
        }
        if let recoveryID = inlinePortraitRecoveryID {
            scheduleInlinePortraitRecoveryFallback(recoveryID)
        }
    }

    private func refreshLiveBMSInteraction() {
        let stable = running && displayedVideo && fullscreenContainer?.window != nil
            && (!nativeCrossOrientationActive || (nativeCrossOrientationReady && inlineGeometryTransitionID == nil
                && fullscreenController.map { nativeCrossOrientationDestinationMatches($0) } == true))
            && fullscreenEntryID == nil && fullscreenExitRotationID == nil && !fullscreenStopPending
            && (rootFullscreenMounted ? inlineGeometryTransitionID == nil : fullscreenController?.geometryTransitioning == false)
            && UIApplication.shared.applicationState == .active
        antBMS.setReservedCardInteraction(liveBMSWantsInteraction && stable)
    }

    private func refreshFullscreenInteraction() {
        refreshLiveBMSInteraction()
        if rootFullscreenMask != nil {
            let enabled = running && displayedVideo && rootFullscreenMounted && fullscreenEntryID == nil
                && fullscreenExitRotationID == nil && inlineGeometryTransitionID == nil && !fullscreenStopPending
                && videoSurface.window != nil && videoSurface.superview === fullscreenContainer
                && videoSurface.bounds.width > 0 && videoSurface.bounds.height > 0
            if !enabled { videoSurface.releaseAllTouches() }
            videoSurface.isUserInteractionEnabled = enabled
            return
        }
        guard let controller = fullscreenController else { return }
        let enabled = running && displayedVideo && fullscreenEntryID == nil && fullscreenExitRotationID == nil
            && (!nativeCrossOrientationActive || (nativeCrossOrientationReady && inlineGeometryTransitionID == nil
                && UIApplication.shared.applicationState == .active
                && nativeCrossOrientationDestinationMatches(controller)))
            && !controller.geometryTransitioning && !fullscreenStopPending
            && controller.viewIfLoaded?.window != nil && videoSurface.superview === fullscreenContainer
        if !enabled { videoSurface.releaseAllTouches() }
        videoSurface.isUserInteractionEnabled = enabled
    }

    private var localFullCanvasRasterMatches: Bool {
        guard localFullCanvasActive, let liveDisplay,
              FullscreenSafeAreaGeometry.matchesProtocolRaster(videoSurface.reportedVideoRaster,
                width: liveDisplay.width, height: liveDisplay.height) else { return false }
        return FullscreenSafeAreaGeometry.matchesCanvasAspect(videoSurface.reportedVideoPresentationSize,
            width: liveDisplay.width, height: liveDisplay.height)
    }

    /// UIKit's presentation animation may run after the destination model view
    /// already has final full-window bounds. Use the same canvas on both sides
    /// of completion only when the real window/scene and destination agree.
    private func entryFullscreenDestinationReady(in container: UIView) -> Bool {
        guard fullscreenEntryID != nil, fullscreenExitRotationID == nil,
              localZoomOrientationPendingID == nil,
              let window = container.window, let scene = window.windowScene else { return false }
        if rootFullscreenMounted {
            guard let mask = rootFullscreenMask, container === inlineVideoContainer,
                  rootViewportMatches(mask) else { return false }
            // UIKit can expose destination root bounds while the window/scene
            // coordinate-space sizes still use the previous orientation. Only
            // accept that exact UIKit-supplied target, not an aspect-ratio guess.
            if let target = rootRotationDestinationSize, inlineGeometryTransitionID != nil,
               FullscreenSafeAreaGeometry.matchesRotatingFullWindowDestination(container.bounds,
                    target: target, window: window.bounds, scene: scene.coordinateSpace.bounds) { return true }
        } else {
            guard inlineGeometryTransitionID == nil, let controller = fullscreenController,
                  controller.viewIfLoaded === container, !controller.geometryTransitioning,
                  rootOrientationMatches(controller.orientationMask, scene: scene) else { return false }
        }
        return FullscreenSafeAreaGeometry.matchesFullWindowDestination(container.bounds,
            window: window.bounds, scene: scene.coordinateSpace.bounds)
    }

    private func rootFullscreenDestinationReady(in container: UIView) -> Bool {
        guard rootFullscreenMounted, container === inlineVideoContainer,
              inlineGeometryTransitionID != nil, let target = rootRotationDestinationSize,
              let window = container.window, let scene = window.windowScene else { return false }
        return FullscreenSafeAreaGeometry.matchesRotatingFullWindowDestination(
            container.bounds, target: target, window: window.bounds, scene: scene.coordinateSpace.bounds)
    }

    private func fullscreenVideoInsets(in container: UIView) -> UIEdgeInsets {
        guard usesLocalPhoneAutoGeometry else { return .zero }
        let viewportIsStable = (fullscreenEntryID == nil && fullscreenExitRotationID == nil
            && (!nativeCrossOrientationActive || (nativeCrossOrientationReady && inlineGeometryTransitionID == nil))
            && fullscreenController?.geometryTransitioning != true && (!rootFullscreenMounted || inlineGeometryTransitionID == nil))
            || entryFullscreenDestinationReady(in: container) || rootFullscreenDestinationReady(in: container)
        if localFullCanvasRasterMatches, let liveDisplay,
           FullscreenSafeAreaGeometry.allowsFullCanvasViewport(container.bounds,
                width: liveDisplay.width, height: liveDisplay.height, isStable: viewportIsStable) { return .zero }
        guard let scene = container.window?.windowScene else {
            var fallback = container.safeAreaInsets; fallback.bottom = 0; return fallback
        }
        let orientation: FullscreenSafeAreaGeometry.Orientation
        switch scene.interfaceOrientation {
        case .portrait, .portraitUpsideDown: orientation = .portrait
        case .landscapeLeft, .landscapeRight: orientation = .landscape
        default:
            var fallback = container.safeAreaInsets; fallback.bottom = 0; return fallback
        }
        let safe = container.safeAreaInsets
        guard let plan = FullscreenSafeAreaGeometry.plan(bounds: container.bounds,
            safeAreaInsets: FullscreenSafeAreaGeometry.Insets(top: safe.top, left: safe.left,
                bottom: safe.bottom, right: safe.right), orientation: orientation) else {
            var fallback = safe; fallback.bottom = 0; return fallback
        }
        let rect = plan.contentRect, bounds = container.bounds
        return UIEdgeInsets(top: max(0, rect.minY - bounds.minY),
            left: max(0, rect.minX - bounds.minX),
            bottom: max(0, bounds.maxY - rect.maxY),
            right: max(0, bounds.maxX - rect.maxX))
    }

    /// Only settled, full-size local phone landscape can use physical pixel regions.
    /// No new decoder, no stream resize and existing HID report format.
    private func livePaneFrames(in container: UIView) -> CarPlayPanePlacement? {
        guard running, displayedVideo, usesLocalPhoneGeometry, fullscreenEntryID == nil,
              fullscreenExitRotationID == nil, (rootFullscreenMounted ? inlineGeometryTransitionID == nil : fullscreenController?.geometryTransitioning == false),
              let snapshot = livePaneSnapshot, snapshot.mode == currentPreferenceScope,
              let scene = container.window?.windowScene,
              scene.interfaceOrientation.isLandscape else { return nil }
        let native = scene.screen.nativeBounds.size
        let width = max(native.width, native.height), height = min(native.width, native.height)
        let bounds = container.bounds, scale = scene.screen.nativeScale
        guard width > 0, height > 0, width <= 16384, height <= 16384,
              bounds.origin == .zero, scale > 0,
              abs(bounds.width * scale - width) <= 2, abs(bounds.height * scale - height) <= 2 else { return nil }
        let display = CarPlayDisplayGeometry.Rect(x: 0, y: 0, width: Int(width), height: Int(height))
        let candidate: CarPlayGeometrySession.LayerPlan
        let preset: Bool
        if case let .defined(definition) = snapshot.definition, definition.localBatterySplit != nil {
            // Local layout uses conservative physical safe pixels. Round inwards
            // so no edge of either view can enter a cutout or system gesture area.
            guard antBMS.displayEnabled else { return nil }
            let safe = bounds.inset(by: container.safeAreaInsets).intersection(bounds)
            guard !safe.isNull, !safe.isEmpty,
                  [safe.minX, safe.minY, safe.maxX, safe.maxY].allSatisfy({ $0.isFinite }) else { return nil }
            let sx = width / bounds.width, sy = height / bounds.height
            let left = Int(ceil(safe.minX * sx)), top = Int(ceil(safe.minY * sy))
            let right = Int(floor(safe.maxX * sx)), bottom = Int(floor(safe.maxY * sy))
            let usable = CarPlayDisplayGeometry.Rect(x: left, y: top, width: right - left, height: bottom - top)
            // At least 44 points per dimension, including when the native and
            // logical screen sizes differ slightly due to pixel rounding.
            guard let split = snapshot.localBatteryLayerPlan(actualDisplay: display, usable: usable,
                minimumPixels: Int(ceil(44 * max(sx, sy)))) else { return nil }
            candidate = split
            preset = true
        } else {
            guard let explicit = snapshot.layerCandidate else { return nil }
            candidate = explicit
            preset = false
        }
        guard let projection = CarPlayPaneProjection(display: display, bounds: bounds,
                    scale: scale, pixelTolerance: 2) else { return nil }
        // One validated placement owns video, battery, status and touch geometry.
        return CarPlayPanePlacement.make(plan: candidate, projection: projection,
            videoViewport: bounds.inset(by: fullscreenVideoInsets(in: container)),
            safe: bounds.inset(by: container.safeAreaInsets), preset: preset,
            batteryEnabled: antBMS.displayEnabled)
    }

    /// Startup View Area already lives inside the full video. Never shrink that
    /// video a second time. Mount the existing read-only BMS image in the strip.
    private func startupReservedStrip(in container: UIView, insets: UIEdgeInsets) -> CGRect? {
        guard running, displayedVideo, usesLocalPhoneGeometry, fullscreenEntryID == nil,
              fullscreenExitRotationID == nil, (rootFullscreenMounted ? inlineGeometryTransitionID == nil : fullscreenController?.geometryTransitioning == false),
              container.window?.windowScene?.interfaceOrientation.isLandscape == true,
              let snapshot = livePaneSnapshot, snapshot.mode == currentPreferenceScope, let liveDisplay,
              FullscreenSafeAreaGeometry.matchesProtocolRaster(videoSurface.reportedVideoRaster, width: liveDisplay.width, height: liveDisplay.height),
              FullscreenSafeAreaGeometry.matchesCanvasAspect(videoSurface.reportedVideoPresentationSize, width: liveDisplay.width, height: liveDisplay.height) else { return nil }
        let decision = CarPlayGeometryWire.decide(snapshot, width: liveDisplay.width, height: liveDisplay.height, dynamic: false)
        let shared = CarPlayGeometryWire.sharedOperation(snapshot, decision: decision, width: liveDisplay.width, height: liveDisplay.height)
        let stripDecision = shared.map { CarPlayGeometryWire.Decision.viewArea($0, safeArea: $0, drawOutside: true) } ?? decision
        guard let strip = CarPlayGeometryWire.reservedStrip(stripDecision, width: liveDisplay.width, height: liveDisplay.height) else { return nil }
        return CarPlayGeometryWire.reservedFrame(strip, width: liveDisplay.width, height: liveDisplay.height,
            viewport: container.bounds.inset(by: insets), safe: container.bounds.inset(by: container.safeAreaInsets))
    }

    private func restoreLivePanePlacement() {
        stopLiveCards()
        if livePaneActive { videoSurface.releaseAllTouches() }
        videoSurface.setLiveTouchPlan(nil)
        livePaneActive = false
        liveBMSWantsInteraction = false
        antBMS.restoreLiveCardPlacement()
    }

    /// Geometry-only evidence for device validation. This does not assert that
    /// the remote sender actually honored Safe Area or that wallpaper fills it.
    private func recordFullscreenGeometryEvidence(in container: UIView, insets: UIEdgeInsets, multiRegion: Bool, plannedSurface: CGRect) {
        guard usesLocalPhoneAutoGeometry, fullscreenGeometryHistory.hasActiveSession, let liveDisplay else { return }
        let stable = fullscreenEntryID == nil && fullscreenExitRotationID == nil
            && fullscreenController?.geometryTransitioning != true && (!rootFullscreenMounted || inlineGeometryTransitionID == nil)
        let evidence = FullscreenSafeAreaGeometry.evidenceLine(width: liveDisplay.width, height: liveDisplay.height,
            raster: videoSurface.reportedVideoRaster, presentation: videoSurface.reportedVideoPresentationSize,
            viewport: container.bounds, stable: stable, protocolEligible: localFullCanvasActive,
            measuredInsets: .init(top: container.safeAreaInsets.top, left: container.safeAreaInsets.left,
                bottom: container.safeAreaInsets.bottom, right: container.safeAreaInsets.right),
            appliedInsets: .init(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right),
            multiRegion: multiRegion) + " " + FullscreenSafeAreaGeometry.bottomGapEvidence(
                viewport: container.bounds, surface: plannedSurface, presentation: videoSurface.reportedVideoPresentationSize) + " " + FullscreenSafeAreaGeometry.observedBottomEvidence(
                viewport: container.bounds, planned: plannedSurface, observed: videoSurface.frame,
                stable: stable && container.window != nil && videoSurface.transform.isIdentity)
        guard evidence != lastFullscreenGeometryEvidence else { return }
        lastFullscreenGeometryEvidence = evidence
        fullscreenGeometryHistory.append(evidence)
        log(evidence)
    }

    private func updateFullscreenSurfaceGeometry(force: Bool = false) {
        guard let container = fullscreenContainer,
              videoSurface.superview === container,
              (force || fullscreenExitRotationID == nil || fullscreenController?.geometryTransitioning == true
                || (rootFullscreenMounted && inlineGeometryTransitionID != nil)),
              fullscreenSurfaceConstraints.count == 4 else { return }
        let insets = fullscreenVideoInsets(in: container)
        let reserved = startupReservedStrip(in: container, insets: insets)
        // Do not combine the independent physical-pixel compositor with a partial protocol view.
        let partialStartup: Bool = {
            guard let snapshot = livePaneSnapshot, let liveDisplay else { return false }
            let decision = CarPlayGeometryWire.decide(snapshot, width: liveDisplay.width, height: liveDisplay.height, dynamic: false)
            if case .viewArea = decision { return true }
            return CarPlayGeometryWire.sharedOperation(snapshot, decision: decision, width: liveDisplay.width, height: liveDisplay.height) != nil
        }()
        let frames = partialStartup ? nil : livePaneFrames(in: container)
        let bounds = container.bounds
        let constants: [CGFloat]
        if let frames {
            constants = [frames.main.minX, frames.main.maxX - bounds.maxX,
                         frames.main.minY, frames.main.maxY - bounds.maxY]
        } else {
            constants = [insets.left, -insets.right, insets.top, -insets.bottom]
        }
        let changed = zip(fullscreenSurfaceConstraints, constants).contains { pair in
            abs(pair.0.constant - pair.1) > 0.01
        }
        // End old gestures before any pane, constraint or touch plan is changed.
        // setLiveTouchPlan separately releases when only pixel routing changes.
        if changed { videoSurface.releaseAllTouches() }
        if let frames {
            if !livePaneActive { videoSurface.releaseAllTouches() }
            livePaneActive = true
            videoSurface.setLiveTouchPlan(frames.touchPlan)
            antBMS.placeLiveCard(in: container, frame: frames.battery, adaptive: frames.adaptiveBMS)
            antBMS.placeLiveStatus(in: container, frame: frames.status)
            liveBMSWantsInteraction = frames.touchPlan.backToFront[1].layer.touch == .receive
            refreshLiveBMSInteraction()
            refreshLiveCards(in: container, plan: frames.touchPlan, projection: frames.projection)
        } else if let reserved {
            stopLiveCards()
            if livePaneActive { videoSurface.releaseAllTouches() }
            livePaneActive = false
            videoSurface.setLiveTouchPlan(nil)
            antBMS.placeLiveCard(in: container, frame: reserved)
            antBMS.placeLiveStatus(in: container, frame: nil)
            // Only the explicitly reserved strip can receive local card gestures.
            liveBMSWantsInteraction = true
            refreshLiveBMSInteraction()
        } else {
            restoreLivePanePlacement()
        }
        // Report the planned constraint rectangle, not the previous layout pass.
        let plannedSurface = CGRect(x: bounds.minX + constants[0], y: bounds.minY + constants[2],
            width: bounds.width + constants[1] - constants[0], height: bounds.height + constants[3] - constants[2])
        recordFullscreenGeometryEvidence(in: container, insets: insets, multiRegion: frames != nil || reserved != nil, plannedSurface: plannedSurface)
        guard force || changed else { return }
        for (constraint, value) in zip(fullscreenSurfaceConstraints, constants) { constraint.constant = value }
        container.setNeedsLayout()
    }



    @objc private func exitFullscreenAnimated() {
        guard fullscreenEntryID == nil, fullscreenExitRotationID == nil,
              fullscreenController?.geometryTransitioning != true else { return }
        if rootFullscreenMask != nil {
            guard inlineGeometryTransitionID == nil else { return }
            exitRootFullscreen()
        } else { dismissNativeFullscreen(animated: true) }
    }

    @objc private func hideFullscreen() {
        // A disconnect during presentation must wait for UIKit's completion.
        if fullscreenEntryID != nil || fullscreenExitRotationID != nil {
            fullscreenStopPending = true
            refreshFullscreenInteraction()
            return
        }
        if rootFullscreenMask != nil { exitRootFullscreen() }
        else { dismissNativeFullscreen(animated: false) }
    }

    private func dismissNativeFullscreen(animated: Bool, systemInitiated: Bool = false) {
        guard let controller = fullscreenController, fullscreenExitRotationID == nil else { return }
        let exitID = UUID()
        fullscreenExitRotationID = exitID
        stopLiveCards()
        refreshLiveBMSInteraction()
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let layoutChanged = controller.layoutChanged
        let geometryTransitionChanged = controller.geometryTransitionChanged
        // Prepare the real Zoom return card before UIKit resolves its source.
        // Keep the existing renderer fullscreen until the dismissal coordinator runs.
        updateVideoAspect()
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
        // Preserve live layout during UIKit geometry changes; touch stays disabled.
        controller.geometryTransitionChanged = nil
        let alreadyDetached = controller.presentingViewController == nil
            && controller.viewIfLoaded?.window == nil
            && !controller.isBeingPresented && !controller.isBeingDismissed
        // Both OEM-initiated and UIKit-initiated dismissals share the same
        // appearance fallback. Completion can precede UIKit's detachment.
        controller.systemDismissalDidSettle = { [weak self, weak controller] cancelled in
            guard let self, let controller, self.fullscreenExitRotationID == exitID,
                  self.fullscreenController === controller else { return }
            if cancelled {
                self.cancelNativeFullscreenDismissal(exitID, controller: controller,
                    layoutChanged: layoutChanged, geometryTransitionChanged: geometryTransitionChanged)
            } else {
                finishDismissal(self, controller)
            }
        }
        if systemInitiated {
            // UIKit already owns this dismissal. Never invoke dismiss again.
        } else if alreadyDetached {
            finishDismissal(self, controller)
        } else {
            controller.dismiss(animated: animated) { [weak self, weak controller] in
                finishDismissal(self, controller)
            }
        }
        func finishDismissal(_ owner: ReceiverViewController?, _ target: NativeVideoFullscreenController?) {
            guard let `self` = owner, let controller = target,
                  self.fullscreenExitRotationID == exitID,
                  self.fullscreenController === controller else { return }
            // An early completion is not evidence of cancellation. Wait for
            // detachment; only UIKit's cancellation/appearance path may reverse it.
            guard controller.presentingViewController == nil,
                  controller.viewIfLoaded?.window == nil,
                  !controller.isBeingDismissed, !controller.isBeingPresented else {
                self.scheduleSettledPreviewReconciliation()
                return
            }
            controller.systemDismissalDidSettle = nil
            controller.systemDismissalWillBegin = nil
            controller.layoutChanged = nil
            NSLayoutConstraint.deactivate(self.fullscreenSurfaceConstraints)
            self.fullscreenSurfaceConstraints = []
            self.fullscreenContainer = nil
            self.fullscreenController = nil
            // Keep the exit generation active until both preview constraints and layout settle.
            self.fullscreenStopPending = false
            // A coordinated return already owns the inline surface. Do not detach
            // it a second time at completion. The nonanimated path still reattaches.
            if self.videoSurface.superview !== self.inlineVideoContainer {
                self.videoSurface.removeFromSuperview()
            }
            self.videoSurface.transform = .identity
            self.videoSurface.layer.cornerRadius = 0
            self.videoSurface.layer.cornerCurve = .circular
            self.videoSurface.clipsToBounds = false
            let recoveryScene = self.view.window?.windowScene
            self.inlinePortraitRecoveryPending = recoveryScene?.interfaceOrientation.isLandscape == true
            self.inlinePortraitRecoveryID = self.inlinePortraitRecoveryPending ? exitID : nil
            self.releaseNativeCrossOrientationHomeFreeze()
            self.restoreInlineVideoSurface()
            self.updateVideoAspect()
            self.view.layoutIfNeeded()
            self.updateInlinePreviewShadow()
            self.fullscreenExitRotationID = nil
            self.scheduleSettledPreviewReconciliation()
            self.refreshInlineInteraction()
            self.navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            self.setNeedsUpdateOfSupportedInterfaceOrientations()
            // The revealed home controller already declares portrait-only support.
            // Avoid a redundant scene rotation if UIKit has returned to portrait.
            if let scene = recoveryScene, scene.interfaceOrientation.isLandscape,
               self.inlineGeometryTransitionID == nil, self.inlinePortraitRecoveryID == exitID,
               self.inlinePortraitRecoveryRequestedID != exitID {
                self.inlinePortraitRecoveryRequestedID = exitID
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [weak self] error in
                    DispatchQueue.main.async {
                        self?.handleInlinePortraitRecoveryError(exitID, error: error)
                    }
                }
            }
            if let recoveryID = self.inlinePortraitRecoveryID {
                self.scheduleInlinePortraitRecoveryFallback(recoveryID)
            }
            self.view.setNeedsLayout()
            self.pictureInPicture.sourceMayBeReady()
        }
        guard animated, !alreadyDetached, fullscreenExitRotationID == exitID else { return }
        // UIKit owns Zoom. Supply the existing live surface to the real target card
        // during its dismissal, not a snapshot or a second decoder. Its compositor
        // may still snapshot during Zoom; visual continuity requires device evidence.
        guard controller.transitionCoordinator?.viewController(forKey: .from) === controller,
              fullscreenExitRotationID == exitID, fullscreenController === controller else {
            log("R304: no matching UIKit dismissal coordinator; completion handoff")
            return
        }
        let registered = controller.transitionCoordinator?.animate(alongsideTransition: { [weak self, weak controller] context in
            guard let self, let controller, context.viewController(forKey: .from) === controller,
                  self.fullscreenExitRotationID == exitID, self.fullscreenController === controller else { return }
            self.prepareNativeZoomReturn(exitID, controller: controller)
        }, completion: { [weak self, weak controller] context in
            guard context.isCancelled, let self, let controller,
                  context.viewController(forKey: .from) === controller,
                  self.fullscreenExitRotationID == exitID, self.fullscreenController === controller else { return }
            self.cancelNativeFullscreenDismissal(exitID, controller: controller,
                layoutChanged: layoutChanged, geometryTransitionChanged: geometryTransitionChanged)
        }) ?? false
        if !registered { log("R299: UIKit dismissal coordinator unavailable; completion handoff") }
    }

    private func prepareNativeZoomReturn(_ id: UUID, controller: NativeVideoFullscreenController) {
        guard fullscreenExitRotationID == id, fullscreenController === controller,
              videoSurface.superview === controller.view, running, displayedVideo,
              !fullscreenStopPending, !inlineVideoContainer.isHidden else { return }
        // The exit generation continues to own the surface and block touches.
        // Settle the target card before moving the same renderer into it.
        updateVideoAspect()
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
        NSLayoutConstraint.deactivate(fullscreenSurfaceConstraints)
        fullscreenSurfaceConstraints = []
        restoreInlineVideoSurface()
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
    }

    private func cancelNativeFullscreenDismissal(_ id: UUID, controller: NativeVideoFullscreenController,
        layoutChanged: (() -> Void)?, geometryTransitionChanged: (() -> Void)?) {
        guard fullscreenExitRotationID == id, fullscreenController === controller else { return }
        // Cancellation is still a transition until the live destination geometry settles.
        controller.systemDismissalDidSettle = nil
        controller.layoutChanged = layoutChanged
        controller.geometryTransitionChanged = geometryTransitionChanged
        // Cancellation reverses any live handoff before releasing the exit gate.
        if videoSurface.superview !== controller.view {
            installFullscreenSurface(in: controller.view)
        }
        updateFullscreenSurfaceGeometry(force: true)
        controller.view.layoutIfNeeded()
        guard fullscreenExitRotationID == id, fullscreenController === controller else { return }
        fullscreenExitRotationID = nil
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // The exit generation forced fallback insets above. Re-evaluate the
        // restored fullscreen destination before allowing input. If UIKit is
        // still rotating, its existing geometry completion will reconcile again.
        updateFullscreenSurfaceGeometry(force: true)
        controller.view.layoutIfNeeded()
        refreshFullscreenInteraction()
        if fullscreenStopPending || !running || !displayedVideo {
            // Defer the nonanimated retry until UIKit finishes its cancellation callback.
            DispatchQueue.main.async { [weak self, weak controller] in
                guard let self, let controller, self.fullscreenController === controller,
                      self.fullscreenExitRotationID == nil,
                      self.fullscreenStopPending || !self.running || !self.displayedVideo else { return }
                self.hideFullscreen()
            }
        }
    }

    private func settledPreviewAction() -> PreviewReturnReconciliation.Action {
        let homeVisible = viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
            && presentedViewController == nil && navigationController?.presentedViewController == nil
            && (navigationController == nil || navigationController?.topViewController === self)
        let controller = fullscreenController
        let modalDetached = controller.map {
            $0.presentingViewController == nil && $0.viewIfLoaded?.window == nil
                && !$0.isBeingDismissed && !$0.isBeingPresented
        } ?? false
        return PreviewReturnReconciliation.decide(homeVisible: homeVisible,
            activeCoordinator: transitionCoordinator != nil || navigationController?.transitionCoordinator != nil,
            ownsFullscreen: controller != nil || fullscreenContainer != nil || rootFullscreenMask != nil,
            exitPending: fullscreenExitRotationID != nil, modalDetached: modalDetached,
            entryPending: fullscreenEntryID != nil, rendererInline: videoSurface.superview === inlineVideoContainer,
            rotationPending: inlineGeometryTransitionID != nil)
    }

    /// Reconcile only from the real, visible home hierarchy after UIKit has
    /// finished presentation and rotation. A generation is not proof that a
    /// transition is still active, and a lost callback must not lock input forever.
    private func scheduleSettledPreviewReconciliation() {
        guard !settledPreviewReconciliationScheduled,
              fullscreenExitRotationID != nil || inlineGeometryTransitionID != nil || inlinePortraitRecoveryPending
                || (rootFullscreenMask != nil && fullscreenEntryID != nil) else { return }
        settledPreviewReconciliationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.settledPreviewReconciliationScheduled = false }
            if let mask = self.rootFullscreenMask {
                if let id = self.fullscreenExitRotationID ?? self.fullscreenEntryID {
                    self.reconcileRootTransition(id, allowMismatch: false)
                } else if let rotation = self.inlineGeometryTransitionID,
                          self.rootFullscreenMounted, self.rootCardAnimationID == nil,
                          self.transitionCoordinator == nil, self.navigationController?.transitionCoordinator == nil,
                          let scene = self.viewIfLoaded?.window?.windowScene,
                          self.rootOrientationMatches(mask, scene: scene), self.rootViewportMatches(mask) {
                    self.finishInlineGeometryTransition(rotation)
                    self.settleRootFullscreen(cancelled: false)
                }
                return
            }
            if self.settledPreviewAction() == .finishModal {
                self.fullscreenController?.systemDismissalDidSettle?(false)
            }
            switch self.settledPreviewAction() {
            case .finishRotation:
                guard let id = self.inlineGeometryTransitionID else { return }
                self.log("R409 home visible without UIKit transition; reconciling orphaned rotation")
                self.finishInlineGeometryTransition(id)
            case .refresh:
                self.refreshInlineInteraction()
            case .wait, .finishModal:
                return
            }
            if let recoveryID = self.inlinePortraitRecoveryID, self.inlinePortraitRecoveryFallbackID == nil {
                self.scheduleInlinePortraitRecoveryFallback(recoveryID)
            }
        }
    }

    private func scheduleInlinePortraitRecoveryFallback(_ id: UUID) {
        let fallbackID = UUID()
        inlinePortraitRecoveryFallbackID = fallbackID
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.inlinePortraitRecoveryID == id,
                  self.inlinePortraitRecoveryFallbackID == fallbackID else { return }
            self.inlinePortraitRecoveryFallbackID = nil
            self.scheduleSettledPreviewReconciliation()
            guard self.inlinePortraitRecoveryPending, self.fullscreenContainer == nil,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  self.inlineGeometryTransitionID == nil,
                  self.transitionCoordinator == nil, self.navigationController?.transitionCoordinator == nil else { return }
            guard self.settledPreviewAction() == .refresh else { return }
            self.log("R403 portrait recovery timed out; reconciling settled preview")
            self.handleInlinePortraitRecoveryError(id, error: NSError(domain: "DerPlay.PortraitRecovery", code: 1))
        }
    }

    private func handleInlinePortraitRecoveryError(_ id: UUID, error: Error) {
        guard inlinePortraitRecoveryID == id, fullscreenContainer == nil else { return }
        log("R258 portrait recovery rejected: \(error)")
        // UIKit rejected the requested orientation. Use the actual settled
        // viewport rather than permanently blocking interaction. An active
        // system geometry transition still keeps touch disabled.
        // Keep input disabled while UIKit settles the actual fallback viewport.
        // A layout callback can itself finish portrait recovery; use the existing
        // geometry generation as a temporary gate only when no rotation owns it.
        let ownsLayoutGate = inlineGeometryTransitionID == nil
        if ownsLayoutGate { inlineGeometryTransitionID = id }
        updateVideoAspect()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
        if ownsLayoutGate, inlineGeometryTransitionID == id { inlineGeometryTransitionID = nil }
        guard inlinePortraitRecoveryID == id else { return }
        inlinePortraitRecoveryID = nil
        inlinePortraitRecoveryFallbackID = nil
        inlinePortraitRecoveryPending = false
        refreshInlineInteraction()
        connectionControlLayer?.setLayoutReconciliationSuspended(rootFullscreenMask != nil)
        if rootFullscreenMask == nil { connectionControlLayer?.reconcileSettledLayout() }
    }

    private func finishInlineGeometryTransition(_ id: UUID) {
        guard inlineGeometryTransitionID == id else { return }
        // The home preview's aspect/layout is intentionally frozen while the
        // root fullscreen session owns the scene. It is restored by unmountRootFullscreen.
        if rootFullscreenMask == nil && !nativeCrossOrientationActive { updateVideoAspect() }
        view.layoutIfNeeded()
        updateInlinePreviewShadow()
        inlineGeometryTransitionID = nil
        rootRotationDestinationSize = nil
        refreshInlineInteraction()
        let keepControlLayerFrozen = rootFullscreenMask != nil || inlinePortraitRecoveryPending || nativeCrossOrientationActive
        connectionControlLayer?.setLayoutReconciliationSuspended(keepControlLayerFrozen)
        // Reflow the home column only after UIKit has completed its native
        // transition. While root fullscreen is active, its layout remains frozen.
        view.setNeedsLayout()
        view.layoutIfNeeded()
        if !keepControlLayerFrozen { connectionControlLayer?.reconcileSettledLayout() }
        if nativeCrossOrientationActive { refreshFullscreenInteraction(); scheduleNativeCrossOrientationReconciliation() }
        scheduleLocalCalibrationResumeIfNeeded()
        // Give UIKit the first opportunity to return the entire interface to
        // portrait. Only request fallback geometry after its active transition
        // has settled, and never issue a second request for the same recovery.
        if fullscreenContainer == nil, inlinePortraitRecoveryPending,
           let recoveryID = inlinePortraitRecoveryID,
           inlinePortraitRecoveryRequestedID != recoveryID,
           let scene = view.window?.windowScene, scene.interfaceOrientation.isLandscape {
            inlinePortraitRecoveryRequestedID = recoveryID
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { [weak self] error in
                DispatchQueue.main.async { self?.handleInlinePortraitRecoveryError(recoveryID, error: error) }
            }
        }
        // Rearm after a real transition settles; a timer must never unlock input during rotation.
        if fullscreenContainer == nil, let recoveryID = inlinePortraitRecoveryID {
            scheduleInlinePortraitRecoveryFallback(recoveryID)
        }
    }

    private func refreshInlineInteraction() {
        guard fullscreenContainer == nil, videoSurface.superview === inlineVideoContainer else { return }
        let orientation = view.window?.windowScene?.interfaceOrientation
        // A detached scene cannot finish the requested portrait recovery.
        // Release only the pending request; any active geometry transition
        // still gates input, and a detached view must never accept touches.
        if inlinePortraitRecoveryPending, inlineGeometryTransitionID == nil,
           orientation == .portrait || orientation == nil {
            inlinePortraitRecoveryPending = false
            inlinePortraitRecoveryID = nil
            inlinePortraitRecoveryFallbackID = nil
        }
        let visiblePicture = persistentVideoHost.visibleRect(of: inlineVideoContainer)
        let enabled = running && displayedVideo && rootFullscreenMask == nil && rootCardAnimationID == nil
            && homePreviewAnimationID == nil
            && inlineGeometryTransitionID == nil && !inlinePortraitRecoveryPending
            && fullscreenEntryID == nil && fullscreenExitRotationID == nil && view.window?.windowScene != nil
            && !inlineVideoShadow.isHidden && !inlineVideoContainer.isHidden && inlineVideoContainer.window != nil
            && inlineVideoContainer.superview === persistentVideoHost && visiblePicture != nil
            && videoSurface.bounds.width > 0 && videoSurface.bounds.height > 0
        if !enabled {
            if videoSurface.isUserInteractionEnabled { videoSurface.releaseAllTouches() }
        }
        // Raw UIKit touches go directly to the surface in the sibling host.
        // There is no scroll recognizer or failure chain to re-arm.
        videoSurface.isUserInteractionEnabled = enabled
        guard running, displayedVideo else { lastInlineTouchGateReport = nil; return }
        let report = "R389 preview gate enabled=\(enabled) transition=\(inlineGeometryTransitionID != nil) recovery=\(inlinePortraitRecoveryPending) entry=\(fullscreenEntryID != nil) exit=\(fullscreenExitRotationID != nil) scene=\(view.window?.windowScene != nil) visible=\(!inlineVideoShadow.isHidden && !inlineVideoContainer.isHidden) attached=\(inlineVideoContainer.window != nil) boundsReady=\(videoSurface.bounds.width > 0 && videoSurface.bounds.height > 0)"
        if report != lastInlineTouchGateReport {
            lastInlineTouchGateReport = report
            log(report)
            if enabled, let window = videoSurface.window, let visiblePicture {
                let center = persistentVideoHost.convert(CGPoint(x: visiblePicture.midX, y: visiblePicture.midY), to: window)
                let hit = window.hitTest(center, with: nil)
                let reachesSurface = hit === videoSurface || hit?.isDescendant(of: videoSurface) == true
                log("R396 preview hit-test center reachesSurface=\(reachesSurface) target=\(hit.map { String(describing: type(of: $0)) } ?? "none") orientation=\(orientation?.rawValue ?? 0)")
            }
        }
    }

    // The card's parent is invariant for local preview/fullscreen. Geometry is
    // expressed in the root coordinate space, not scroll content coordinates.
    private func schedulePreviewGeometrySync() {
        guard !previewGeometrySyncPending, running, displayedVideo else { return }
        previewGeometrySyncPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.previewGeometrySyncPending = false
            guard self.running, self.displayedVideo, !self.rootFullscreenMounted,
                  self.rootFullscreenMask == nil, self.rootCardAnimationID == nil,
                  self.fullscreenContainer == nil, self.inlineGeometryTransitionID == nil,
                  self.fullscreenEntryID == nil, self.fullscreenExitRotationID == nil,
                  self.homeLayoutAnimator == nil,
                  self.viewIfLoaded?.window != nil else { return }
            // Read the final arranged row after UIKit has committed child layout.
            self.layoutPersistentVideoCard()
            self.updateInlinePreviewShadow()
            self.refreshInlineInteraction()
        }
    }

    private func layoutPersistentVideoCard() {
        guard isViewLoaded, persistentVideoHost.superview === homeVisualContainer, let scroll = homeVideoScroll else { return }
        persistentVideoHost.frame = homeVisualContainer.bounds
        if nativeCrossOrientationActive, fullscreenExitRotationID == nil { return }
        if rootFullscreenMask != nil, !rootFullscreenMounted, fullscreenExitRotationID == nil, inlineGeometryTransitionID != nil {
            // The inline card stays attached to the frozen home coordinates during rotation.
            return
        }
        let target: CGRect
        if rootFullscreenMounted {
            persistentVideoHost.setPreviewViewport(nil)
            target = persistentVideoHost.bounds
        } else {
            // The actual CarPlay picture owns the full row: no second aspect-fit
            // rectangle, no black side bars and no independent outer silhouette.
            target = inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)
            let viewport = scroll.convert(scroll.bounds, to: persistentVideoHost).intersection(persistentVideoHost.bounds)
            // The host clips only to the scroll viewport, not to another ratio box.
            persistentVideoHost.setPreviewViewport(rootFullscreenMask == nil && rootCardAnimationID == nil
                ? (inlineVideoContainer.isHidden || viewport.isNull ? .zero : viewport) : nil)
        }
        guard target.width.isFinite, target.height.isFinite, target.midX.isFinite, target.midY.isFinite,
              target.width >= 0, target.height >= 0 else { return }
        // Bounds/center remain meaningful while the same-direction animator
        // has a nonidentity transform. Never assign frame to a transformed view.
        if inlineVideoContainer.bounds.size != target.size {
            inlineVideoContainer.bounds = CGRect(origin: .zero, size: target.size)
        }
        if inlineVideoContainer.center != CGPoint(x: target.midX, y: target.midY) {
            inlineVideoContainer.center = CGPoint(x: target.midX, y: target.midY)
        }
        if !rootFullscreenMounted, appliedInlineRotation,
           videoSurface.superview === inlineVideoContainer {
            rotatedCropCenterX?.constant = target.width * rotatedCropCenterOffset.x
            rotatedCropCenterY?.constant = target.height * rotatedCropCenterOffset.y
        }
        inlineVideoContainer.layoutIfNeeded()
        // Apply the exact same visible region to ongoing touches, not just the
        // first UIKit hit. Do not modify another mode's detached renderer.
        if videoSurface.superview === inlineVideoContainer {
            if !rootFullscreenMounted, rootFullscreenMask == nil, rootCardAnimationID == nil {
                let visible = persistentVideoHost.visibleRect(of: inlineVideoContainer)
                videoSurface.setPreviewInteractionViewport(visible.map {
                    persistentVideoHost.convert($0, to: inlineVideoContainer)
                } ?? .zero)
            } else {
                videoSurface.setPreviewInteractionViewport(nil)
            }
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === homeVideoScroll, !rootFullscreenMounted, !committingRootHomeDestination else { return }
        layoutPersistentVideoCard()
        updateInlinePreviewShadow()
        refreshInlineInteraction()
    }

    private func updateInlinePreviewShadow() {
        guard !rootFullscreenMounted else { return }
        let rect = inlineVideoShadow.bounds
        inlineVideoShadow.layer.shadowPath = rect.isEmpty ? nil : UIBezierPath(
            roundedRect: rect, cornerRadius: Self.homePreviewCornerRadius).cgPath
    }

    private func restoreInlineVideoSurface(reconcileGeometry: Bool = true) {
        restoreLivePanePlacement()
        antBMS.setPreviewCardSuppressed(usesLocalPhoneGeometry)
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        if videoSurface.superview !== inlineVideoContainer {
            videoSurface.resetTouchPresentationEvidence()
            receiver.resetLocalTouchPresentationEvidence()
            lastInlineTouchGateReport = nil
            inlineVideoContainer.addSubview(videoSurface)
        }
        if reconcileGeometry { updateInlineSurfaceGeometry() }
    }

    private func updateInlineSurfaceGeometry() {
        // Keep the permanent root card aligned with the preview row even while
        // another output mode owns the surface in a modal controller. Only
        // attach renderer constraints when its actual parent is the card.
        // Keep session/decoded geometry separate from the frozen home target.
        // A stopped session may retain liveDisplay while the user selects a ratio.
        let plan = running ? (liveDisplay ?? planDisplay(for: targetScreen)) : planDisplay(for: targetScreen)
        let crop = eligibleInlineCrop
        let target = stableHomePreviewDimensions()
        let presentation = homePreviewPresentation(width: target.width, height: target.height)
        if !rootFullscreenMounted, inlinePreviewRotated != presentation.rotated {
            if videoSurface.superview === inlineVideoContainer { videoSurface.releaseAllTouches() }
            inlinePreviewRotated = presentation.rotated
            log("R451 preview source=\(target.width)x\(target.height) mode=\(outputMode.title) displayRatio=\(String(format: "%.3f", presentation.ratio)) rotated=\(presentation.rotated)")
        }
        layoutPersistentVideoCard()
        // During native dismissal the original fullscreen controller is retained
        // for cancellation, but the live renderer may already own the preview.
        guard !rootFullscreenMounted else { return }
        guard (fullscreenContainer == nil || fullscreenExitRotationID != nil),
              videoSurface.superview === inlineVideoContainer else { return }
        antBMS.setPreviewCardSuppressed(usesLocalPhoneGeometry)
        // Rebuild only when ownership, raster or verified crop actually changes.
        let raster = CGSize(width: CGFloat(plan.width), height: CGFloat(plan.height))
        if inlineVideoConstraints.allSatisfy({ $0.isActive }), !inlineVideoConstraints.isEmpty,
           appliedInlineCrop == crop, appliedInlineRaster == raster, appliedInlineRotation == presentation.rotated,
           videoSurface.transform == (presentation.rotated ? CGAffineTransform(rotationAngle: .pi / 2) : .identity) { return }
        videoSurface.releaseAllTouches()
        NSLayoutConstraint.deactivate(inlineVideoConstraints)
        videoSurface.transform = .identity
        rotatedCropCenterX = nil; rotatedCropCenterY = nil
        rotatedCropCenterOffset = .zero
        appliedInlineCrop = crop
        appliedInlineRaster = raster
        appliedInlineRotation = presentation.rotated
        videoSurface.setPreviewClip(crop != nil)
        if presentation.rotated {
            // The UIView remains the same renderer. Its unrotated bounds retain
            // the original raster aspect; UIKit converts touch.location(in: self)
            // through the inverse transform. Never rotate the HID stream twice.
            let sourceWidth = CGFloat(max(1, plan.width)), sourceHeight = CGFloat(max(1, plan.height))
            let cropWidth = CGFloat(max(1, crop?.width ?? plan.width))
            let cropHeight = CGFloat(max(1, crop?.height ?? plan.height))
            let cropX = CGFloat(crop?.x ?? 0), cropY = CGFloat(crop?.y ?? 0)
            rotatedCropCenterOffset = CGPoint(
                x: (cropY + cropHeight / 2 - sourceHeight / 2) / cropHeight,
                y: (sourceWidth / 2 - cropX - cropWidth / 2) / cropWidth)
            let cx = videoSurface.centerXAnchor.constraint(equalTo: inlineVideoContainer.centerXAnchor,
                constant: inlineVideoContainer.bounds.width * rotatedCropCenterOffset.x)
            let cy = videoSurface.centerYAnchor.constraint(equalTo: inlineVideoContainer.centerYAnchor,
                constant: inlineVideoContainer.bounds.height * rotatedCropCenterOffset.y)
            rotatedCropCenterX = cx; rotatedCropCenterY = cy
            inlineVideoConstraints = [cx, cy,
                videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor, multiplier: sourceWidth / cropWidth),
                videoSurface.heightAnchor.constraint(equalTo: inlineVideoContainer.widthAnchor, multiplier: sourceHeight / cropHeight)]
            NSLayoutConstraint.activate(inlineVideoConstraints)
            videoSurface.transform = CGAffineTransform(rotationAngle: .pi / 2)
            inlineVideoContainer.layoutIfNeeded()
            return
        }
        if let crop {
            // The single surface keeps its entire raster. Offset it behind the
            // clipped preview, so UIKit touch.location(in: surface) still uses
            // the full video coordinates without a second HID transform.
            inlineVideoConstraints = [
                inlineCropLeft.rightAnchor.constraint(equalTo: inlineVideoContainer.leftAnchor),
                inlineCropLeft.topAnchor.constraint(equalTo: inlineVideoContainer.topAnchor),
                inlineCropLeft.heightAnchor.constraint(equalToConstant: 0),
                inlineCropTop.bottomAnchor.constraint(equalTo: inlineVideoContainer.topAnchor),
                inlineCropTop.leftAnchor.constraint(equalTo: inlineVideoContainer.leftAnchor),
                inlineCropTop.widthAnchor.constraint(equalToConstant: 0),
                videoSurface.leftAnchor.constraint(equalTo: inlineCropLeft.leftAnchor),
                videoSurface.topAnchor.constraint(equalTo: inlineCropTop.topAnchor),
                videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.widthAnchor, multiplier: CGFloat(plan.width) / CGFloat(crop.width)),
                videoSurface.heightAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor, multiplier: CGFloat(plan.height) / CGFloat(crop.height))
            ]
            inlineVideoConstraints.append(crop.x == 0 ? inlineCropLeft.widthAnchor.constraint(equalToConstant: 0) : inlineCropLeft.widthAnchor.constraint(equalTo: inlineVideoContainer.widthAnchor, multiplier: CGFloat(crop.x) / CGFloat(crop.width)))
            inlineVideoConstraints.append(crop.y == 0 ? inlineCropTop.heightAnchor.constraint(equalToConstant: 0) : inlineCropTop.heightAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor, multiplier: CGFloat(crop.y) / CGFloat(crop.height)))
            NSLayoutConstraint.activate(inlineVideoConstraints)
            log("R396 preview crop=\(crop.x),\(crop.y),\(crop.width),\(crop.height) raster=\(plan.width)x\(plan.height); declaration only")
            return
        }
        inlineVideoConstraints = [
            videoSurface.leadingAnchor.constraint(equalTo: inlineVideoContainer.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: inlineVideoContainer.trailingAnchor),
            videoSurface.topAnchor.constraint(equalTo: inlineVideoContainer.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: inlineVideoContainer.bottomAnchor)
        ]
        NSLayoutConstraint.activate(inlineVideoConstraints)
    }

    @objc private func wifiPasswordEdited() {
        wifiPasswordReadID = nil
        wifiDeferredExitReadID = nil
        passwordLoadedForSSID = ssidField.text ?? ""
    }
    @objc private func networkNameChanged() {
        wifiPasswordReadID = nil
        wifiDeferredExitReadID = nil
        passwordLoadedForSSID = nil
        passwordField.text = ""; openNetworkSwitch.isOn = false; passwordStatus.text = ""
        // No table rebuild while the user is typing an SSID or composing Chinese text.
        refreshNetworkSummary()
    }
    @objc private func loadWiFiPassword() {
        let ssid = ssidField.text ?? ""
        guard !ssid.isEmpty, !wifiAddSavePending, !wifiPasswordReadPending,
              passwordLoadedForSSID != ssid else { return }
        passwordLoadedForSSID = ssid
        let readID = UUID()
        wifiPasswordReadID = readID
        // A slow Keychain call cannot be cancelled safely. Keep the pending guard
        // until it returns, but explain the wait without blocking the main queue.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.wifiPasswordReadID == readID else { return }
            self.passwordStatus.text = CWL("Wi-Fi 密码读取较慢，请稍候或手动输入密码。")
            self.statusLabel.text = CWL("Wi-Fi 密码读取较慢，请稍候或手动输入密码。")
        }
        wifiAddSaveQueue.async { [weak self] in
            let result: Result<(String?, Bool), Error> = Result {
                let saved = try WiFiCredentials.password(for: ssid)
                return (saved, WiFiCredentials.isTemporary(for: ssid))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard self.wifiPasswordReadID == readID else { return }
                self.wifiPasswordReadID = nil
                let saveAfterRead = self.wifiDeferredExitReadID == readID
                self.wifiDeferredExitReadID = nil
                guard self.ssidField.text == ssid, !self.wifiAddSavePending else { return }
                switch result {
                case .success(let (saved, temporary)):
                    if let saved {
                        self.passwordField.text = saved; self.openNetworkSwitch.isOn = saved.isEmpty
                        self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已读取保存的 Wi-Fi 配置")
                        // Only a successful read for the exited form can resume its save.
                        if saveAfterRead, self.activeWiFiForm == nil, !self.running, !self.waitingForNetwork {
                            self.saveCurrentWiFiPreset { [weak self] saved in
                                guard let self, !saved else { return }
                                self.alert(CWL("Wi-Fi 未保存"), self.passwordStatus.text ?? CWL("请重试"))
                            }
                        }
                    }
                case .failure(let error):
                    self.passwordLoadedForSSID = nil
                    if (error as NSError).domain == NSOSStatusErrorDomain,
                       (error as NSError).code == Int(errSecMissingEntitlement) {
                        self.passwordStatus.text = CWL("当前签名无法读取钥匙串（-34018）。请手动输入 Wi-Fi 密码，密码仅在本次 App 运行期间保留。")
                    } else { self.passwordStatus.text = CWL("无法读取已保存的密码，请重新输入。") }
                }
                if let title = self.settingsNavigation?.topViewController?.title,
                   title == CWL("Wi-Fi 网络") || title == CWL("Wi-Fi 预设"),
                   !self.ssidField.isFirstResponder && !self.passwordField.isFirstResponder && !self.channelField.isFirstResponder {
                    self.reloadVisibleSettings()
                }
            }
        }
    }
    private func refreshNetworkSummary() {
        let name = ssidField.text ?? ""
        if needsNetworkDetails, !name.isEmpty {
            networkSummary.text = CWL("CarPlay Wi-Fi 预设：{1}", [String(describing: name)])
        } else if needsNetworkDetails {
            networkSummary.text = CWL("请在连接模式的「Wi-Fi 网络」确认当前网络。")
        } else {
            networkSummary.text = CWL("让两台设备连接同一个 Wi-Fi。")
        }
    }
    @objc private func detectNetwork() { refreshCurrentNetwork(requestPermission: true) }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus != .notDetermined, let resume = wifiDraftPermissionCompletion {
            wifiDraftPermissionCompletion = nil
            resume()
        }
        guard awaitingNetworkPermission, manager.authorizationStatus != .notDetermined else { return }
        awaitingNetworkPermission = false
        guard activeWiFiForm != nil else { return }
        refreshCurrentNetwork(requestPermission: true)
    }
    private func refreshCurrentNetwork(requestPermission: Bool) {
        guard !wifiAddSavePending, canDetectWiFiName, !running, !waitingForNetwork, !fetchingNetwork, needsNetworkDetails,
              requestPermission || (activeWiFiForm == nil && (ssidField.text ?? "").isEmpty) else { return }
        let authorization = locationManager.authorizationStatus
        if authorization == .notDetermined, requestPermission {
            awaitingNetworkPermission = true; locationManager.requestWhenInUseAuthorization(); return
        }
        guard authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            if requestPermission {
                passwordStatus.text = CWL("可以手动填写 Wi-Fi 名称，也可允许定位后自动读取。")
                reloadVisibleSettings()
            }
            return
        }
        fetchingNetwork = true
        let previousSSID = ssidField.text
        let form = activeWiFiForm
        NEHotspotNetwork.fetchCurrent { [weak self] network in
            DispatchQueue.main.async {
                guard let self else { return }; self.fetchingNetwork = false
                guard !self.wifiAddSavePending, !self.running, !self.ssidField.isFirstResponder, !self.passwordField.isFirstResponder,
                      self.ssidField.text == previousSSID, self.activeWiFiForm == form, !self.waitingForNetwork else { return }
                guard let network else {
                    if requestPermission {
                        self.passwordStatus.text = CWL("无法读取 Wi-Fi 名称，请手动填写。")
                        self.reloadVisibleSettings()
                    }
                    return
                }
                if self.ssidField.text != network.ssid {
                    self.ssidField.text = network.ssid; self.networkNameChanged(); self.loadWiFiPassword()
                }
                self.refreshNetworkSummary()
                if requestPermission { self.reloadVisibleSettings() }
            }
        }
    }
    // Explicit user action only. The system owns the consent dialog and network switch.
    private func joinConfiguredWiFi() {
        guard !running, !waitingForNetwork, !wifiJoinPending, !wifiAddSavePending, !wifiPasswordReadPending,
              UIApplication.shared.applicationState == .active,
              let form = activeWiFiForm else { return }
        let ssid = ssidField.text ?? ""
        let password = passwordField.text ?? ""
        let open = openNetworkSwitch.isOn
        guard !ssid.isEmpty, ssid.utf8.count <= 32,
              open || (8...63).contains(password.utf8.count) else {
            passwordStatus.text = CWL("请填写有效的 Wi-Fi 名称和密码。")
            reloadVisibleSettings(); return
        }
        let configuration = open ? NEHotspotConfiguration(ssid: ssid) :
            NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        configuration.joinOnce = true
        wifiJoinPending = true
        NEHotspotConfigurationManager.shared.apply(configuration) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.wifiJoinPending = false
                guard self.activeWiFiForm == form, !self.running, !self.waitingForNetwork,
                      self.ssidField.text == ssid else { return }
                if let error = error as NSError?,
                   !(error.domain == NEHotspotConfigurationErrorDomain &&
                     error.code == NEHotspotConfigurationError.alreadyAssociated.rawValue) {
                    self.passwordStatus.text = CWL("无法加入 Wi-Fi，请在系统设置中手动连接。")
                } else {
                    self.passwordStatus.text = CWL("系统已处理连接请求，请确认 Wi-Fi 后手动启动。")
                }
                self.reloadVisibleSettings()
            }
        }
    }
    @objc private func forgetWiFiPassword() {
        guard !wifiAddSavePending, !wifiPasswordReadPending else { return }
        deleteWiFiPreset(ssidField.text ?? "")
    }
    private func deleteWiFiPreset(_ ssid: String, completion: ((Bool) -> Void)? = nil) {
        guard !ssid.isEmpty, !running, !waitingForNetwork, !wifiJoinPending, !wifiAddSavePending, !wifiPasswordReadPending else { completion?(false); return }
        wifiAddSavePending = true
        reloadVisibleSettings()
        wifiAddSaveQueue.async { [weak self] in
            let result: Result<Void, Error> = Result { try WiFiCredentials.forget(ssid) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wifiAddSavePending = false
                switch result {
                case .success:
                    WiFiPresetStore.remove(ssid)
                    if self.ssidField.text == ssid {
                        if let next = WiFiPresetStore.selected() { self.applyWiFiPreset(next) }
                        else {
                            self.ssidField.text = ""; self.passwordField.text = ""; self.channelField.text = "36"
                            self.passwordLoadedForSSID = nil; self.openNetworkSwitch.isOn = false
                            self.passwordStatus.text = nil
                        }
                    }
                    self.refreshNetworkSummary()
                    self.refreshWiFiPresetMenu()
                    completion?(true)
                case .failure:
                    self.refreshWiFiPresetMenu()
                    self.alert(CWL("删除失败"), CWL("无法删除保存的密码，请重试。"))
                    completion?(false)
                }
            }
        }
    }
    private func saveSettings(_ config: ReceiverConfiguration, completion: @escaping () -> Void) {
        guard needsNetworkDetails else {
            commitStartupSettings(config, includeWiFi: false)
            completion()
            return
        }
        guard !wifiAddSavePending, !wifiPasswordReadPending else { return }
        let ticket = UUID(), scope = currentPreferenceScope
        let mode = modeControl.selectedSegmentIndex
        let target = remoteTarget
        let isOpen = openNetworkSwitch.isOn
        let ssid = config.ssid, password = config.password
        startupWiFiTicket = ticket
        wifiAddSavePending = true
        waitingForNetwork = true
        modeControl.isEnabled = false
        setEditing(false)
        refreshDerPlayPanel()
        statusLabel.text = CWL("正在保存 Wi-Fi")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.startupWiFiTicket == ticket, self.wifiAddSavePending else { return }
            self.statusLabel.text = CWL("请稍候")
        }
        wifiAddSaveQueue.async { [weak self] in
            let result: Result<Void, Error> = Result { try WiFiCredentials.save(password, for: ssid) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.wifiAddSavePending = false
                guard self.startupWiFiTicket == ticket else {
                    self.refreshWiFiPresetMenu()
                    return
                }
                self.startupWiFiTicket = nil
                self.waitingForNetwork = false
                self.modeControl.isEnabled = true
                self.setEditing(true)
                self.refreshDerPlayPanel()
                guard !self.running, UIApplication.shared.applicationState == .active,
                      self.currentPreferenceScope == scope, self.modeControl.selectedSegmentIndex == mode,
                      self.needsNetworkDetails, self.ssidField.text == ssid,
                      self.openNetworkSwitch.isOn == isOpen,
                      (isOpen ? "" : (self.passwordField.text ?? "")) == password,
                      (UInt8(self.channelField.text ?? "") ?? 36) == config.wifiChannel,
                      mode != 2 || self.remoteTarget == target,
                      mode != 1 || self.localCarPlayAddress == config.address else {
                    self.statusLabel.text = CWL("已停止")
                    return
                }
                switch result {
                case .success:
                    self.commitStartupSettings(config, includeWiFi: true)
                    completion()
                case .failure:
                    self.statusLabel.text = CWL("无法安全保存 Wi-Fi 密码，请重试。")
                    self.refreshWiFiPresetMenu()
                }
            }
        }
    }
    private func commitStartupSettings(_ config: ReceiverConfiguration, includeWiFi: Bool) {
        if includeWiFi {
            passwordStatus.text = WiFiCredentials.savedMessage(for: config.ssid)
            UserDefaults.standard.set(config.ssid, forKey: "wifiSSID")
            UserDefaults.standard.set(Int(config.wifiChannel), forKey: "wifiChannel")
            WiFiPresetStore.upsert(ssid: config.ssid, channel: config.wifiChannel, isOpen: openNetworkSwitch.isOn)
            refreshWiFiPresetMenu()
        }
        UserDefaults.standard.set(resolutionControl.selectedSegmentIndex, forKey: "displayResolutionIndex")
        saveDisplaySettings()
        UserDefaults.standard.set(pictureInPictureTiming.isOn, forKey: "pictureInPictureEnabled")
        UserDefaults.standard.set(pictureInPictureTiming.isOn ? 1 : 0, forKey: "pictureInPictureTiming")
        UserDefaults.standard.set(videoOutputSwitch.isOn, forKey: "videoOutputEnabled")
        saveHeadUnitOutput()
        if config.videoOutputPort != nil { saveBrowserPorts() }
        if modeControl.selectedSegmentIndex != 2 { UserDefaults.standard.set(config.name, forKey: "receiverName") }
    }
    @objc private func testSameDeviceTransport() {
        guard !running, !waitingForNetwork else {
            statusLabel.text = CWL("请先停止 CarPlay，再测试本机传输。")
            saveTransportProbeResult(CWL("blocked: CarPlay 正在运行"))
            return
        }
        transportProbeButton.isEnabled = false
        transportProbe.stop()
        do {
            let identifier = "CarWithin-Transport-Probe-\(UUID().uuidString)"
            try transportProbe.start(withIdentifier: identifier, transportType: 2)
            statusLabel.text = CWL("本机传输能力可用")
            log(CWL("CoreAccessories 已创建并发布 protocol-4 iAP2 endpoint"))
            saveTransportProbeResult(CWL("success: CoreAccessories 已发布 protocol-4 iAP2 endpoint"))
        } catch {
            statusLabel.text = CWL("本机传输能力不可用")
            log(CWL("CoreAccessories 传输测试失败：{1}", [String(describing: error.localizedDescription)]))
            saveTransportProbeResult("failure: \(error.localizedDescription)")
        }
        transportProbe.stop()
        transportProbeButton.isEnabled = true
    }
    private func saveTransportProbeResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let value = "\(ISO8601DateFormatter().string(from: Date()))\n\(result)\n"
        do {
            try value.write(to: documents.appendingPathComponent("transport-probe.txt"), atomically: true, encoding: .utf8)
        } catch {
            log(CWL("无法保存传输测试结果：{1}", [String(describing: error.localizedDescription)]))
        }
    }
    private func loadIdentity() {
        let importing = ProcessInfo.processInfo.arguments.contains("--import-mfi-identity")
        do {
            if importing {
                identity = try AccessoryIdentityStore.importFromDocuments()
                log(CWL("MFi 证书验证通过并已保存到本机 Keychain"))
                saveIdentityImportResult(CWL("success: MFi 身份已验证并保存到 Keychain"))
            } else if let keychainIdentity = try? AccessoryIdentityStore.load() {
                identity = keychainIdentity
                log(CWL("已从 Keychain 载入 MFi 证书，ECDSA 自检通过"))
            } else {
                identity = try AccessoryIdentityStore.loadFromBundle()
                log(CWL("已从内置资源载入 MFi 证书，ECDSA 自检通过"))
            }
            startButton.isEnabled = true
            statusLabel.text = CWL("可以开始连接")
        } catch {
            identity = nil
            statusLabel.text = CWL("需要导入 MFi 证书"); startButton.isEnabled = !derPlayIdentityImporting
            log(CWL("请通过设置中的 MFi 证书管理导入合法证书。错误代码：{1}", [String((error as NSError).code)]))
            if importing { saveIdentityImportResult("failure: \(error.localizedDescription)") }
        }
    }
    private func saveIdentityImportResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let value = "\(ISO8601DateFormatter().string(from: Date()))\n\(result)\n"
        do {
            try value.write(to: documents.appendingPathComponent("identity-import-result.txt"), atomically: true, encoding: .utf8)
        } catch {
            log(CWL("无法保存证书导入结果：{1}", [String(describing: error.localizedDescription)]))
        }
    }
    // Only explicit instrument startup with a saved, matching preset enters this path.
    private func prepareStartupWiFi() -> Bool {
        guard !startupWiFiVerified, !restartingAutomatically, canDetectWiFiName,
              UIApplication.shared.applicationState == .active,
              modeControl.selectedSegmentIndex == 1, outputMode.usesInstrumentWiFi,
              identity != nil, let preset = WiFiPresetStore.selected(),
              preset.ssid == ssidField.text, preset.isOpen == openNetworkSwitch.isOn,
              !preset.ssid.isEmpty, preset.ssid.utf8.count <= 32 else { return false }
        let password = passwordField.text ?? ""
        guard preset.isOpen || (8...63).contains(password.utf8.count) else { return false }
        let ticket = UUID()
        startupWiFiTicket = ticket
        waitingForNetwork = true
        modeControl.isEnabled = false
        setEditing(false)
        statusLabel.text = CWL("正在等待 Wi-Fi 分配 IP 地址…")
        let scope = currentPreferenceScope
        func valid() -> Bool {
            self.startupWiFiTicket == ticket && self.waitingForNetwork && !self.running &&
            UIApplication.shared.applicationState == .active && self.currentPreferenceScope == scope &&
            self.ssidField.text == preset.ssid && WiFiPresetStore.selected() == preset &&
            self.openNetworkSwitch.isOn == preset.isOpen && (self.passwordField.text ?? "") == password
        }
        func finish(_ proceed: Bool) {
            guard self.startupWiFiTicket == ticket else { return }
            self.startupWiFiTicket = nil
            self.waitingForNetwork = false
            self.modeControl.isEnabled = true
            self.setEditing(true)
            if proceed {
                self.startupWiFiVerified = true
                self.toggleReceiver()
                self.startupWiFiVerified = false
            } else {
                self.statusLabel.text = CWL("无法加入 Wi-Fi，请在系统设置中手动连接。")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            guard self?.startupWiFiTicket == ticket else { return }
            finish(false)
        }
        NEHotspotNetwork.fetchCurrent { network in
            let current = network?.ssid
            DispatchQueue.main.async {
                guard valid() else { finish(false); return }
                // Unknown SSID: preserve the legacy manual startup path; never switch blindly.
                guard let current else { finish(true); return }
                if current == preset.ssid { finish(true); return }
                let configuration = preset.isOpen ? NEHotspotConfiguration(ssid: preset.ssid) :
                    NEHotspotConfiguration(ssid: preset.ssid, passphrase: password, isWEP: false)
                configuration.joinOnce = true
                self.wifiJoinPending = true
                NEHotspotConfigurationManager.shared.apply(configuration) { error in
                    DispatchQueue.main.async {
                        self.wifiJoinPending = false
                        guard valid() else { finish(false); return }
                        if let error = error as NSError?,
                           !(error.domain == NEHotspotConfigurationErrorDomain &&
                             error.code == NEHotspotConfigurationError.alreadyAssociated.rawValue) {
                            finish(false); return
                        }
                        // System success is not proof of association. Verify SSID and IP.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            guard valid() else { finish(false); return }
                            NEHotspotNetwork.fetchCurrent { network in
                                let matched = network?.ssid == preset.ssid
                                DispatchQueue.main.async {
                                    finish(valid() && matched && self.localCarPlayAddress != nil)
                                }
                            }
                        }
                    }
                }
            }
        }
        return true
    }
    // Startup validation reports errors without changing the settings navigation stack.
    private func reportStartupValidation(_ message: String) {
        statusLabel.text = message
        let presenter: UIViewController = settingsNavigation ?? self
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil,
              !presenter.isBeingDismissed else { return }
        alert(CWL("启动"), message)
    }

    @objc private func toggleReceiver() {
        guard localCalibrationID == nil, localCalibrationResumeID == nil else { return }
        if pendingAutomaticRestart != nil {
            // The red stop control cancels, rather than starting another session.
            cancelAutomaticRestart()
            return
        }
        cancelAutomaticRestart()
        guard !derPlayIdentityImporting else { return }
        if running || waitingForNetwork { stop(); return }
        guard !wifiJoinPending else {
            statusLabel.text = CWL("请等待系统 Wi-Fi 连接请求完成。")
            return
        }
        guard !needsNetworkDetails || !wifiPasswordReadPending else {
            statusLabel.text = CWL("请稍候")
            return
        }
        guard !wifiAddSavePending else {
            statusLabel.text = CWL("请等待 Wi-Fi 预设保存完成。")
            return
        }
        if prepareStartupWiFi() { return }
        if !restartingAutomatically {
            networkRestartCount = 0
            carLifeScreen = nil
        }
        clearCarLifeProfileProjection()
        clearStartupHint()
        updateCheckTask?.cancel()
        view.endEditing(true)
        guard !needsNetworkDetails || !wifiPasswordReadPending else {
            statusLabel.text = CWL("请稍候")
            return
        }
        refreshNetworkAddresses()
        let channel = UInt8(channelField.text ?? "") ?? 36
        guard (1...196).contains(channel) else {
            reportStartupValidation(CWL("兼容信道请输入 1–196，或留空使用默认值 36。")); return
        }
        let outputPort: UInt16?
        let httpsPort: UInt16?
        if outputMode == .browser && videoOutputSwitch.isOn {
            if let error = browserPortError {
                reportStartupValidation(error)
                return
            }
            outputPort = browserPort
            httpsPort = secureBrowserPort
        } else if outputMode == .airPlay {
            guard let browserPort else {
                reportStartupValidation(CWL("HTTP 端口请输入 1–65535。"))
                return
            }
            outputPort = browserPort
            httpsPort = nil
        } else {
            outputPort = nil
            httpsPort = nil
        }
        guard !needsNetworkDetails || openNetworkSwitch.isOn || !(passwordField.text ?? "").isEmpty else {
            reportStartupValidation(CWL("请输入 Wi-Fi 密码；开放网络请选择“无密码”。")); return
        }
        let password = !needsNetworkDetails || openNetworkSwitch.isOn ? "" : (passwordField.text ?? "")
        if modeControl.selectedSegmentIndex == 2 {
            guard let identity, let target = remoteTarget else {
                statusLabel.text = CWL("请先选择 iPad 接收端，并确保两台设备位于同一 Wi-Fi。"); return
            }
            let config = ReceiverConfiguration(name: target.name, address: target.address,
                ssid: ssidField.text ?? "", password: password, port: target.port,
                wifiChannel: channel, audioEnabled: false, videoOutputPort: nil, deviceID: target.deviceID)
            do { try config.validate(requiresLocalAddress: false) } catch {
                reportStartupValidation(error.localizedDescription); return
            }
            saveSettings(config) { [self] in
            keepAlive.start()
            view.endEditing(true); running = true; modeControl.isEnabled = false; setEditing(false)
            receiverPicker.isEnabled = false; receiverBrowser.stop()
            UIApplication.shared.isIdleTimerDisabled = true
            refreshDerPlayPanel()
            log(CWL("正在请求把本机 CarPlay 投送到 {1}（{2}:{3}）", [String(describing: target.name), String(describing: target.address), String(describing: target.port)]))
            sameDevice.start(configuration: config, identity: identity, expectsLocalControl: false)
            }
            return
        }
        if modeControl.selectedSegmentIndex == 1 {
            guard let identity else { return }
            guard let address = localCarPlayAddress else { waitForLocalNetwork(); return }
            var config = ReceiverConfiguration(name: nameField.text ?? "DerPlay", address: address,
                ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: supportsCarPlayAudio(outputPort: outputPort),
                videoOutputPort: outputPort, secureVideoOutputPort: httpsPort,
                deviceID: ReceiverConfiguration.persistentDeviceID())
            if !restartingAutomatically { autoRestarts = 0; lightLevel = 0; reportedScreen = nil; primaryViewer = nil; browserGeometryResolvedForSession = false }
            browserReportSeenForSession = false
            // Resolve a missing landscape measurement before the session snapshot
            // and /info are built, never by restarting an established connection.
            if beginLocalCalibrationIfNeeded() { return }
            configureDisplay(&config)
            do { try config.validate() } catch {
                log(CWL("无法启动本机 CarPlay：{1}", [String(describing: error.localizedDescription)]))
                reportStartupValidation(error.localizedDescription); return
            }
            let measured = config.localProtocolSafeArea.map {
                CarPlayGeometryWire.Rect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
            }
            let dynamic = config.dynamicDisplayProfile != nil
            let decision = CarPlayGeometryWire.decide(config.officialGeometrySnapshot,
                width: config.width, height: config.height, dynamic: dynamic)
            sessionPreviewOperation = usesLocalPhoneGeometry ? CarPlayGeometryWire.previewOperation(
                measured: measured, width: config.width, height: config.height, decision: decision, dynamic: dynamic) : nil
            localFullCanvasActive = CarPlayGeometryWire.permitsLocalFullCanvas(measured: measured,
                width: config.width, height: config.height, decision: decision, dynamic: dynamic)
            liveDisplay = DisplayPlan(width: config.width, height: config.height, fps: config.maxFPS,
                                      codec: config.videoCodec, iconWidthMM: config.widthPhysicalMM,
                                      ratioAdjustedForMinimumSide: planDisplay(for: targetScreen).ratioAdjustedForMinimumSide)
            updateVideoAspect()
            saveSettings(config) { [self] in
            if usesLocalPhoneAutoGeometry {
                lastFullscreenGeometryEvidence = nil
                lastLocalDisplayCaptureReport = nil
                fullscreenGeometryHistory.beginSession(configuration: CarPlayGeometryWire.startupEvidence(
                    measured: measured, width: config.width, height: config.height,
                    decision: decision, dynamic: dynamic))
            }
            livePaneSnapshot = usesLocalPhoneGeometry ? config.officialGeometrySnapshot : nil
            sessionHasVehicleButton = CarPlayInfo.vehicleButtonSize(in: config) != nil
            // Activate while foregrounded, before the virtual CarPlay route is selected.
            // Waiting until willResignActive can fail to acquire an audio session on CarAudio.
            keepAlive.start()
            view.endEditing(true)
            running = true; modeControl.isEnabled = false; setEditing(false)
            refreshDerPlayPanel()
            updateVideoAspect()
            startButton.configuration?.image = UIImage(systemName: "stop.fill")
            statusLabel.text = config.browserAutoAdaptBeforeCarPlay
                ? CWL("等待接收设备打开访问地址，以识别屏幕尺寸…") : CWL("正在启动本机 CarPlay…")
            UIApplication.shared.isIdleTimerDisabled = true
            let startupID = UUID()
            localStartupID = startupID
            receiver.onBrowserDisplay = { [weak self] display, viewerID in
                guard let self, self.localStartupID == startupID else { return }
                self.browserReportedDisplay(display, viewerID: viewerID)
            }
            receiver.onBrowserGeometryFailure = { [weak self] message in
                guard let self, self.localStartupID == startupID, self.running, self.outputMode == .browser else { return }
                self.stop()
                self.statusLabel.text = message
                self.refreshDerPlayPanel()
            }
            receiver.onBrowserGeometryResolved = { [weak self] width, height, adjusted in
                guard let self, self.localStartupID == startupID, self.running,
                      self.outputMode == .browser, self.followsCarScreen else { return }
                var plan = self.liveDisplay ?? self.planDisplay(for: self.reportedScreen)
                plan.width = width; plan.height = height; plan.ratioAdjustedForMinimumSide = adjusted
                self.liveDisplay = plan
                self.browserGeometryResolvedForSession = true
                self.updateVideoAspect()
                self.reloadVisibleSettings()
                self.refreshDerPlayPanel()
            }
            receiver.onBrowserStruggling = { [weak self] peer, reason in
                guard let self, self.localStartupID == startupID, self.running, self.outputMode == .browser else { return }
                self.browserStruggling(peer: peer, reason: reason)
            }
            prepareExternalOutput(configuration: config)
            if config.carLifeEnabled && followsCarScreen {
                // No local CarPlay listener or rendering until CarLife has replied with its negotiated raster.
                liveDisplay = nil
                statusLabel.text = "正在协商 CarLife 显示分辨率…"
                refreshDerPlayPanel()
                let cap = selectedResolution()
                let area = min(cap.width * cap.height, 1920 * 1080)
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.running, self.localStartupID == startupID, self.carLifeNegotiationTimeout != nil else { return }
                    self.stop()
                    self.statusLabel.text = "未完成 CarLife 分辨率协商。请检查接收端，或手动选择固定画面比例后重试。"
                    self.log("CarLife：分辨率协商超时，未启动默认画面。")
                }
                carLifeNegotiationTimeout = timeout
                refreshDerPlayPanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 40, execute: timeout)
                receiver.prepareCarLife(configuration: config, area: area, direction: carLifeDirection,
                    profileAreas: ReceiverConfiguration.resolutions.map { min($0.width * $0.height, 1920 * 1080) },
                    profileFallbackIndex: resolutionControl.selectedSegmentIndex) { [weak self] width, height, fps, rawWidth, rawHeight, tier in
                    guard let self, self.running, self.localStartupID == startupID,
                          self.outputMode == .carLife, self.carLifeNegotiationTimeout != nil else { return }
                    self.carLifeNegotiationTimeout?.cancel(); self.carLifeNegotiationTimeout = nil
                    self.refreshDerPlayPanel()
                    var negotiated = config
                    negotiated.width = width; negotiated.height = height
                    // Preserve the original 30 FPS CarPlay source; the sink may request a lower rate.
                    negotiated.videoCodec = .h264
                    let geometry = DeviceProfilePolicy.Evidence.screenGeometry(rawWidth, rawHeight)
                    negotiated.widthPhysicalMM = DeviceProfilePolicy().iconWidthMM(
                        scope: self.currentPreferenceScope, evidence: geometry,
                        fallback: config.widthPhysicalMM, allowed: ReceiverConfiguration.iconSizes.map { $0.widthMM })
                    let savedLayout = DeviceProfilePolicy().lookup(scope: self.currentPreferenceScope, evidence: geometry)
                    negotiated.rightHandDrive = savedLayout?.rightHandDrive ?? config.rightHandDrive
                    negotiated.dockPosition = (savedLayout?.dockPosition).flatMap { DerPlayDockPosition(rawValue: $0) } ?? config.dockPosition
                    negotiated.oemIconPNG = self.customVehicleIcon ?? self.defaultVehicleIcon()
                    let label = String((self.nameField.text ?? "").prefix(12))
                    negotiated.oemIconLabel = label.isEmpty ? "DerPlay" : label
                    do { try negotiated.validate() } catch {
                        self.stop(); self.statusLabel.text = error.localizedDescription; return
                    }
                    self.carLifeScreen = CarScreen(width: width, height: height, devicePixelRatio: 1,
                        refreshHz: fps, supportsH265: false, lastUsed: Date(), profileKey: nil, iconWidthMM: nil)
                    if let screen = self.carLifeScreen { CarScreenStore.recordCarLifeNegotiation(screen) }
                    if ReceiverConfiguration.resolutions.indices.contains(tier),
                       DeviceProfilePolicy.key(scope: self.currentPreferenceScope, evidence: geometry) != nil {
                        self.lastCarLifeGeometry = geometry
                        self.carLifeProfileDefaultIndex = self.resolutionControl.selectedSegmentIndex
                        self.resolutionControl.selectedSegmentIndex = tier
                        self.carLifeProfileDefaultIconIndex = self.iconSizeControl.selectedSegmentIndex
                        self.iconSizeControl.selectedSegmentIndex = ReceiverConfiguration.iconSizes.firstIndex {
                            $0.widthMM == negotiated.widthPhysicalMM
                        } ?? self.iconSizeControl.selectedSegmentIndex
                        self.carLifeProfileDefaultDrive = self.driveControl.selectedSegmentIndex
                        self.driveControl.selectedSegmentIndex = negotiated.rightHandDrive ? 1 : 0
                        self.carLifeProfileDock = negotiated.dockPosition
                        // Remember the user's video preferences separately from the fixed CarLife wire format.
                        self.carLifeProfileDefaultFPSIndex = self.frameRateControl.selectedSegmentIndex
                        self.carLifeProfileDefaultCodecIndex = self.codecControl.selectedSegmentIndex
                        let defaultFPS = [0, 30, 60][max(0, self.frameRateControl.selectedSegmentIndex)]
                        let defaultCodec = ["auto", "h264", "h265"][max(0, self.codecControl.selectedSegmentIndex)]
                        let video = savedLayout?.videoPreference(fallbackFPS: defaultFPS, fallbackCodec: defaultCodec)
                        self.frameRateControl.selectedSegmentIndex = [0, 30, 60].firstIndex(of: video?.fps ?? defaultFPS) ?? 1
                        self.codecControl.selectedSegmentIndex = ["auto", "h264", "h265"].firstIndex(of: video?.codec ?? defaultCodec) ?? 1
                        self.saveMatchedCarLifeLayout()
                        self.applyAppearance()
                        self.log("CarLife：屏幕配置匹配 \(rawWidth)×\(rawHeight)，分辨率档位 \(tier)。")
                    }
                    self.startPreparedCarLife(configuration: negotiated, identity: identity, startupID: startupID)
                }
            } else {
                receiver.onListening = { [weak self] port in
                    guard let self, self.running, self.localStartupID == startupID else { return }
                    var live = config; live.port = port
                    if config.browserAutoAdaptBeforeCarPlay {
                        if let plan = self.liveDisplay { live.width = plan.width; live.height = plan.height }
                        self.statusLabel.text = CWL("已识别接收设备屏幕，正在启动 CarPlay…")
                    }
                    self.controlBrowser.start()
                    self.sameDevice.start(configuration: live, identity: identity)
                }
                receiver.start(configuration: config, identity: identity, preferredViewer: primaryViewer)
                if outputMode.usesInstrumentWiFi {
                    watchInstrumentStartupRecovery(expectedSSID: config.ssid, startupID: startupID)
                } else {
                    watchStartupAddress(address)
                }
            }
            }
            return
        }
        guard let identity else { return }
        let addresses = ReceiverConfiguration.localIPv4Addresses()
        if !addresses.contains(ipField.text ?? "") { ipField.text = browserAddress ?? addresses.first }
        var config = ReceiverConfiguration(name: nameField.text ?? "DerPlay", address: ipField.text ?? "",
            ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: supportsCarPlayAudio(outputPort: outputPort),
            videoOutputPort: outputPort, secureVideoOutputPort: httpsPort,
            deviceID: ReceiverConfiguration.persistentDeviceID())
        // This branch waits for a different device, rather than starting SameDeviceProbe.
        config.mayLoopBackLocally = false
        configureDisplay(&config)
        do { try config.validate(requiresWiFiCredentials: needsNetworkDetails) } catch {
            log(CWL("无法启动：{1}", [String(describing: error.localizedDescription)]))
            reportStartupValidation(error.localizedDescription)
            return
        }
        saveSettings(config) { [self] in
        sessionHasVehicleButton = CarPlayInfo.vehicleButtonSize(in: config) != nil
        keepAlive.start()
        view.endEditing(true)
        running = true; modeControl.isEnabled = false; setEditing(false); refreshDerPlayPanel()
        startButton.configuration?.image = UIImage(systemName: "stop.fill")
        UIApplication.shared.isIdleTimerDisabled = true; statusLabel.text = CWL("正在启动接收服务…")
        receiver.onListening = { [weak self] port in
            guard let self, self.running else { return }
            var live = config; live.port = port
            self.statusLabel.text = CWL("正在等待 iPhone 连接")
            if self.bluetoothSetupSwitch.isOn { self.bluetooth.start(configuration: live) }
        }
        prepareExternalOutput(configuration: config)
        receiver.start(configuration: config, identity: identity)
        }
    }
    private func startPreparedCarLife(configuration config: ReceiverConfiguration, identity: AccessoryIdentity,
                                      startupID: UUID) {
        liveDisplay = DisplayPlan(width: config.width, height: config.height, fps: config.maxFPS,
                                  codec: config.videoCodec, iconWidthMM: config.widthPhysicalMM)
        updateVideoAspect()
        refreshScreenMenu()
        log("CarLife：已协商 \(config.width)×\(config.height)，首次启动 CarPlay，保留现有连接。")
        sessionHasVehicleButton = CarPlayInfo.vehicleButtonSize(in: config) != nil
        refreshDerPlayPanel()
        statusLabel.text = CWL("正在启动本机 CarPlay…")
        receiver.onListening = { [weak self] port in
            guard let self, self.running, self.localStartupID == startupID else { return }
            var live = config; live.port = port
            self.controlBrowser.start()
            self.sameDevice.start(configuration: live, identity: identity)
        }
        receiver.start(configuration: config, identity: identity, preferredViewer: primaryViewer,
                       preservePreparedCarLife: true)
    }
    private var localCarPlayAddress: String? {
        outputMode.usesInstrumentWiFi ? ReceiverConfiguration.wifiIPv4Address() : browserAddress
    }

    private func startRuntimeNetworkRecoveryIfNeeded() {
        guard running, modeControl.selectedSegmentIndex == 1, outputMode.usesInstrumentWiFi else {
            runtimeNetworkRecovery.stop()
            return
        }
        let available = lastWiFiPathSatisfied ?? (wifiPathMonitor.currentPath.status == .satisfied)
        runtimeNetworkRecovery.start(pathSatisfied: available)
    }

    private func handleRuntimeWiFiPathChange(_ available: Bool) {
        lastWiFiPathSatisfied = available
        guard running, displayedVideo, modeControl.selectedSegmentIndex == 1,
              outputMode.usesInstrumentWiFi else { return }
        let event = runtimeNetworkRecovery.pathChanged(isSatisfied: available,
            at: ProcessInfo.processInfo.systemUptime)
        switch event {
        case .outageBegan:
            runtimeNetworkRecoveryWork?.cancel(); runtimeNetworkRecoveryWork = nil
            log(CWL("检测到仪表 Wi-Fi 网络中断，暂不重启正在运行的会话"))
        case .restoredAfterOutage:
            log(CWL("仪表 Wi-Fi 已恢复，等待连接稳定及视频流状态确认"))
            scheduleRuntimeNetworkRecoveryCheck()
        case .none:
            break
        }
    }

    private func scheduleRuntimeNetworkRecoveryCheck() {
        guard runtimeNetworkRecovery.hasPendingRecovery,
              UIApplication.shared.applicationState == .active,
              running, displayedVideo, modeControl.selectedSegmentIndex == 1,
              outputMode.usesInstrumentWiFi else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let videoAge = receiver.lastVideoArrivalUptime.map { max(0, now - $0) } ?? 0
        guard let delay = runtimeNetworkRecovery.delayUntilEligible(at: now, videoAge: videoAge),
              let startupID = localStartupID else { return }
        runtimeNetworkRecoveryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running, self.localStartupID == startupID,
                  self.runtimeNetworkRecovery.hasPendingRecovery else { return }
            guard UIApplication.shared.applicationState == .active else { return }
            let checkedAt = ProcessInfo.processInfo.systemUptime
            let currentVideoAge = self.receiver.lastVideoArrivalUptime.map { max(0, checkedAt - $0) } ?? 0
            guard self.localCarPlayAddress != nil, currentVideoAge >= 10 else {
                self.runtimeNetworkRecovery.cancelPendingRecovery()
                self.log(CWL("网络恢复后视频流已恢复或地址不可用，不执行自动重启"))
                return
            }
            guard self.networkRestartCount < 2, self.autoRestarts < 2 else {
                self.runtimeNetworkRecovery.cancelPendingRecovery()
                self.log(CWL("本次连接的自动恢复次数已达上限，保留当前会话供手动处理"))
                return
            }
            guard self.runtimeNetworkRecovery.claimRecovery(at: checkedAt, videoAge: currentVideoAge,
                hasAddress: true, appActive: true) else { return }
            self.networkRestartCount += 1
            self.log(CWL("网络已恢复但视频流仍中断，执行第 {1} 次有限自动恢复", [String(self.networkRestartCount)]))
            self.restartCarPlay(reason: CWL("仪表 Wi-Fi 恢复后视频流未恢复"), forPerformance: true)
        }
        runtimeNetworkRecoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refreshNetworkAddresses() {
        refreshBrowserAddressLabels()
    }

    private func waitForLocalNetwork() {
        waitingForNetwork = true
        modeControl.isEnabled = false
        setEditing(false)
        refreshDerPlayPanel()
        statusLabel.text = CWL("正在等待 Wi-Fi 分配 IP 地址…")
        networkStartupTask?.cancel()
        networkStartupTask = Task { [weak self] in
            var candidate: String?
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.waitingForNetwork else { return }
                let address = self.localCarPlayAddress
                if let address, address == candidate, UIApplication.shared.applicationState == .active {
                    self.waitingForNetwork = false
                    self.modeControl.isEnabled = true
                    self.setEditing(true)
                    self.restartingAutomatically = self.networkRestartCount > 0
                    self.toggleReceiver()
                    self.restartingAutomatically = false
                    return
                }
                candidate = address
            }
            guard !Task.isCancelled, let self, self.waitingForNetwork else { return }
            self.stop()
            self.statusLabel.text = CWL("未获得 Wi-Fi 地址。请连接正确的 Wi-Fi 后重试。")
        }
    }

    // Only instrument startup recovery; never restart an already displayed session.
    private func watchInstrumentStartupRecovery(expectedSSID: String, startupID: UUID) {
        networkStartupTask?.cancel()
        instrumentRecoveryProbe.start(expectedSSID: expectedSSID)
        instrumentRecoveryResult = nil
        networkStartupTask = Task { [weak self] in
            var policy = DerPlayNetworkRecoveryPolicy()
            var epoch: UUID?
            let deadline = ProcessInfo.processInfo.systemUptime + 45
            while ProcessInfo.processInfo.systemUptime < deadline {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.running, !self.displayedVideo,
                      self.localStartupID == startupID else { return }
                if epoch != self.instrumentRecoveryEpoch {
                    epoch = self.instrumentRecoveryEpoch
                    policy = DerPlayNetworkRecoveryPolicy()
                }
                self.refreshNetworkAddresses()
                let active = UIApplication.shared.applicationState == .active
                self.instrumentRecoveryProbe.setForeground(active)
                guard active else { _ = policy.sample(address: nil, active: false); continue }
                guard let address = self.localCarPlayAddress else {
                    _ = policy.sample(address: nil, active: true); continue
                }
                guard let ticket = self.instrumentRecoveryProbe.begin() else { continue }
                self.instrumentRecoveryResult = nil
                NEHotspotNetwork.fetchCurrent { [weak self] network in
                    let ssid = network?.ssid
                    DispatchQueue.main.async {
                        guard let self, self.running, !self.displayedVideo,
                              self.localStartupID == startupID,
                              UIApplication.shared.applicationState == .active else { return }
                        let result = self.instrumentRecoveryProbe.complete(ticket, ssid: ssid,
                            currentAddress: self.localCarPlayAddress)
                        if result != .ignored { self.instrumentRecoveryResult = result }
                    }
                }
                // Bound each system lookup to two seconds; late callbacks are ignored.
                for _ in 0..<20 {
                    if self.instrumentRecoveryResult != nil { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled, self.localStartupID == startupID, self.running,
                          !self.displayedVideo else { return }
                    if UIApplication.shared.applicationState != .active { break }
                }
                self.instrumentRecoveryProbe.cancel(ticket)
                guard ProcessInfo.processInfo.systemUptime < deadline,
                      epoch == self.instrumentRecoveryEpoch,
                      UIApplication.shared.applicationState == .active,
                      self.instrumentRecoveryResult == .eligible,
                      self.localCarPlayAddress == address else {
                    _ = policy.sample(address: nil, active: false); continue
                }
                guard policy.sample(address: address, active: true) == .retry,
                      self.networkRestartCount < 2 else { continue }
                self.networkRestartCount += 1
                self.log("DerPlay: instrument Wi-Fi recovered during startup")
                self.stop()
                self.restartingAutomatically = true
                self.toggleReceiver()
                self.restartingAutomatically = false
                return
            }
        }
    }

    private func watchStartupAddress(_ initialAddress: String) {
        networkStartupTask?.cancel()
        networkStartupTask = Task { [weak self] in
            var candidate: String?
            var stableSamples = 0
            var lostAddress = false
            for _ in 0..<90 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.running, !self.displayedVideo else { return }
                let address = self.localCarPlayAddress
                self.refreshNetworkAddresses()
                if address == nil { lostAddress = true }
                if address != candidate { candidate = address; stableSamples = 0 }
                stableSamples += 1
                guard let address, address != initialAddress || lostAddress, stableSamples >= 3,
                      self.networkRestartCount < 2, UIApplication.shared.applicationState == .active else { continue }
                self.networkRestartCount += 1
                self.log(CWL("启动期间 Wi-Fi 已切换或恢复，使用当前地址重新连接 CarPlay"))
                self.stop()
                self.restartingAutomatically = true
                self.toggleReceiver()
                self.restartingAutomatically = false
                return
            }
        }
    }

    private func stop() {
        localStartupID = nil
        liveCardControlReady = false
        livePaneSnapshot = nil
        restoreLivePanePlacement()
        localFullCanvasActive = false
        sessionPreviewOperation = nil
        fullscreenGeometryHistory.endSession()
        lastFullscreenGeometryEvidence = nil
        startupWiFiTicket = nil
        runtimeNetworkRecovery.stop()
        runtimeNetworkRecoveryWork?.cancel(); runtimeNetworkRecoveryWork = nil
        backgroundNetworkAddress = nil
        instrumentRecoveryProbe.stop()
        instrumentRecoveryResult = nil
        cancelAutomaticRestart()
        networkStartupTask?.cancel()
        networkStartupTask = nil
        waitingForNetwork = false
        clearStartupHint()
        airPlayReady = false
        airPlayItemObservation?.invalidate()
        airPlayItemObservation = nil
        airPlayRouteObservation?.invalidate()
        airPlayRouteObservation = nil
        airPlayTimeObservation?.invalidate()
        airPlayTimeObservation = nil
        airPlayHealthTimer?.invalidate(); airPlayHealthTimer = nil
        airPlayLastVideoAt = nil; airPlayWaitingSince = nil
        airPlaySourceWasStale = false
        airPlayLastRecoveryAt = nil
        airPlayRecoveryCount = 0
        airPlayTransportRecovery.reset()
        airPlayBufferTelemetry.reset()
        resetAirPlayProgress()
        airPlayPlayer?.pause()
        airPlayPlayer?.replaceCurrentItem(with: nil)
        airPlayPlayer?.allowsExternalPlayback = false
        airPlayPlayer = nil
        airPlayStreamID = nil; airPlayStreamURL = nil
        airPlayRetryButton.isHidden = true
        updateAirPlayStatus(CWL("等待启动 CarPlay。"))
        updateCarLifeStatus(CWL("等待启动 CarPlay。"))
        // Release touches before shutting down the session or resetting the renderer.
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        running = false
        sessionHasVehicleButton = false
        cancelScreenAdaptation()
        reportedScreen = nil; primaryViewer = nil; browserGeometryResolvedForSession = false; pendingRestartReason = nil
        browserReportSeenForSession = false
        carLifeScreen = nil; carLifeNegotiationTimeout?.cancel(); carLifeNegotiationTimeout = nil
        pipReturnCaptured = false
        pipReturnContainer = nil
        pipReturnMask = nil
        pictureInPicture.stop(); keepAlive.stop(); skippedLocalVideo = false
        hideFullscreen()
        displayedVideo = false
        videoSurface.alpha = 1
        videoSurface.reset(); inlineVideoContainer.isHidden = true
        refreshDerPlayPanel()
        receiver.onListening = nil; bluetooth.stop(); sameDevice.stop(); controlBrowser.stop(); receiver.stop()
        receiverBrowser.stop()
        modeControl.isEnabled = true
        UIApplication.shared.isIdleTimerDisabled = false; setEditing(true)
        modeChanged()
        statusLabel.text = identity == nil ? CWL("需要导入 MFi 证书") : CWL("已停止")
        log(CWL("CarPlay 接收已停止"))
    }

    private func clearStartupHint() {
        startupHintTask?.cancel()
        startupHintTask = nil
        startupHintGeneration = UUID()
        startupHint.isHidden = true
        startupHint.text = nil
    }

    private func scheduleStartupHint() {
        guard modeControl.selectedSegmentIndex == 1, startupHintTask == nil else { return }
        let generation = startupHintGeneration
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.startupHintGeneration == generation, self.running,
                  !self.displayedVideo, self.modeControl.selectedSegmentIndex == 1 else { return }
            self.log("Local startup pending: mode=\(self.outputMode.title), running=\(self.running), waitingForNetwork=\(self.waitingForNetwork), displayedVideo=\(self.displayedVideo)")
            self.startupHint.isHidden = false
            self.startupHint.text = CWL("连接较久时，可尝试在系统设置中关闭再打开 Wi-Fi。当前仍在继续连接。")
        }
        startupHintTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
    }
    @objc private func modeChanged() {
        if UIDevice.current.userInterfaceIdiom == .phone { modeControl.selectedSegmentIndex = 1 }
        if modeControl.selectedSegmentIndex != 1 { clearCarLifeProfileProjection() }
        UserDefaults.standard.set(modeControl.selectedSegmentIndex, forKey: "connectionMode")
        let local = modeControl.selectedSegmentIndex == 1
        let remote = modeControl.selectedSegmentIndex == 2
        receiverBrowser.stop(); remoteTarget = nil
        receiverPicker.isHidden = !remote
        if remote {
            receiverPicker.menu = nil; receiverPicker.isEnabled = false
            receiverPicker.setTitle(CWL("正在搜索 iPad 接收端…"), for: .normal)
            receiverBrowser.start()
        }
        let title = remote ? CWL("连接到 iPad") : local ? "CarPlay 连接中心" : CWL("CarPlay 接收屏")
        heading.attributedText = nil
        heading.text = title
        explanation.text = remote ? CWL("选择一台 iPad，把这台 iPhone 的 CarPlay 投送到它的屏幕。")
            : local ? CWL("无需外接盒子，直接在这台 iPhone 上启动并显示 CarPlay。") : CWL("接收另一台 iPhone 的导航、音乐和触控画面。")
        connectionHelp.text = remote
            ? CWL("让 iPhone 和 iPad 连接同一个 Wi-Fi。")
            : local ? CWL("先在系统设置连接 Wi-Fi，再在 DerPlay 的「Wi-Fi 网络」确认当前网络。")
            : CWL("先启动此接收屏，再从另一台 iPhone 发起连接。")
        refreshNetworkSummary()
        refreshVideoOutputSummary()
        startButton.isEnabled = !derPlayIdentityImporting
        startButton.configuration?.image = UIImage(systemName: "play.fill")
        refreshDerPlayPanel()
        statusLabel.text = identity == nil ? CWL("需要导入 MFi 证书") : remote ? CWL("请选择接收端") : CWL("准备就绪")
        refreshCurrentNetwork(requestPermission: false)
    }
    @objc private func userConnectionModeChanged() {
        modeChanged()
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
    }
    private func setEditing(_ value: Bool) {
        [nameField, ipField, ssidField, passwordField, channelField, videoOutputPortField, secureVideoOutputPortField].forEach { $0.isEnabled = value }
        openNetworkSwitch.isEnabled = value
        videoOutputSwitch.isEnabled = value && outputMode == .browser
        orientationControl.isEnabled = value
        resolutionControl.isEnabled = value
        aspectRatioControl.isEnabled = value
        frameRateControl.isEnabled = value
        codecControl.isEnabled = value
        [sizeModeControl, iconSizeControl, performanceControl].forEach { $0.isEnabled = value }
        [autoRestartSwitch, showTouchesSwitch].forEach { $0.isEnabled = value }
        browserViewAreaProbeSwitch.isEnabled = value
        driveControl.isEnabled = value
        bluetoothSetupSwitch.isEnabled = value
        transportProbeButton.isEnabled = value
        headUnitOutput.isEnabled = value
        zeehoAddressField.isEnabled = value
        zeehoSEPlusAddressField.isEnabled = value
        zeehoSEPlusAutomaticSwitch.isEnabled = value
        zeeho62AutomaticSwitch.isEnabled = value
        zeehoSEPlusFrameRateControl.isEnabled = value
        zeehoSEPlusCanvasControl.isEnabled = value
        zeehoSEPlusVideoModeControl.isEnabled = value
        cfmotoAddressField.isEnabled = value
        ninebotAddressField.isEnabled = value
        ninebot43AddressField.isEnabled = value
        tailingAddressField.isEnabled = value
        carLifeAddressField.isEnabled = value
    }
    @objc private func willResignActive() {
        finishHomeLayoutForSystemTransition()
        stopLiveCards()
        antBMS.setReservedCardInteraction(false)
        // A background/interrupted measurement may not auto-start a receiver.
        if localCalibrationID != nil { localCalibrationAttemptedSignature = nil }
        localCalibrationMayResume = false
        localCalibrationResumeID = nil
        localCalibrationPortraitRequestID = nil
        // Native glass may lose its live tint in the app-switcher snapshot.
        // Use the same single button with an explicit filled background while inactive.
        if let configuration = startButton.configuration {
            let color = (running || waitingForNetwork || carLifeNegotiationTimeout != nil || pendingAutomaticRestart != nil)
                ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen
            var snapshot = UIButton.Configuration.filled()
            snapshot.cornerStyle = configuration.cornerStyle
            snapshot.baseForegroundColor = .white
            snapshot.baseBackgroundColor = color
            snapshot.imageColorTransformer = configuration.imageColorTransformer
            snapshot.contentInsets = configuration.contentInsets
            startButton.configuration = snapshot
        }
        instrumentRecoveryEpoch = UUID()
        instrumentRecoveryProbe.setForeground(false)
        instrumentRecoveryResult = nil
        guard running else { return }
        // Normally already running; retry if foreground activation failed.
        keepAlive.start()
        if outputMode == .zeehoSEPlus {
            receiver.setLocalVideoEnabled(false)
            skippedLocalVideo = true
            pictureInPicture.stop()
            videoSurface.suspendForExternalOutput()
            log("极核仪表继续输出，手机预览已暂停；直传模式不需要手机端视频解码和编码")
            return
        }
        videoSurface.releaseAllTouches()
        pipReturnCaptured = pictureInPictureTiming.isOn && displayedVideo
        pipReturnContainer = fullscreenContainer
        pipReturnWasFullscreen = fullscreenContainer != nil
        pipReturnMask = rootFullscreenMask
        updatePictureInPicturePolicy()
        pictureInPicture.awaitAutomaticStart()
    }
    @objc private func becameActive() {
        reloadVisibleSettings()
        updateFullscreenSurfaceGeometry()
        refreshHomeButtonMaterials()
        refreshDerPlayPanel()
        view.setNeedsLayout()
        connectionControlLayer?.setNeedsLayout()
        startForegroundMaintenance()
        refreshNetworkAddresses()
        handleRuntimeWiFiPathChange(wifiPathMonitor.currentPath.status == .satisfied)
        if let previousAddress = backgroundNetworkAddress, let currentAddress = localCarPlayAddress,
           previousAddress != currentAddress, running, displayedVideo, outputMode.usesInstrumentWiFi,
           runtimeNetworkRecovery.noteAddressChanged(at: ProcessInfo.processInfo.systemUptime) == .restoredAfterOutage {
            log(CWL("后台期间 Wi-Fi 地址发生变化，等待视频流状态确认后再决定是否恢复连接"))
            scheduleRuntimeNetworkRecoveryCheck()
        }
        backgroundNetworkAddress = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.checkForUpdates(manual: false)
        }
        updatePictureInPicturePolicy()
        pictureInPicture.returnedToForeground()
        reconcilePictureInPicturePresentation()
        receiver.setLocalVideoEnabled(true)
        if running { UIApplication.shared.isIdleTimerDisabled = true }
        resumeLocalVideo()
        pictureInPicture.sourceMayBeReady()
        if running { keepAlive.start(); keepAlive.returnedToForeground() }
        if running, outputMode == .airPlay { refreshAirPlayPlaybackStatus() }
        if let reason = pendingRestartReason {
            pendingRestartReason = nil
            restartCarPlay(reason: reason, forPerformance: true)
        } else {
            scheduleScreenAdaptation()
        }
    }
    /// Commit the existing destination before AVKit takes its return geometry.
    /// UIApplication can still be inactive here; waiting for didBecomeActive
    /// would acknowledge restoration while the inline card is still stale.
    private func preparePictureInPictureReturnLayout() -> Bool {
        guard running, displayedVideo,
              let window = fullscreenController?.viewIfLoaded?.window ?? viewIfLoaded?.window,
              videoSurface.window === window else { return false }
        // Never snap a card in the middle of an OEM or orientation animation.
        guard inlineGeometryTransitionID == nil, rootCardAnimationID == nil,
              fullscreenEntryID == nil, fullscreenExitRotationID == nil,
              fullscreenController?.geometryTransitioning != true else { return false }
        if nativeCrossOrientationActive {
            guard nativeCrossOrientationReady, let controller = fullscreenController,
                  nativeCrossOrientationDestinationMatches(controller) else { return false }
        }
        if let mask = rootFullscreenMask ?? fullscreenController?.orientationMask {
            guard let scene = window.windowScene, rootOrientationMatches(mask, scene: scene) else { return false }
            if rootFullscreenMounted, !rootViewportMatches(mask) { return false }
        }
        UIView.performWithoutAnimation {
            if rootFullscreenMounted, rootFullscreenMask != nil {
                updateRootFullscreenChrome()
                inlineVideoContainer.transform = .identity
            }
            window.setNeedsLayout()
            view.setNeedsLayout()
            window.layoutIfNeeded()
            view.layoutIfNeeded()
            if fullscreenContainer == nil {
                homeVideoScroll?.layoutIfNeeded()
                inlineVideoShadow.superview?.layoutIfNeeded()
                updateInlineSurfaceGeometry()
            }
            layoutPersistentVideoCard()
            if fullscreenContainer != nil {
                videoSurface.releaseAllTouches()
                videoSurface.setPreviewClip(false)
                videoSurface.setPreviewInteractionViewport(nil)
                videoSurface.transform = .identity
            }
            updateFullscreenSurfaceGeometry(force: true)
            videoSurface.superview?.layoutIfNeeded()
            videoSurface.layoutIfNeeded()
            updateInlinePreviewShadow()
        }
        guard videoSurface.window === window, !videoSurface.bounds.isEmpty,
              !videoSurface.isHidden else { return false }
        if fullscreenContainer == nil {
            guard !inlineVideoShadow.isHidden, !inlineVideoContainer.isHidden,
                  persistentVideoHost.visibleRect(of: inlineVideoContainer) != nil else { return false }
        }
        let rect = videoSurface.convert(videoSurface.bounds, to: window)
        return rect.width.isFinite && rect.height.isFinite && rect.minX.isFinite && rect.minY.isFinite
            && !rect.isEmpty && rect.intersects(window.bounds)
    }

    private func restorePictureInPicturePresentation(completion: @escaping (Bool) -> Void) {
        // AVKit may ask before the scene is attached or its orientation has settled.
        // Keep the original live destination; do not acknowledge an inline fallback.
        let expectedContainer = pipReturnCaptured ? pipReturnContainer : fullscreenContainer
        let expectedMask = pipReturnCaptured ? pipReturnMask : rootFullscreenMask
        let expectedFullscreen = pipReturnCaptured ? pipReturnWasFullscreen : fullscreenContainer != nil
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        func attempt() {
            guard running, displayedVideo, pictureInPictureTiming.isOn,
                  (fullscreenContainer != nil) == expectedFullscreen,
                  fullscreenContainer === expectedContainer, rootFullscreenMask == expectedMask else {
                completion(false)
                return
            }
            if let mask = expectedMask, let scene = viewIfLoaded?.window?.windowScene,
               !rootOrientationMatches(mask, scene: scene) || !rootViewportMatches(mask) {
                if ProcessInfo.processInfo.systemUptime >= deadline { completion(false); return }
            } else if preparePictureInPictureReturnLayout() {
                completion(true)
                return
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { completion(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() }
        }
        attempt()
    }

    private func reconcilePictureInPicturePresentation() {
        guard running, displayedVideo else { return }
        // Use the normal layout and input gates for the currently owned view.
        // They already protect active geometry transitions and stopped sessions.
        view.setNeedsLayout()
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        updateFullscreenSurfaceGeometry()
        _ = preparePictureInPictureReturnLayout()
        if fullscreenContainer != nil { refreshFullscreenInteraction() }
        else { refreshInlineInteraction() }
        scheduleSettledPreviewReconciliation()
    }

    @objc private func pictureInPictureTimingChanged() {
        UserDefaults.standard.set(pictureInPictureTiming.isOn ? 1 : 0, forKey: "pictureInPictureTiming")
        UserDefaults.standard.set(pictureInPictureTiming.isOn, forKey: "pictureInPictureEnabled")
        pictureInPicture.cancelPendingStart()
        if !pictureInPictureTiming.isOn {
            pipReturnCaptured = false
            pipReturnContainer = nil
            pipReturnMask = nil
        }
        updatePictureInPicturePolicy()
    }

    private func updatePictureInPicturePolicy() {
        if outputMode == .zeehoSEPlus {
            pictureInPicture.setAutomatic(false)
            return
        }
        pictureInPicture.setAutomatic(running && displayedVideo && pictureInPictureTiming.isOn)
    }

    // MARK: Follow the head unit

    private func browserReportedDisplay(_ display: BrowserDisplay?, viewerID: UUID?) {
        guard running, outputMode == .browser else { return }
        reportedScreen = display.map(CarScreenStore.recordCurrent)
        primaryViewer = viewerID
        browserReportSeenForSession = display != nil && viewerID != nil
        if display == nil { browserGeometryResolvedForSession = false }
        refreshScreenMenu()
        scheduleScreenAdaptation()
    }

    private func cancelScreenAdaptation() {
        screenAdaptationID = nil
        screenAdaptation?.cancel(); screenAdaptation = nil
    }

    private func scheduleScreenAdaptation() {
        cancelScreenAdaptation()
        // R240: browser auto mode follows actual viewport reports, including ordinary windows.
        // Let the initial session deliver a frame before rebuilding it.
        if outputMode == .browser {
            guard videoOutputSwitch.isOn, followsCarScreen, displayedVideo,
                  browserReportSeenForSession, primaryViewer != nil else { return }
        }
        guard running, outputMode != .carLife, reportedScreen != nil,
              modeControl.selectedSegmentIndex == 1 else { return }
        // Refresh rate and viewport reports can arrive separately. Apply the settled plan once.
        let ticket = UUID(), session = localStartupID
        screenAdaptationID = ticket
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.screenAdaptationID == ticket,
                  self.localStartupID == session else { return }
            self.screenAdaptationID = nil
            self.screenAdaptation = nil
            self.adaptToPrimaryScreen()
        }
        screenAdaptation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func adaptToPrimaryScreen() {
        if outputMode == .carLife { return }
        if outputMode == .browser {
            guard videoOutputSwitch.isOn, followsCarScreen, displayedVideo,
                  browserReportSeenForSession, primaryViewer != nil else { return }
        }
        guard running, pendingAutomaticRestart == nil, modeControl.selectedSegmentIndex == 1,
              UIApplication.shared.applicationState == .active,
              let screen = reportedScreen, let live = liveDisplay else { return }
        let wanted = planDisplay(for: screen)
        guard !wanted.ratioUnsupported else { return }
        // Ignore differences under 4 %: rounding, or a browser bar appearing.
        func near(_ a: Int, _ b: Int) -> Bool { abs(a - b) * 25 <= max(a, b) }
        let sizeChanged = !(near(wanted.width, live.width) && near(wanted.height, live.height))
        var changes: [String] = []
        if sizeChanged { changes.append("\(live.width)×\(live.height) → \(wanted.width)×\(wanted.height)") }
        if wanted.fps != live.fps { changes.append("\(live.fps) → \(wanted.fps) FPS") }
        if wanted.codec != live.codec { changes.append("\(live.codec.displayName) → \(wanted.codec.displayName)") }
        if wanted.iconWidthMM != live.iconWidthMM { changes.append(CWL("图标大小")) }
        if outputMode == .browser {
            browserGeometryResolvedForSession = changes.isEmpty
            reloadVisibleSettings()
        }
        guard !changes.isEmpty else { return }
        restartCarPlay(reason: CWL("跟随主接收屏幕（{1}）", [String(describing: changes.joined(separator: "，"))]))
    }
    private func browserStruggling(peer: String, reason: String) {
        log(CWL("浏览器 {1} 持续卡顿（{2}）", [String(describing: peer), String(describing: reason)]))
        guard autoRestartSwitch.isOn, running, lightLevel < 2 else { return }
        lightLevel += 1
        requestRestart(reason: lightLevel == 1 ? CWL("画面卡顿，改用 30 FPS") : CWL("画面卡顿，改用 720P"))
    }
    private func requestRestart(reason: String) {
        guard autoRestarts < 2 else { log(CWL("本次连接已自动重启 2 次，不再重启：{1}", [String(describing: reason)])); return }
        // Restarting off screen would drop the background keep-alive; wait until the app is back.
        guard UIApplication.shared.applicationState == .active else {
            pendingRestartReason = reason; log(CWL("回到 DerPlay 后重启：{1}", [String(describing: reason)])); return
        }
        restartCarPlay(reason: reason, forPerformance: true)
    }
    private func cancelAutomaticRestart() {
        guard pendingAutomaticRestart != nil else { return }
        pendingAutomaticRestart = nil
        if !running, !waitingForNetwork {
            modeControl.isEnabled = true
            setEditing(true)
            statusLabel.text = CWL("已停止")
        }
        refreshDerPlayPanel()
    }
    private func restartCarPlay(reason: String, forPerformance: Bool = false) {
        guard running, modeControl.selectedSegmentIndex == 1 else { return }
        if forPerformance {
            guard autoRestarts < 2 else { return }
            autoRestarts += 1
        }
        log(CWL("自动重启 CarPlay：{1}", [String(describing: reason)]))
        let keepScreen = reportedScreen, keepViewer = primaryViewer, level = lightLevel, count = autoRestarts
        let restartAddress = localCarPlayAddress
        stop()
        let ticket = UUID(), scope = currentPreferenceScope
        pendingAutomaticRestart = ticket
        modeControl.isEnabled = false
        setEditing(false)
        statusLabel.text = CWL("正在按新的画面设置重启 CarPlay…")
        refreshDerPlayPanel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.pendingAutomaticRestart == ticket else { return }
            self.cancelAutomaticRestart()
            guard !self.running, !self.waitingForNetwork,
                  self.currentPreferenceScope == scope, self.modeControl.selectedSegmentIndex == 1,
                  let restartAddress, self.localCarPlayAddress == restartAddress,
                  UIApplication.shared.applicationState == .active,
                  !self.derPlayIdentityImporting else { return }
            self.reportedScreen = keepScreen; self.primaryViewer = keepViewer
            self.lightLevel = level; self.autoRestarts = count
            self.restartingAutomatically = true
            self.toggleReceiver()
            self.restartingAutomatically = false
        }
    }

    /// Fallback vehicle icon: 120 px, a white car on a fixed dark gray background.
    private static let carButtonIcon: Data? = {
        let size = CGSize(width: 120, height: 120)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(white: 0.27, alpha: 1).cgColor, UIColor(white: 0.17, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let symbol = UIImage(systemName: "car.side.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 58, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let symbol {
                symbol.draw(in: CGRect(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2,
                                       width: symbol.size.width, height: symbol.size.height))
            }
        }
        return image.pngData()
    }()
    /// Publish one fixed OEM image; CarPlay owns any system-side rendering.
    /// Custom PNGs and dedicated scooter artwork remain authoritative.
    private var usesScooterArtwork: Bool { modeControl.selectedSegmentIndex == 1 && outputMode.usesInstrumentWiFi }
    private var vehicleSettingsIcon: (String, UIColor) { usesScooterArtwork ? ("DerPlayVehicleScooter", UIColor(white: 0.17, alpha: 1)) : ("DerPlayVehicleCar", .systemGray) }
    private func defaultVehicleIcon() -> Data? {
        if usesScooterArtwork {
            // The settings artwork is 512 px; /info accepts square PNGs up to 192 px.
            // Use the dedicated 120 px OEM asset, with a normalized fallback of the same artwork.
            if let image = UIImage(named: "DerPlayVehicleScooterOEM") { return image.pngData() }
            if let image = UIImage(named: "DerPlayVehicleScooter") {
                let size = CGSize(width: 120, height: 120)
                let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
                format.preferredRange = .standard
                return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                    context.cgContext.setFillColor(UIColor(white: 43.0 / 255.0, alpha: 1).cgColor)
                    context.cgContext.fill(CGRect(origin: .zero, size: size))
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
            }
        }
        return UIImage(named: "DerPlayVehicleNight")?.pngData() ?? Self.carButtonIcon
    }

    private func resumeLocalVideo() {
        guard running else { return }
        videoSurface.resumeAfterBackground(skippedFrames: skippedLocalVideo)
        skippedLocalVideo = false
    }
    @objc private func foregrounded() {
        refreshNetworkAddresses()
        guard running else {
            if !waitingForNetwork { modeChanged() }
            return
        }
        // A PiP return may reach the foreground before AVKit calls restore.
        // Prepare the existing card now, without starting a second animation.
        if (pictureInPicture.isActive || pipReturnCaptured), pictureInPictureTiming.isOn {
            updateRootFullscreenAppearance()
            if let mask = rootFullscreenMask, let scene = viewIfLoaded?.window?.windowScene,
               !rootOrientationMatches(mask, scene: scene), inlineGeometryTransitionID == nil {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            }
            if let controller = fullscreenController, !nativeCrossOrientationActive || nativeCrossOrientationReady {
                recoverFullscreenSceneOrientation(controller)
            }
            _ = preparePictureInPictureReturnLayout()
        }
        scheduleNativeCrossOrientationReconciliation()
        refreshFullscreenInteraction()
        // Light/dark changes were ignored while off screen; send the current state once.
        DispatchQueue.main.async { [weak self] in self?.applyAppearance() }
    }
    @objc private func backgrounded() {
        sameDevice.endMediaEvidence()
        stopLiveCards()
        antBMS.setReservedCardInteraction(false)
        if startupWiFiTicket != nil { stop() }
        pauseForegroundMaintenance()
        receiverBrowser.stop()
        guard running else { return }
        if displayedVideo && outputMode.usesInstrumentWiFi { backgroundNetworkAddress = localCarPlayAddress }
        // willResignActive may have failed to start it (e.g. the session was busy); try once more
        // before deciding the session cannot survive in the background.
        if !keepAlive.isRunning, keepAlive.start() { log(CWL("后台保持在进入后台时重试成功")) }
        keepAlive.enteredBackground()
        if canRunInBackground {
            log(keepAlive.isActuallyPlaying ? CWL("App 已进入后台，CarPlay 继续运行") : CWL("App 已进入后台，由画中画保持运行"))
        } else if keepAlive.isRunning {
            // An interruption is not a user stop; allow the system to resume if permitted.
            log(CWL("后台音频暂不可用，iOS 可能挂起会话"))
        } else {
            log(CWL("App 已进入后台且没有画中画或后台保持，iOS 会挂起 App，已停止 CarPlay"))
            stop()
        }
    }
    @objc private func copyLog() { UIPasteboard.general.string = lines.joined(separator: "\n") }
    private func log(_ message: String) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        lines.append("\(timestamp)  \(message)"); if lines.count > 1000 { lines.removeFirst(lines.count - 1000) }
        if logView.window != nil {
            logView.text = lines.joined(separator: "\n")
            if !logView.text.isEmpty { logView.scrollRangeToVisible(NSRange(location: logView.text.utf16.count - 1, length: 1)) }
        }
        NSLog("[DerPlay] %@", message)
    }
}

// MARK: - Root transition reconciliation (pure decision; UIKit evidence supplied by caller)
private enum RootFullscreenReconciliation {
    enum Action: Equatable { case wait, settle, settleFallback }
    static func decide(current: Bool, cardAnimating: Bool, activeCoordinator: Bool,
                       targetMatches: Bool, allowMismatch: Bool) -> Action {
        guard current, !cardAnimating, !activeCoordinator else { return .wait }
        if targetMatches { return .settle }
        return allowMismatch ? .settleFallback : .wait
    }
}

// MARK: - Preview return reconciliation (pure decision; UIKit evidence supplied by caller)
private enum PreviewReturnReconciliation {
    enum Action: Equatable { case wait, finishModal, finishRotation, refresh }

    static func decide(homeVisible: Bool, activeCoordinator: Bool, ownsFullscreen: Bool,
                       exitPending: Bool, modalDetached: Bool, entryPending: Bool,
                       rendererInline: Bool, rotationPending: Bool) -> Action {
        guard homeVisible, !activeCoordinator, !entryPending else { return .wait }
        if ownsFullscreen {
            // A visible home plus a genuinely detached modal is sufficient to
            // finalize an exit whose normal completion did not arrive.
            return exitPending && modalDetached ? .finishModal : .wait
        }
        guard !exitPending, rendererInline else { return .wait }
        return rotationPending ? .finishRotation : .refresh
    }
}

// R258: UIKit owns full-screen presentation and orientation. The same live
// renderer is moved between controllers; no receiver/session restart is needed.
private final class NativeVideoFullscreenController: UIViewController {
    let orientationMask: UIInterfaceOrientationMask
    var entryWillAppear: ((UIViewControllerTransitionCoordinator?) -> Void)?
    var systemDismissalWillBegin: ((UIViewControllerTransitionCoordinator) -> Void)?
    var systemDismissalDidSettle: ((Bool) -> Void)?
    var layoutChanged: (() -> Void)?
    var geometryTransitionChanged: (() -> Void)?
    private(set) var geometryTransitioning = false
    private var geometryTransitionID: UUID?
    init(orientationMask: UIInterfaceOrientationMask) {
        self.orientationMask = orientationMask
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        modalPresentationCapturesStatusBarAppearance = true
        isModalInPresentation = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // One-shot registration prevents repeated geometry callbacks from
        // relocating the renderer again during the same presentation.
        let callback = entryWillAppear
        entryWillAppear = nil
        callback?(transitionCoordinator)
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed, let coordinator = transitionCoordinator,
              coordinator.viewController(forKey: .from) === self else { return }
        systemDismissalWillBegin?(coordinator)
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard systemDismissalDidSettle != nil else { return }
        // Defer until UIKit has updated the presentation relationship.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presentingViewController == nil,
                  self.viewIfLoaded?.window == nil, !self.isBeingDismissed, !self.isBeingPresented else { return }
            let callback = self.systemDismissalDidSettle
            // Successful cleanup consumes the hook. The home controller may
            // still need to reconcile a deferred detachment.
            self.systemDismissalDidSettle = nil
            callback?(false)
        }
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { orientationMask }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        if orientationMask == .portrait { return .portrait }
        if let current = presentingViewController?.viewIfLoaded?.window?.windowScene?.interfaceOrientation,
           current.isLandscape { return current }
        // Prefer the device's current landscape side when known, otherwise UIKit's
        // standard landscape-right starting orientation. Both sides remain supported.
        switch UIDevice.current.orientation {
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        default: return .landscapeRight
        }
    }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        layoutChanged?()
        // A cancelled UIKit dismissal restores the visible controller.
        let callback = systemDismissalDidSettle
        systemDismissalDidSettle = nil
        callback?(true)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutChanged?()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutChanged?()
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let id = UUID()
        geometryTransitionID = id
        geometryTransitioning = true
        geometryTransitionChanged?()
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.layoutChanged?()
            self?.view.layoutIfNeeded()
        }, completion: { [weak self] _ in
            self?.finishGeometryTransition(id)
        })
        if !registered { finishGeometryTransition(id) }
    }
    private func finishGeometryTransition(_ id: UUID) {
        guard geometryTransitionID == id else { return }
        geometryTransitionID = nil
        geometryTransitioning = false
        layoutChanged?()
        geometryTransitionChanged?()
    }
}


// MARK: - DerPlay dashboard
extension ReceiverViewController {
    private func configureDerPlayPreview() {
        let image = DerPlayPreviewMark(frame: .zero)
        image.translatesAutoresizingMaskIntoConstraints = false
        let iconWidth = image.widthAnchor.constraint(equalToConstant: 64)
        let iconHeight = image.heightAnchor.constraint(equalToConstant: 64)
        iconWidth.priority = .defaultHigh; iconHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([iconWidth, iconHeight])
        derPlayPreviewMessage.text = CWL("等待启动 CarPlay"); derPlayPreviewMessage.textColor = .lightGray
        derPlayPreviewMessage.textAlignment = .center; derPlayPreviewMessage.font = .preferredFont(forTextStyle: .headline)
        derPlayPreviewMessage.numberOfLines = 0
        let content = UIStackView(arrangedSubviews: [image, derPlayPreviewMessage])
        content.axis = .vertical; content.alignment = .center; content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false

        derPlayPreviewPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        derPlayPreviewPlaceholder.backgroundColor = .black
        derPlayPreviewPlaceholder.layer.cornerRadius = Self.homePreviewCornerRadius
        derPlayPreviewPlaceholder.layer.cornerCurve = .continuous
        derPlayPreviewPlaceholder.clipsToBounds = true
        derPlayPreviewPlaceholder.addSubview(content)
        inlineVideoShadow.addSubview(derPlayPreviewPlaceholder)
        NSLayoutConstraint.activate([
            derPlayPreviewPlaceholder.leadingAnchor.constraint(equalTo: inlineVideoShadow.leadingAnchor),
            derPlayPreviewPlaceholder.trailingAnchor.constraint(equalTo: inlineVideoShadow.trailingAnchor),
            derPlayPreviewPlaceholder.topAnchor.constraint(equalTo: inlineVideoShadow.topAnchor),
            derPlayPreviewPlaceholder.bottomAnchor.constraint(equalTo: inlineVideoShadow.bottomAnchor),
            content.centerXAnchor.constraint(equalTo: derPlayPreviewPlaceholder.centerXAnchor),
            content.centerYAnchor.constraint(equalTo: derPlayPreviewPlaceholder.centerYAnchor),
            content.widthAnchor.constraint(lessThanOrEqualTo: derPlayPreviewPlaceholder.widthAnchor, constant: -24),
            content.heightAnchor.constraint(lessThanOrEqualTo: derPlayPreviewPlaceholder.heightAnchor)
        ])
        refreshDerPlayPanel()
    }

    private func copyBrowserAccessAddress(_ address: String) {
        // Keep the existing clipboard format (host:port); feedback is presentation only.
        guard glassDashboardState.browserCopyAddress == address else { return }
        UIPasteboard.general.string = address
        DerPlayHaptics.lightImpact()
        if !homeLayoutTransactionActive { view.layoutIfNeeded() }
        glassDashboardState.browserAddressCopied = true
        scheduleHomeDashboardLayout()
        UIAccessibility.post(notification: .announcement, argument: CWL("访问地址已复制"))
        let generation = UUID()
        browserCopyFeedbackGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.browserCopyFeedbackGeneration == generation else { return }
            if !self.homeLayoutTransactionActive { self.view.layoutIfNeeded() }
            self.glassDashboardState.browserAddressCopied = false
            self.scheduleHomeDashboardLayout()
        }
    }

    private func makeDerPlayConnectionPanel() -> UIHostingController<DerPlayGlassDashboard> {
        let host = HomeDashboardHostingController(rootView: DerPlayGlassDashboard(state: glassDashboardState,
            settings: { [weak self] in self?.revealSettings() },
            connection: { [weak self] in self?.revealSettings(output: true) },
            importCertificate: { [weak self] in self?.revealSettings(certificate: true) },
            copyBrowserAddress: { [weak self] address in self?.copyBrowserAccessAddress(address) },
            airPlayPicker: airPlayRoutePicker))
        addChild(host)
        host.view.backgroundColor = .clear
        host.sizingOptions = [.intrinsicContentSize]
        host.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.view.setContentCompressionResistancePriority(.required, for: .vertical)
        host.view.setContentHuggingPriority(.required, for: .vertical)
        host.onSizeChanged = { [weak self] in
            guard let self else { return }
            self.scheduleHomePreviewSpaceRecheck()
            if !self.homeLayoutTransactionActive { self.scheduleHomeDashboardLayout() }
        }
        return host
    }

    @objc private func dashboardStatusChanged(_ notification: Notification) {
        guard !dashboardStatusRefreshPending else { return }
        dashboardStatusRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dashboardStatusRefreshPending = false
            self.refreshDashboardStatus()
        }
    }

    private func refreshDashboardStatus() {
        guard isViewLoaded, frozenHomeViewportConstraints.isEmpty else { return }
        var labels = [statusLabel, startupHint]
        if running || waitingForNetwork || carLifeNegotiationTimeout != nil {
            switch outputMode {
            case .browser: if videoOutputSwitch.isOn { labels.append(browserViewersLabel) }
            case .carLife: labels.append(carLifeStatus)
            case .airPlay: labels.append(airPlayStatus)
            case .ninebot, .ninebotSeven, .ninebot43: labels.append(ninebotStatus)
            case .zeeho, .zeehoSEPlus, .zeehoAE2: labels.append(zeehoStatus)
            case .cfmoto5, .cfmoto62: labels.append(cfmotoStatus)
            case .tailing: labels.append(tailingStatus)
            }
        }
        var lines: [String] = []
        for label in labels {
            guard label !== startupHint || !label.isHidden else { continue }
            guard let text = label.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  !lines.contains(text), text != CWL("已停止"), text != CWL("准备就绪"), text != CWL("可以开始连接") else { continue }
            lines.append(text)
        }
        let needsCertificate = identity == nil && !derPlayIdentityImporting && !running && !waitingForNetwork
        let certificatePrompt = CWL("需要导入 MFi 证书")
        // Network/status messages must not hide the only direct certificate import entry.
        if needsCertificate && !lines.contains(certificatePrompt) { lines.append(certificatePrompt) }
        if !needsCertificate { lines.removeAll { $0 == certificatePrompt } }
        // Publish the entire status region once, so the glass shape, divider,
        // text and auxiliary controls never observe inconsistent intermediate states.
        var content = glassDashboardState.content
        content.needsCertificate = needsCertificate
        content.statusLines = lines
        let browserGeometryPreflightNeedsAddress = outputMode == .browser
            && videoOutputSwitch.isOn
            && running
            && !displayedVideo
            && modeControl.selectedSegmentIndex == 1
            && followsCarScreen
        let canCopyBrowserAddress = (outputMode == .browser
            && videoOutputSwitch.isOn
            && running
            && displayedVideo
            && statusLabel.text == CWL("CarPlay窗口已开启")) || browserGeometryPreflightNeedsAddress
        let browserCopyAddress: String? = canCopyBrowserAddress
            ? browserAddress.flatMap { address in browserPort.map { "\(address):\($0)" } }
            : nil
        if glassDashboardState.browserCopyAddress != browserCopyAddress {
            browserCopyFeedbackGeneration = UUID()
            content.browserAddressCopied = false
            content.browserCopyAddress = browserCopyAddress
        }
        let browserCopyLabel = browserCopyAddress.map {
            CWL("访问地址：{1}", ["http://\($0)"])
        }
        content.browserCopyAddressLabel = browserCopyLabel
        let showAirPlay = outputMode == .airPlay && !isLocalCarPlayOnly
        content.showsAirPlayPicker = showAirPlay
        let ready = showAirPlay && running && airPlayReady
        content.airPlayPickerReady = ready
        if glassDashboardState.content != content {
            performHomeLayoutMutation(animated: homeDashboardCanAnimateContent) { [weak self] in
                guard let self else { return }
                // UIKit animates the hosting view's position; SwiftUI owns the
                // internal material/rows, whose natural height must interpolate
                // in its own explicit transaction rather than snap to the model.
                let animateRows = self.homeDashboardCanAnimateContent
                    && self.glassDashboardState.content.layoutDiffers(from: content)
                var rowTransaction = Transaction(animation: animateRows ? .easeInOut(duration: 0.38) : nil)
                rowTransaction.disablesAnimations = !animateRows
                withTransaction(rowTransaction) {
                    self.glassDashboardState.content = content
                }
                self.homeDashboardHost?.view.invalidateIntrinsicContentSize()
                self.homeDashboardHost?.view.setNeedsLayout()
                self.homeDashboardHost?.view.layoutIfNeeded()
                self.updateVideoAspect()
            }
        }
        scheduleHomeDashboardLayout()
    }

    private func refreshDerPlayPanel() {
        guard isViewLoaded else { return }
        derPlayPreviewPlaceholder.isHidden = displayedVideo
        inlineVideoContainer.isHidden = !displayedVideo
        inlineVideoShadow.isHidden = false
        let active = running || waitingForNetwork || carLifeNegotiationTimeout != nil || pendingAutomaticRestart != nil
        let playbackState = [running, waitingForNetwork, carLifeNegotiationTimeout != nil, pendingAutomaticRestart != nil]
        if lastSettingsPlaybackState != playbackState {
            lastSettingsPlaybackState = playbackState
            scheduleSettingsPlaybackRefresh()
        }
        startButton.tintColor = active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen
        startButton.configuration?.baseBackgroundColor = active ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen
        connectionControlLayer?.active = active
        startButton.isEnabled = active || !derPlayIdentityImporting
        startButton.configuration?.image = UIImage(systemName: active ? "stop.fill" : "play.fill")
        let localOnly = outputMode == .browser && !videoOutputSwitch.isOn
        let modeTitle = localOnly ? "本机 CarPlay" : (outputMode == .carLife ? "百度 CarLife" : outputMode.title)
        dashboardStatusChanged(Notification(name: Notification.Name("DerPlayDashboardRefresh")))
        if glassDashboardState.mode != modeTitle {
            performHomeLayoutMutation(animated: homeDashboardCanAnimateContent) { [weak self] in
                guard let self else { return }
                var transaction = Transaction(animation: self.homeDashboardCanAnimateContent ? .easeInOut(duration: 0.38) : nil)
                transaction.disablesAnimations = !self.homeDashboardCanAnimateContent
                withTransaction(transaction) { self.glassDashboardState.mode = modeTitle }
                self.homeDashboardHost?.view.invalidateIntrinsicContentSize()
            }
        }
        scheduleHomeDashboardLayout()
        let locked = running || waitingForNetwork || pendingAutomaticRestart != nil
        if glassDashboardState.locked != locked { glassDashboardState.locked = locked }
        derPlayPreviewMessage.text = carLifeNegotiationTimeout != nil ? CWL("正在协商 CarLife 显示分辨率…") : (pendingAutomaticRestart != nil ? CWL("正在按新的画面设置重启 CarPlay…") : (running || waitingForNetwork ? CWL("正在启动 CarPlay…") : CWL("等待启动 CarPlay")))
    }

    // The native selection page reuses the existing output selection/save callbacks.
    private func interconnectRows() -> [SettingsRow] {
        let locked = running || waitingForNetwork || pendingAutomaticRestart != nil
        func row(_ title: String, mode: HeadUnitOutput, enabled: Bool = true) -> SettingsRow {
            let selected = outputMode == mode && (mode != .browser || enabled == videoOutputSwitch.isOn)
            let icon: (String, UIColor)
            switch mode {
            case .browser: icon = enabled ? ("globe", .systemBlue) : ("iphone", UIColor(red: 1, green: 149.0 / 255.0, blue: 0, alpha: 1))
            case .carLife: icon = ("DerPlayBrandCarLife", .systemBlue)
            case .airPlay: icon = ("airplay.video", .systemPurple)
            case .ninebot, .ninebotSeven, .ninebot43: icon = ("DerPlayBrandNinebot", .systemBlue)
            case .tailing: icon = ("DerPlayBrandTailing", .systemRed)
            case .zeeho, .zeehoSEPlus, .zeehoAE2: icon = ("DerPlayBrandZeeho", .systemOrange)
            case .cfmoto5, .cfmoto62: icon = ("DerPlayBrandCfmoto", .systemPurple)
            }
            if locked || wifiAddSavePending {
                if locked {
                    return SettingsRow.action(title, icon: icon, detail: { selected ? "当前使用" : "停止后可选" }) {}
                        .enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
                }
                return .info(title, selected ? "当前使用" : "停止后可选", icon: icon)
            }
            var item = SettingsRow.action(title, icon: icon) { [weak self] in
                guard let self, !self.running, !self.waitingForNetwork, self.pendingAutomaticRestart == nil, !self.wifiAddSavePending,
                      let navigation = self.settingsNavigation, navigation.transitionCoordinator == nil,
                      navigation.viewControllers.count > 1 else { return }
                self.headUnitOutput.selectedSegmentIndex = mode.menuIndex
                if mode == .browser { self.videoOutputSwitch.isOn = enabled }
                self.headUnitOutputChanged()
                if mode == .browser { self.videoOutputToggled() }
                navigation.popViewController(animated: true)
            }
            item.checked = { selected }
            return item
        }
        let planned = DerPlayUpstreamBridge.extensionMenuItems().compactMap { $0 as? UIAction }
        func plannedRow(_ id: String, icon: String) -> SettingsRow? {
            planned.first { $0.identifier.rawValue == id }.map {
                .info($0.title.replacingOccurrences(of: "（开发中）", with: ""), "尚未开放", icon: (icon, .systemBlue))
            }
        }
        var items = [row("本机 CarPlay", mode: .browser, enabled: false),
                     row(HeadUnitOutput.browser.title, mode: .browser),
                     row(HeadUnitOutput.airPlay.title, mode: .airPlay)]
        if let carlink = plannedRow("derplay.iccoa.direct", icon: "DerPlayBrandCarlink") { items.append(carlink) }
        items.append(row("百度 CarLife", mode: .carLife))
        if let easy = plannedRow("derplay.easyconnection", icon: "DerPlayBrandEasyConnection") { items.append(easy) }
        items.append(contentsOf: HeadUnitOutput.menuOrder.filter { $0 != .browser && $0 != .airPlay && $0 != .carLife }.map { row($0.title, mode: $0) })
        return items
    }

    // Restore the original native settings list in the existing navigation stack.
    private func interconnectPage() -> SettingsPageController {
        page(CWL("互联模式")) { [unowned self] in
            [SettingsSection(self.interconnectRows())]
        }
    }

}

// MARK: - Settings pages

extension ReceiverViewController {
    /// Initial values and change handlers for every setting control. The controls live on the
    /// settings pages; the rest of this controller reads them directly.
    fileprivate func configureSettingsControls() {
        let defaults = UserDefaults.standard
        DerPlayProtocolPreferences(defaults: defaults).recoverPendingTransition()
        if !defaults.bool(forKey: "didApplyLeftHandDefaultV2") {
            defaults.set(false, forKey: "rightHandDrive"); defaults.set(true, forKey: "didApplyLeftHandDefaultV2")
        }
        if !defaults.bool(forKey: "didApplyBrowserDefaultV3") {
            if defaults.object(forKey: "videoOutputEnabled") == nil {
                defaults.set(true, forKey: "videoOutputEnabled")
            }
            defaults.set(true, forKey: "didApplyBrowserDefaultV3")
        }
        let savedOutput = defaults.object(forKey: "headUnitOutputV2") as? Int
        let previousOutput = defaults.object(forKey: "headUnitOutput") as? Int
        let legacyOutput: HeadUnitOutput = defaults.bool(forKey: "carLifeEnabled") ? .carLife : .browser
        let migratedOutput = previousOutput.map { $0 == 1 ? HeadUnitOutput.carLife : .browser } ?? legacyOutput
        headUnitOutput.selectedSegmentIndex = (savedOutput.flatMap(HeadUnitOutput.init(rawValue:)) ?? migratedOutput).menuIndex
        videoOutputSwitch.isOn = defaults.object(forKey: "videoOutputEnabled") as? Bool ?? true
        let videoFallbacks = DerPlayProtocolPreferences.videoFallbacks(scope: currentPreferenceScope, otherResolutionIndex: ReceiverConfiguration.defaultResolutionIndex)
        driveControl.selectedSegmentIndex = defaults.bool(forKey: "rightHandDrive") ? 1 : 0
        driveControl.addTarget(self, action: #selector(driveChanged), for: .valueChanged)
        orientationControl.selectedSegmentIndex = defaults.bool(forKey: "portraitDisplay") ? 1 : 0
        orientationControl.addTarget(self, action: #selector(orientationChanged), for: .valueChanged)
        resolutionControl.selectedSegmentIndex = min(ReceiverConfiguration.resolutions.count - 1, max(0,
            defaults.object(forKey: "displayResolutionIndex") as? Int ?? videoFallbacks.resolutionIndex))
        aspectRatioControl.replaceItems([CWL("预设比例")] + availableAspectRatios.map(\.title), preservingSelection: false)
        aspectRatioControl.selectedSegmentIndex = availableAspectRatios.firstIndex {
            $0.title == defaults.string(forKey: "displayAspectRatio")
        }.map { $0 + 1 } ?? 0
        sizeModeControl.selectedSegmentIndex = defaults.object(forKey: "displaySizeMode") as? Int ?? 0
        frameRateControl.selectedSegmentIndex = [0: 0, 30: 1, 60: 2][defaults.object(forKey: "displayMaxFPS") as? Int ?? videoFallbacks.fps] ?? 2
        codecControl.selectedSegmentIndex = ["auto": 0, "h264": 1, "h265": 2][defaults.string(forKey: "videoCodec") ?? videoFallbacks.codec] ?? 1
        let savedWidth = defaults.object(forKey: "widthPhysicalMM") as? Int ?? CarPlayInfo.defaultWidthPhysicalMM
        iconSizeControl.selectedSegmentIndex = ReceiverConfiguration.iconSizes.firstIndex { $0.widthMM == savedWidth } ?? 1
        performanceControl.selectedSegmentIndex = BrowserPerformance.allCases.firstIndex(of:
            BrowserPerformance(rawValue: defaults.string(forKey: "browserPerformance") ?? "") ?? .auto) ?? 0
        autoRestartSwitch.isOn = defaults.object(forKey: "autoRestart") as? Bool ?? false
        showTouchesSwitch.isOn = defaults.bool(forKey: "showTouches")
        let displayControls: [UIControl] = [resolutionControl, aspectRatioControl, sizeModeControl, frameRateControl, codecControl, iconSizeControl,
                                            performanceControl, autoRestartSwitch, showTouchesSwitch]
        displayControls.forEach { $0.addTarget(self, action: #selector(displaySettingChanged), for: .valueChanged) }
        resolutionControl.addTarget(self, action: #selector(rememberCarLifeResolution), for: .valueChanged)
        iconSizeControl.addTarget(self, action: #selector(rememberCarLifeResolution), for: .valueChanged)
        passwordField.isSecureTextEntry = true
        httpsMode.selectedSegmentIndex = HTTPSConfiguration.mode.rawValue
        httpsMode.addTarget(self, action: #selector(httpsModeChanged), for: .valueChanged)
        httpsDomainField.text = HTTPSConfiguration.domain
        httpsDomainField.keyboardType = .URL
        httpsTokenField.isSecureTextEntry = true
        httpsStatus.text = CWL("修改地址或证书后，重新启动 CarPlay 生效。")
        httpsTokenField.text = (try? HTTPSConfiguration.secret("duckToken")).flatMap { String(data: $0, encoding: .utf8) }
        httpsDomainField.addTarget(self, action: #selector(saveHTTPSFields), for: .editingDidEnd)
        httpsTokenField.addTarget(self, action: #selector(saveHTTPSFields), for: .editingDidEnd)
        passwordField.textContentType = .password
        ipField.keyboardType = .decimalPad
        let legacyPiPEnabled = defaults.object(forKey: "pictureInPictureEnabled") as? Bool ?? true
        let savedPiPTiming = defaults.object(forKey: "pictureInPictureTiming") as? Int ?? (legacyPiPEnabled ? 1 : 0)
        pictureInPictureTiming.isOn = savedPiPTiming != 0
        defaults.set(pictureInPictureTiming.isOn ? 1 : 0, forKey: "pictureInPictureTiming")
        defaults.set(pictureInPictureTiming.isOn, forKey: "pictureInPictureEnabled")
        pictureInPictureTiming.addTarget(self, action: #selector(pictureInPictureTimingChanged), for: .valueChanged)
        defaults.set(true, forKey: "backgroundKeepAlive")
        headUnitOutput.addTarget(self, action: #selector(headUnitOutputChanged), for: .valueChanged)
        for (field, key) in [(zeehoAddressField, "zeehoAddress"), (zeehoSEPlusAddressField, "zeehoSEPlusAddress")] {
            field.text = defaults.string(forKey: key) ?? "192.168.0.1"
            field.keyboardType = .decimalPad
            field.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        }
        zeehoSEPlusAutomaticSwitch.isOn = defaults.object(forKey: "zeehoSEPlusAutomaticAddress") as? Bool ?? true
        zeehoSEPlusAutomaticSwitch.addTarget(self, action: #selector(zeehoAutomaticAddressChanged), for: .valueChanged)
        zeeho62AutomaticSwitch.isOn = defaults.object(forKey: "zeeho62AutomaticAddress") as? Bool ?? true
        zeeho62AutomaticSwitch.addTarget(self, action: #selector(zeehoAutomaticAddressChanged), for: .valueChanged)
        let savedZeehoFrameRate = ZeehoFrameRate(rawValue: defaults.integer(forKey: "zeehoSEPlusFrameRate")) ?? .fps30
        zeehoSEPlusFrameRateControl.selectedSegmentIndex = ZeehoFrameRate.allCases.firstIndex(of: savedZeehoFrameRate) ?? 1
        zeehoSEPlusFrameRateControl.addTarget(self, action: #selector(zeehoFrameRateChanged), for: .valueChanged)
        zeehoSEPlusCanvasControl.selectedSegmentIndex = (ZeehoCanvas(rawValue: defaults.integer(forKey: "zeehoSEPlusCanvas")) ?? .wide).rawValue
        zeehoSEPlusCanvasControl.addTarget(self, action: #selector(zeehoVideoSettingsChanged), for: .valueChanged)
        zeehoSEPlusVideoModeControl.selectedSegmentIndex = (ZeehoVideoMode(rawValue: defaults.integer(forKey: "zeehoSEPlusVideoMode")) ?? .transcode).rawValue
        zeehoSEPlusVideoModeControl.addTarget(self, action: #selector(zeehoVideoSettingsChanged), for: .valueChanged)
        cfmotoAddressField.text = defaults.string(forKey: "cfmotoAddress") ?? "192.168.0.1"
        cfmotoAddressField.keyboardType = .decimalPad
        cfmotoAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        ninebotAddressField.text = defaults.string(forKey: "ninebotAddress") ?? "192.168.1.1"
        ninebotAddressField.keyboardType = .decimalPad
        ninebotAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        ninebot43AddressField.text = defaults.string(forKey: "ninebot43Address") ?? "192.168.169.1"
        ninebot43AddressField.keyboardType = .decimalPad
        ninebot43AddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        tailingAddressField.text = defaults.string(forKey: "tailingAddress") ?? "192.168.1.1"
        tailingAddressField.keyboardType = .decimalPad
        tailingAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        carLifeAddressField.text = defaults.string(forKey: "carLifeAddress")
        carLifeAddressField.keyboardType = .decimalPad
        carLifeAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd)
        updateCarLifeStatus(CWL("等待启动 CarPlay。"))
        updateAirPlayStatus(CWL("等待启动 CarPlay。"))
        preferenceScope = currentPreferenceScope
        videoOutputSwitch.addTarget(self, action: #selector(videoOutputToggled), for: .valueChanged)
        videoOutputPortField.text = String(defaults.object(forKey: "videoOutputPort") as? Int ?? 9888)
        secureVideoOutputPortField.text = (defaults.object(forKey: "secureVideoOutputPort") as? Int).map { String($0) }
        for (field, label) in [(videoOutputPortField, CWL("HTTP 端口")), (secureVideoOutputPortField, CWL("HTTPS 端口"))] {
            field.keyboardType = .numberPad
            field.accessibilityLabel = label
            field.addTarget(self, action: #selector(videoOutputSettingChanged), for: .editingChanged)
            field.addTarget(self, action: #selector(saveBrowserPorts), for: .editingDidEnd)
        }
        nameField.addTarget(self, action: #selector(receiverNameChanged), for: .editingDidEnd)
        channelField.keyboardType = .numberPad
        [nameField, ipField, ssidField, passwordField, channelField, carLifeAddressField, tailingAddressField, ninebotAddressField, ninebot43AddressField, zeehoAddressField, zeehoSEPlusAddressField, cfmotoAddressField, videoOutputPortField, secureVideoOutputPortField, httpsDomainField, httpsTokenField].forEach {
            $0.returnKeyType = .done
            $0.addTarget($0, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        }
    }

    @objc private func saveHeadUnitOutput() {
        UserDefaults.standard.set(outputMode.rawValue, forKey: "headUnitOutputV2")
        UserDefaults.standard.set(carLifeAddressField.text ?? "", forKey: "carLifeAddress")
        UserDefaults.standard.set(zeehoAddressField.text ?? "", forKey: "zeehoAddress")
        UserDefaults.standard.set(zeehoSEPlusAddressField.text ?? "", forKey: "zeehoSEPlusAddress")
        UserDefaults.standard.set(cfmotoAddressField.text ?? "", forKey: "cfmotoAddress")
        UserDefaults.standard.set(ninebotAddressField.text ?? "", forKey: "ninebotAddress")
        UserDefaults.standard.set(ninebot43AddressField.text ?? "", forKey: "ninebot43Address")
        UserDefaults.standard.set(tailingAddressField.text ?? "", forKey: "tailingAddress")
        refreshVideoOutputSummary()
    }
    @objc private func zeehoFrameRateChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(selectedZeehoFrameRate.rawValue, forKey: "zeehoSEPlusFrameRate")
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    @objc private func zeehoVideoSettingsChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(selectedZeehoCanvas.rawValue, forKey: "zeehoSEPlusCanvas")
        UserDefaults.standard.set(zeehoSEPlusVideoModeControl.selectedSegmentIndex, forKey: "zeehoSEPlusVideoMode")
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    @objc private func zeehoAutomaticAddressChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(zeehoSEPlusAutomaticSwitch.isOn, forKey: "zeehoSEPlusAutomaticAddress")
        UserDefaults.standard.set(zeeho62AutomaticSwitch.isOn, forKey: "zeeho62AutomaticAddress")
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    private func restoreProtocolPreferences() {
        cancelAutomaticRestart()
        let next = currentPreferenceScope
        guard let previous = preferenceScope, previous != next else {
            preferenceScope = next
            return
        }
        clearCarLifeProfileProjection()
        let defaults = UserDefaults.standard
        DerPlayProtocolPreferences(defaults: defaults).transition(from: previous, to: next)
        preferenceScope = next
        let videoFallbacks = DerPlayProtocolPreferences.videoFallbacks(scope: next, otherResolutionIndex: ReceiverConfiguration.defaultResolutionIndex)
        // Reload shared instrument controls before saveHeadUnitOutput projects them.
        ninebotAddressField.text = defaults.string(forKey: "ninebotAddress") ?? "192.168.1.1"
        zeehoAddressField.text = defaults.string(forKey: "zeehoAddress") ?? "192.168.0.1"
        zeeho62AutomaticSwitch.isOn = defaults.object(forKey: "zeeho62AutomaticAddress") as? Bool ?? true
        cfmotoAddressField.text = defaults.string(forKey: "cfmotoAddress") ?? "192.168.0.1"
        driveControl.selectedSegmentIndex = defaults.bool(forKey: "rightHandDrive") ? 1 : 0
        orientationControl.selectedSegmentIndex = defaults.bool(forKey: "portraitDisplay") ? 1 : 0
        resolutionControl.selectedSegmentIndex = min(ReceiverConfiguration.resolutions.count - 1, max(0,
            defaults.object(forKey: "displayResolutionIndex") as? Int ?? videoFallbacks.resolutionIndex))
        aspectRatioControl.replaceItems([CWL("预设比例")] + availableAspectRatios.map(\.title), preservingSelection: false)
        aspectRatioControl.selectedSegmentIndex = availableAspectRatios.firstIndex {
            $0.title == defaults.string(forKey: "displayAspectRatio")
        }.map { $0 + 1 } ?? 0
        sizeModeControl.selectedSegmentIndex = defaults.object(forKey: "displaySizeMode") as? Int ?? 0
        frameRateControl.selectedSegmentIndex = [0: 0, 30: 1, 60: 2][defaults.object(forKey: "displayMaxFPS") as? Int ?? videoFallbacks.fps] ?? 2
        codecControl.selectedSegmentIndex = ["auto": 0, "h264": 1, "h265": 2][defaults.string(forKey: "videoCodec") ?? videoFallbacks.codec] ?? 1
        let savedWidth = defaults.object(forKey: "widthPhysicalMM") as? Int ?? CarPlayInfo.defaultWidthPhysicalMM
        iconSizeControl.selectedSegmentIndex = ReceiverConfiguration.iconSizes.firstIndex { $0.widthMM == savedWidth } ?? 1
        videoOutputPortField.text = String(defaults.object(forKey: "videoOutputPort") as? Int ?? 9888)
        secureVideoOutputPortField.text = (defaults.object(forKey: "secureVideoOutputPort") as? Int).map { String($0) }
        applyAppearance()
    }

    @objc private func headUnitOutputChanged() {
        guard !running, !waitingForNetwork else { return }
        restoreProtocolPreferences()
        saveHeadUnitOutput()
        refreshVideoOutputSummary()
        invalidateHomePreviewForUserGeometryChange()
        updateVideoAspect()
        reloadVisibleSettings()
    }
    @objc private func receiverNameChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(nameField.text ?? "DerPlay", forKey: "receiverName")
    }

    /// Shows settings and, when needed, takes the user to the relevant connection settings.
    func revealSettings(wifi: Bool = false, output: Bool = false, certificate: Bool = false) {
        cancelAutomaticRestart()
        view.endEditing(true)
        if let navigation = settingsNavigation {
            if wifi, activeWiFiForm == nil {
                navigation.popToRootViewController(animated: false)
                navigation.pushViewController(wifiPage(), animated: true)
            }
            return
        }
        guard presentedViewController == nil else { return }
        if output {
            if prepareConnectionLayer() { connectionControlLayer?.setExpanded(true) }
            return
        }
        let navigation = DerPlayGlassNavigationController(rootViewController: rootSettingsPage())
        navigation.onClose = { [weak self] in self?.closeGlassSettings() }
        navigation.modalPresentationStyle = .pageSheet
        navigation.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        if let sheet = navigation.sheetPresentationController {
            // The settings stack stays on the home screen, including deeper pages.
            sheet.detents = [.custom(identifier: .init("derplay-floating")) { [weak navigation] context in
                navigation?.resolvedHeight(maximum: context.maximumDetentValue) ?? context.maximumDetentValue * 0.86
            }]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 34
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        navigation.presentationController?.delegate = self
        if certificate { navigation.pushViewController(derPlayIdentityPage(), animated: false) }
        else if wifi { navigation.pushViewController(wifiPage(), animated: false) }
        settingsNavigation = navigation
        // L3 naturally occludes the persistent L2 button.
        present(navigation, animated: true)
    }

    private func prepareConnectionLayer() -> Bool {
        guard settingsNavigation == nil, presentedViewController == nil, let layer = connectionControlLayer else { return false }
        cancelAutomaticRestart()
        view.endEditing(true)
        let navigation = DerPlayGlassNavigationController(rootViewController: connectionSettingsPage())
        navigation.reservesConnectionPlayback = true
        navigation.overrideUserInterfaceStyle = DerPlaySoftwareAppearance.saved().style
        navigation.onClose = { [weak self] in self?.closeGlassSettings() }
        addChild(navigation)
        layer.installContent(navigation.view)
        layer.playbackSlot = { [weak navigation] in navigation?.playbackSlot }
        navigation.onPlaybackSlotChanged = { [weak layer] in layer?.setNeedsLayout() }
        navigation.didMove(toParent: self)
        settingsNavigation = navigation
        layer.panelHeight = navigation.resolvedHeight(maximum: max(1, view.bounds.height-view.safeAreaInsets.top))
        layer.onClosed = { [weak self] in self?.finishConnectionLayer() }
        // Keep this session's height stable while the embedded list measures or reloads.
        // Child pages use their original scrolling behavior; no detent resizing mid-drag.
        return true
    }

    private func finishConnectionLayer() {
        guard let navigation = settingsNavigation, navigation.parent === self else { return }
        navigation.willMove(toParent: nil)
        (navigation as? DerPlayGlassNavigationController)?.onPlaybackSlotChanged = nil
        connectionControlLayer?.playbackSlot = nil
        connectionControlLayer?.uninstallContent(navigation.view)
        navigation.removeFromParent()
        settingsDismissed()
        if opensCertificateAfterConnectionClose {
            opensCertificateAfterConnectionClose = false
            revealSettings(certificate: true)
        }
    }

    private func closeGlassSettings() {
        guard let navigation = settingsNavigation, navigation.presentedViewController == nil else { return }
        navigation.view.endEditing(true)
        if navigation.parent === self { connectionControlLayer?.setExpanded(false); return }
        navigation.dismiss(animated: true) { [weak self] in self?.settingsDismissed() }
    }

    private var isLocalCarPlayOnly: Bool {
        modeControl.selectedSegmentIndex == 1 && outputMode == .browser && !videoOutputSwitch.isOn
    }

    private func connectionSettingsPage() -> SettingsPageController {
        page(CWL("连接设置"), firstCardTopSpacing: 12) { [unowned self] in
            let selector = SettingsRow.page(CWL("互联模式"), icon: ("car", .systemBlue), detail: { [unowned self] in
                self.outputMode == .browser && !self.videoOutputSwitch.isOn
                    ? "本机 CarPlay" : (self.outputMode == .carLife ? "百度 CarLife" : self.outputMode.title)
            }) { [unowned self] in self.interconnectPage() }
            var networkRows: [SettingsRow] = [selector]
            if needsNetworkDetails {
                networkRows.append(.page(CWL("Wi-Fi 网络"), icon: ("wifi", .systemBlue)) { [unowned self] in self.wifiPage() })
            }

            var carPlayRows: [SettingsRow] = [
                .control(CWL("CarPlay音频通道"), icon: ("speaker.wave.2", .systemBlue), self.carPlayAudioChannelSwitch())
                    .enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
            ]
            carPlayRows += [
                .page(CWL("Dock 栏"), icon: ("rectangle.bottomthird.inset.filled", .systemIndigo), detail: { [unowned self] in self.effectiveDock.title }) { [unowned self] in self.dockPositionPage() },
                .control(CWL("图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)
            ]
            if !outputMode.usesInstrumentWiFi {
                carPlayRows.append(.control(CWL("画面比例"), icon: ("aspectratio", .systemBlue), self.pictureRatioMenu()))
                carPlayRows.append(.control(CWL("默认分辨率"), icon: ("arrow.up.left.and.arrow.down.right", .systemBlue), resolutionControl))
                carPlayRows.append(.info(CWL("实际输出分辨率"), icon: ("rectangle.expand.vertical", .systemGreen), detail: { [unowned self] in
                    let previewPlan = self.planDisplay(for: self.targetScreen)
                    return self.actualOutputResolutionLabel(for: previewPlan)
                }).enabledWhen { [weak self] in self?.connectionSettingsEditable == true })
                if UIDevice.current.userInterfaceIdiom == .pad, modeControl.selectedSegmentIndex != 2 {
                    carPlayRows.append(.control(CWL("CarPlay 方向"), icon: ("rotate.right.fill", .systemGreen), orientationControl))
                }
                if outputMode == .carLife || outputMode == .airPlay {
                    carPlayRows.append(.info(CWL("视频帧率"), CWL("最高 30 FPS"), icon: ("gauge.with.dots.needle.67percent", .systemOrange)))
                    carPlayRows.append(.info(CWL("视频编码"), "H.264", icon: ("film", .systemIndigo)))
                } else {
                    carPlayRows.append(.control(CWL("视频帧率"), icon: ("gauge.with.dots.needle.67percent", .systemOrange), frameRateControl))
                    carPlayRows.append(.control(CWL("视频编码"), icon: ("film.fill", .systemIndigo), codecControl))
                }
            }
            carPlayRows.append(.page("CarPlay 区域定义", icon: ("rectangle.inset.filled", .systemIndigo)) { [unowned self] in self.officialGeometryPage() })
            carPlayRows.append(.page(CWL("车辆设置"), icon: vehicleSettingsIcon) { [unowned self] in self.vehiclePage() })
            if outputMode == .browser && videoOutputSwitch.isOn {
                carPlayRows.append(.page(CWL("浏览器设置"), icon: ("globe", .systemCyan)) { [unowned self] in self.headUnitPage() })
                carPlayRows.append(.page(CWL("HTTPS 设置"), icon: ("lock.shield", .systemBlue)) { [unowned self] in self.httpsSettingsPage() })
                carPlayRows.append(.page(CWL("实验功能"), icon: ("flask", .systemOrange)) { [unowned self] in self.browserExperimentsPage() })
            } else if outputMode == .carLife {
                carPlayRows.append(.field(CWL("车机 IP 地址"), carLifeAddressField, placeholder: CWL("留空自动发现"), icon: ("network", .systemBlue)))
            } else if outputMode == .airPlay {
                carPlayRows.append(.page(CWL("AirPlay 设置"), icon: ("airplay.video", .systemBlue)) { [unowned self] in self.headUnitPage() })
            } else if outputMode.usesInstrumentWiFi {
                carPlayRows.append(.page(CWL("仪表设置"), icon: ("speedometer", .systemBlue)) { [unowned self] in self.headUnitPage() })
                carPlayRows.append(.page("电池与 BMS", icon: ("battery.100", .systemGreen)) { [unowned self] in self.antBMS.settingsPage() })
            }
            if modeControl.selectedSegmentIndex == 2 { carPlayRows.append(.view(receiverPicker)) }
            if outputMode == .airPlay && !isLocalCarPlayOnly { carPlayRows.append(.view(airPlayRetryButton)) }
            return [SettingsSection(networkRows), SettingsSection(CWL("CarPlay 设置"), footer: editingLockedFooter, carPlayRows)] + iPadConnectionSections()
        }
    }

    private func pictureRatioMenu() -> ChoiceMenu {
        let ratios = availableAspectRatios.map(\.title)
        var options: [(Int, String)] = [(0, CWL("自动适配"))]
        options += ratios.enumerated().map { ($0.offset + 2, $0.element) }
        if !ratios.contains(nativePresetRatioTitle) { options.insert((1, nativePresetRatioTitle), at: 1) }
        let selected = pictureMenuIndex == 1 ? (ratios.firstIndex(of: nativePresetRatioTitle).map { $0 + 2 } ?? 1) : pictureMenuIndex
        let menu = ChoiceMenu(items: options.map { $0.1 })
        menu.selectedSegmentIndex = options.firstIndex { $0.0 == selected } ?? 0
        menu.isEnabled = !running && !waitingForNetwork
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, options.indices.contains(menu.selectedSegmentIndex) else { return }
            let index = options[menu.selectedSegmentIndex].0
            guard !self.running, !self.waitingForNetwork else { return }
            if self.outputMode == .carLife, self.carLifeProfileDefaultIndex != nil,
               let geometry = self.lastCarLifeGeometry {
                let store = DeviceProfilePolicy()
                if let previous = store.lookup(scope: self.currentPreferenceScope, evidence: geometry),
                   let next = previous.replacingPicture(index: index, allowedRatios: self.availableAspectRatios.map(\.title)),
                   store.save(next, scope: self.currentPreferenceScope, evidence: geometry) {
                    self.reloadVisibleSettings()
                    self.log("CarLife：已保存当前屏幕画面比例，下次匹配时应用。")
                }
                return
            }
            self.sizeModeControl.selectedSegmentIndex = index == 0 ? 0 : 1
            if index > 0 { self.aspectRatioControl.selectedSegmentIndex = index - 1 }
            self.displaySettingChanged()
        }, for: .valueChanged)
        return menu
    }

    fileprivate func settingsDismissed() {
        guard settingsNavigation != nil else { return }
        settingsNavigation = nil
        view.endEditing(true)
        UserDefaults.standard.set(nameField.text ?? "DerPlay", forKey: "receiverName")
        saveHeadUnitOutput()
        refreshNetworkSummary(); refreshVideoOutputSummary(); updateVideoAspect()
        updatePictureInPicturePolicy()
    }

    private var connectionSettingsEditable: Bool { !running && !waitingForNetwork && pendingAutomaticRestart == nil }

    private var editingLockedFooter: String? { (running || waitingForNetwork || pendingAutomaticRestart != nil) ? CWL("CarPlay 运行中，停止后才能修改这些设置。") : nil }
    private func onOff(_ toggle: UISwitch) -> () -> String? { { toggle.isOn ? CWL("开") : CWL("关") } }
    private func page(_ title: String, subtitle: String? = nil, firstCardTopSpacing: CGFloat? = nil, _ build: @escaping () -> [SettingsSection]) -> SettingsPageController {
        let controller = SettingsPageController(title: title, subtitle: subtitle, firstCardTopSpacing: firstCardTopSpacing, build: build)
        controller.runtimeEditingLocked = { [weak self] in self?.connectionSettingsEditable == false }
        return controller
    }
    private func alert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("好"), style: .default))
        (settingsNavigation ?? self).present(alert, animated: true)
    }

    private func aboutLinks() -> [SettingsRow] {
        [
            .action(CWL("检查更新"), icon: ("arrow.clockwise.circle.fill", .systemBlue), detail: { [unowned self] in
                self.checkingForUpdates ? CWL("检查中…") : nil
            }) { [unowned self] in self.checkForUpdates() }
        ]
    }

    private func usagePage() -> SettingsPageController {
        page(CWL("使用说明")) {
            [
                SettingsSection(CWL("1. 先连 Wi-Fi"), [
                    .guide(CWL("让 iPhone 加入 Wi-Fi"), icon: ("wifi", .systemBlue),
                           CWL("路由器、车机 Wi-Fi 或另一台手机的热点都可以。有网、没网都能投屏。运行 DerPlay 的 iPhone 需要实际加入 Wi-Fi，自己开热点不能代替这一步。")),
                    .guide(CWL("确认当前网络"), icon: ("list.bullet", .systemBlue),
                           CWL("回到 DerPlay，在「连接模式 → Wi-Fi 网络」读取或填写当前网络，返回时保存。"))
                ]),
                SettingsSection(CWL("2. 选一种输出"), [
                    .guide(CWL("浏览器"), icon: ("globe", .systemTeal),
                           CWL("车机连同一个 Wi-Fi。在「连接模式」选浏览器，启动 CarPlay，再用车机打开首页显示的 HTTP 地址。")),
                    .guide(CWL("车机或仪表"), icon: ("car.fill", .systemIndigo),
                           CWL("使用仪表时先加入仪表 Wi-Fi，再按连接模式中的仪表说明操作。CarLife 先打开车机上的 CarLife；AirPlay 在连接模式中选择接收设备。"))
                ]),
                SettingsSection(CWL("3. 常见问题"), [
                    .guide(CWL("画中画"), icon: ("pip.fill", .systemPurple), CWL("锁屏前，请在 iPhone「设置 › 通用 › CarPlay › 对应的车辆名称」中打开「锁定时允许 CarPlay」。后台运行会增加耗电。画中画仅显示实时画面。离开 App 时自动开启需打开 iPhone「设置 › 通用 › 画中画」中的自动选项。")),
                    .guide(CWL("卡在正在连接"), icon: ("arrow.clockwise", .systemOrange),
                           CWL("核对 iPhone 连的 Wi-Fi 和预设是否同名。仍连不上，关开一次 Wi-Fi，回到 App 重新启动。")),
                    .guide(CWL("网页打不开或没有画面"), icon: ("exclamationmark.circle", .systemOrange),
                           CWL("先核对两台设备的 Wi-Fi 和首页地址。能打开但没画面时，先试 HTTP，再把画面设为 H.264、720P、30 帧。")),
                    .guide(CWL("仪表没有画面"), icon: ("display", .systemPurple),
                           CWL("确认选对仪表型号、仪表已打开投屏，并在「连接模式 → 仪表设置」核对仪表 IP。先结束其他投屏。"))
                ])
            ]
        }
    }

    private func httpsHelpPage() -> SettingsPageController {
        page(CWL("HTTPS 低延迟")) {
            [
                SettingsSection(CWL("从 HTTP 接收页开始"), footer: CWL("在 DerPlay 的 HTTPS 设置中复制证书配置地址，在接收设备浏览器打开，再按页面步骤安装证书。"), []),
                SettingsSection(CWL("iPhone 和 iPad"), footer: CWL("下载描述文件后，在系统设置安装，再前往「通用 › 关于本机 › 证书信任设置」开启完全信任，最后打开 HTTPS 地址。"), []),
                SettingsSection("Android", footer: CWL("下载 Android 证书，按接收页指引在系统设置中安装为 CA 证书，再打开 HTTPS 地址。系统菜单名称随品牌而异。"), [])
            ]
        }
    }

    private var installedAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var canAutomaticallyCheckUpdates: Bool {
        UIApplication.shared.applicationState == .active && !running && !waitingForNetwork
            && localCalibrationID == nil && localCalibrationResumeID == nil
            && viewIfLoaded?.window != nil && presentedViewController == nil && settingsNavigation == nil
    }

    private func checkForUpdates(manual: Bool = true) {
        guard UIApplication.shared.applicationState == .active, !checkingForUpdates else { return }
        if manual && (running || waitingForNetwork) { alert("请先停止连接", "停止后可检查并下载更新。"); return }
        if !manual {
            guard canAutomaticallyCheckUpdates, AppUpdatePolicy().shouldCheck() else { return }
        }
        let initialNavigation = settingsNavigation
        let initialPage = initialNavigation?.topViewController
        checkingForUpdates = true
        reloadVisibleSettings()
        updateCheckTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.checkingForUpdates = false
                self.updateCheckTask = nil
                self.reloadVisibleSettings()
            }
            do {
                let release = try await AppReleaseService().latest()
                try Task.checkCancellation()
                guard UIApplication.shared.applicationState == .active else { return }
                if manual {
                    guard let initialNavigation, self.settingsNavigation === initialNavigation,
                          initialNavigation.topViewController === initialPage, initialNavigation.presentedViewController == nil, initialNavigation.viewIfLoaded?.window != nil,
                          !self.running, !self.waitingForNetwork else { return }
                    AppUpdatePolicy().succeeded()
                    let installedBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
                    if let build = release.update?.build, build <= installedBuild {
                        self.alert(CWL("暂无新版本"), CWL("当前暂无可用的新版本。"))
                    } else {
                        self.showVersionDetails(release, automatic: false)
                    }
                } else {
                    guard self.canAutomaticallyCheckUpdates else { return }
                    AppUpdatePolicy().succeeded()
                    if AppUpdatePolicy().shouldOffer(release, installedBuild: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0) {
                        self.showVersionDetails(release, automatic: true)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                let noRelease: Bool
                if let releaseError = error as? ReleaseError, case .missing = releaseError { noRelease = true } else { noRelease = false }
                if noRelease { AppUpdatePolicy().succeeded() } else { AppUpdatePolicy().failed() }
                if manual, let initialNavigation, self.settingsNavigation === initialNavigation,
                   initialNavigation.topViewController === initialPage, initialNavigation.presentedViewController == nil, initialNavigation.viewIfLoaded?.window != nil {
                    if noRelease {
                        self.alert(CWL("暂无新版本"), CWL("当前暂无可用的新版本。"))
                    } else {
                        self.alert(CWL("检查更新失败"), error.localizedDescription)
                    }
                }
            }
        }
    }

    private func showVersionHistory() {
        let history = ReleaseHistoryView(installed: installedAppVersion, openRelease: { [weak self] release, latestTag in
            guard let self else { return }
            let detail = VerifiedReleaseHistoryDetail(release: release, installed: self.installedAppVersion,
                latestTag: latestTag, canDownload: { [weak self] in
                    self?.running == false && self?.waitingForNetwork == false && UIApplication.shared.applicationState == .active
                })
            let controller = UIHostingController(rootView: detail)
            controller.title = CWL("版本详情")
            self.presentReleaseController(controller, automatic: false)
        })
        let controller = UIHostingController(rootView: history)
        controller.title = CWL("版本记录")
        presentReleaseController(controller, automatic: false)
    }

    private func showVersionDetails(_ release: AppRelease, automatic: Bool) {
        let details = ReleaseDetailView(
            release: release, installed: installedAppVersion, latestTag: release.tag_name,
            canDownload: { [weak self] in
                self?.running == false && self?.waitingForNetwork == false && UIApplication.shared.applicationState == .active
            }, automatic: automatic, close: automatic ? { [weak self] in
                self?.updateSheet?.dismiss(animated: true)
            } : nil)
        if automatic {
            presentReleaseController(UIHostingController(rootView: NavigationStack { details }), automatic: true)
        } else {
            let controller = UIHostingController(rootView: details)
            controller.title = CWL("版本详情")
            presentReleaseController(controller, automatic: false)
        }
    }

    private func presentReleaseController(_ controller: UIViewController, automatic: Bool) {
        if !automatic, let navigation = settingsNavigation {
            guard navigation.presentedViewController == nil else { return }
            navigation.pushViewController(controller, animated: true)
            return
        }
        guard automatic else { return }
        let presenter = self
        guard presenter.presentedViewController == nil else { return }
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [.large()]
        updateSheet = controller
        updateSheetAutomatic = automatic
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    // MARK: Root

    fileprivate func rootSettingsPage() -> SettingsPageController {
        page(CWL("通用")) { [unowned self] in
            [SettingsSection([
                .page(CWL("使用说明"), icon: ("book.fill", .systemOrange)) { [unowned self] in self.usagePage() },
                .control(CWL("深色模式"), icon: ("moon.stars.fill", .systemBlue), self.softwareAppearanceMenu()),
                .control(CWL("画中画"), icon: ("pip.fill", .systemPurple), pictureInPictureTiming),
                .control(CWL("触感反馈"), icon: ("waveform", .systemPurple), self.hapticFeedbackSwitch()),
                .page(CWL("MFi 证书管理"), icon: ("lock.shield", .systemGreen), detail: { [unowned self] in self.identity == nil ? CWL("未配置") : CWL("已载入") }) { [unowned self] in self.derPlayIdentityPage() },
                .page(CWL("关于"), icon: ("info.circle.fill", .systemGray)) { [unowned self] in self.aboutPage() }
            ])]
        }
    }

    private func audioOutputPage() -> SettingsPageController {
        page(CWL("音频输出")) { [unowned self] in
            let scope = self.audioPreferenceScope
            let toggle = UISwitch()
            toggle.isOn = AudioOutputPreference.enabled(scope)
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle, scope == self.audioPreferenceScope else { return }
                AudioOutputPreference.setEnabled(toggle.isOn, scope: scope)
                self.reloadVisibleSettings()
            }, for: .valueChanged)
            let saved = AudioOutputPreference.saved(scope)
            let current = self.observedAudioPreference()
            let matches = current.map { saved?.matches(uid: $0.uid, type: $0.type) == true } ?? false
            return [SettingsSection(footer: CWL("设备列表由 iOS 提供；点击右侧系统按钮选择。音视频路由可能由系统绑定。"), [
                .control(CWL("选择声音设备"), icon: ("speaker.wave.2", .systemBlue), self.makeAudioRoutePicker()),
                .info(CWL("系统当前输出"), self.audioRouteDescription.isEmpty ? "—" : self.audioRouteDescription)
            ]), SettingsSection(footer: CWL("记忆按模式保存；只在 iOS 已恢复同一设备时使用，不强制切换。系统自动回退不覆盖记忆。"), [
                .control(CWL("记忆输出"), toggle),
                .info(CWL("上次记忆"), saved?.name ?? "—"),
                .info(CWL("恢复状态"), saved == nil ? "—" : (matches ? CWL("已匹配") : CWL("等待系统"))),
                .action(CWL("保存当前输出")) { [unowned self] in
                    guard scope == self.audioPreferenceScope, let current = self.observedAudioPreference() else { return }
                    AudioOutputPreference.save(current, scope: scope)
                    self.reloadVisibleSettings()
                }.enabledWhen { [weak self] in self?.observedAudioPreference() != nil && AudioOutputPreference.enabled(scope) },
                .action(CWL("清除记忆")) { [unowned self] in
                    guard scope == self.audioPreferenceScope else { return }
                    AudioOutputPreference.clear(scope)
                    self.reloadVisibleSettings()
                }
            ])]
        }
    }

    private func hapticFeedbackSwitch() -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = DerPlayHaptics.isEnabled
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle else { return }
            DerPlayHaptics.isEnabled = toggle.isOn
        }, for: .valueChanged)
        return toggle
    }

    private func softwareAppearanceMenu() -> ChoiceMenu {
        let choices: [DerPlaySoftwareAppearance] = [.system, .dark, .light]
        let menu = ChoiceMenu(items: choices.map { $0.title })
        menu.selectedSegmentIndex = choices.firstIndex(of: DerPlaySoftwareAppearance.saved()) ?? 0
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let menu, choices.indices.contains(menu.selectedSegmentIndex) else { return }
            UserDefaults.standard.set(choices[menu.selectedSegmentIndex].rawValue, forKey: DerPlaySoftwareAppearance.defaultsKey)
            self?.applySoftwareAppearance()
        }, for: .valueChanged)
        return menu
    }

    // MARK: CarPlay 画面

    private func dockPositionPage() -> SettingsPageController {
        page(CWL("Dock 栏")) { [unowned self] in
            let selection = effectiveDock
            let night = systemAppearanceIsDark
            let preview = UIHostingConfiguration { DerPlayAppearancePreview(night: night, dock: selection, legacyRight: driveControl.selectedSegmentIndex == 1) }
                .margins(.all, 0).makeContentView()
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 0.36).isActive = true
            let symbols = ["circle.lefthalf.filled", "sidebar.left", "sidebar.right", "rectangle.bottomthird.inset.filled"]
            let rows = DerPlayDockPosition.allCases.enumerated().map { i, choice -> SettingsRow in
                var row = SettingsRow.action(choice.title, icon: (symbols[i], .systemGray)) { [weak self] in
                    guard let self, !self.running, !self.waitingForNetwork else { return }
                    if self.carLifeProfileDock != nil {
                        self.carLifeProfileDock = choice
                        self.saveMatchedCarLifeLayout()
                    } else {
                        UserDefaults.standard.set(choice.rawValue, forKey: DerPlayDockPosition.defaultsKey)
                    }
                    self.reloadVisibleSettings()
                }
                row.checked = { selection == choice }
                return row.enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
            }
            return [SettingsSection("布局示意 · 非实际输出", [.view(preview)]),
                    SettingsSection(CWL("Dock 栏"), footer: "停止连接后修改，下次启动生效。实际布局由 CarPlay 决定；若不兼容，请恢复自动。左右选项也可能影响驾驶侧布局。", rows)]
        }
    }

    private func officialGeometryPage() -> SettingsPageController {
        page("CarPlay 区域定义") { [unowned self] in
            let scope = self.currentPreferenceScope
            let store = CarPlayGeometrySession.Store()
            let saved = store.read(scope)
            let definition: CarPlayGeometrySession.Definition
            let state: String
            switch saved {
            case .absent: definition = .init(); state = "自动（未自定义）"
            case .invalid: definition = .init(); state = "配置损坏，请先重置"
            case .defined(let d): definition = d; state = "已保存"
            }
            let policy = definition.protocolPolicy
            let localPolicy = definition.localPolicy
            let draw = policy.drawOutsideSafeArea.map { $0 ? "1" : "0" } ?? ""
            let localDisplayText = CarPlayGeometryEditor.text(localPolicy.display)
            let localPixelsText = definition.layout == .full ? "0" : String(definition.localPixels)
            let localLayoutTitle = CarPlayGeometryEditor.layoutTitle(definition.layout)
            let localPlanText: String
            if let display = localPolicy.display,
               let plan = CarPlayDisplayGeometry.Composition.plan(display: display, layout: definition.layout, localPixels: definition.localPixels) {
                let cp = plan.carPlay
                let local = plan.local.map { "本地 \($0.x),\($0.y),\($0.width),\($0.height)" } ?? "无本地分区"
                localPlanText = "CarPlay \(cp.x),\(cp.y),\(cp.width),\(cp.height) · \(local)"
            } else {
                localPlanText = definition.layout == .full ? "完整画布尚未识别" : "等待本地 Display 尺寸"
            }
            let protocolRows: [SettingsRow] = [
                .info("配置状态", state),
                .info("共享壁纸", definition.sharedWallpaper == true ? "实验性启用" : "关闭"),
                .info("Display", CarPlayGeometryEditor.text(policy.display).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.display)),
                .info("View Area", CarPlayGeometryEditor.text(policy.viewArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.viewArea)),
                .info("Safe Area", CarPlayGeometryEditor.text(policy.safeArea).isEmpty ? "自动" : CarPlayGeometryEditor.text(policy.safeArea)),
                .info("安全区外绘制", draw.isEmpty ? "自动" : draw),
                .action("启动显示区域预设") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let plan = self.planDisplay(for: self.targetScreen)
                    let raster = CarPlayDisplayGeometry.Rect(x: 0, y: 0, width: plan.width, height: plan.height)
                    let chooser = UIAlertController(title: "启动显示区域", message: "按当前计划编码画布设置，预留约四分之一；下次连接生效。自动分辨率改变时可能回退。不会修改本地卡片设置。", preferredStyle: .alert)
                    var choices: [(CarPlayDisplayGeometry.Layout, String, Bool)] = [(.full, "恢复自动", false), (.localLeft, "左侧预留", false), (.localRight, "右侧预留", false), (.localTop, "顶部预留", false), (.localBottom, "底部预留", false)]
                    if self.usesLocalPhoneGeometry {
                        choices += [(.localLeft, "共享壁纸 · 左侧", true), (.localRight, "共享壁纸 · 右侧", true), (.localTop, "共享壁纸 · 顶部", true), (.localBottom, "共享壁纸 · 底部", true)]
                    }
                    for (layout, title, shared) in choices {
                        let side = (layout == .localLeft || layout == .localRight) ? raster.width : raster.height
                        let pixels = layout == .full ? 0 : (side / 8) * 2
                        guard let next = try? CarPlayGeometryEditor.startupPreset(definition, raster: raster, layout: layout, pixels: pixels, sharedWallpaper: shared) else { continue }
                        chooser.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                            guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved else { return }
                            guard store.save(next, mode: scope) else { return }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        })
                    }
                    chooser.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    (self.settingsNavigation ?? self).present(chooser, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid },
                .action("编辑协议区域") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: "协议区域", message: "每行 x,y,宽,高；空白为自动。外围绘制：1 开、0 关、空白自动。", preferredStyle: .alert)
                    for (hint, value) in [("Display", CarPlayGeometryEditor.text(policy.display)), ("View Area", CarPlayGeometryEditor.text(policy.viewArea)), ("Safe Area", CarPlayGeometryEditor.text(policy.safeArea)), ("外围绘制", draw)] {
                        prompt.addTextField { field in field.placeholder = hint; field.text = value; field.keyboardType = .numbersAndPunctuation }
                    }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, let fields = prompt?.textFields, fields.count == 4 else { return }
                        do {
                            let next = try CarPlayGeometryEditor.replaceProtocol(definition, display: fields[0].text ?? "", viewArea: fields[1].text ?? "", safeArea: fields[2].text ?? "", drawOutside: fields[3].text ?? "")
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch {
                            DispatchQueue.main.async { [weak self] in self?.alert("区域定义无效", "请检查坐标、尺寸及区域包含关系。原配置未修改。") }
                        }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            ]
            let localRows: [SettingsRow] = [
                .info("本地显示画布", localDisplayText.isEmpty ? "自动识别；未知时不推测" : localDisplayText),
                .info("分屏布局", localLayoutTitle),
                .info("本地分区尺寸", definition.layout == .full ? "不占用独立分区" : "\(localPixelsText) px（左右为宽度，上下为高度）"),
                .info("布局坐标预览", localPlanText),
                .info("本地 BMS 分屏", definition.localBatterySplit.map { $0.title } ?? "关闭"),
                .action("配置本地 BMS 分屏") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope,
                          store.read(scope) == saved, saved != .invalid else { return }
                    let chooser = UIAlertController(title: "本地 BMS 分屏", message: "本机横屏全屏候选：在实测安全区域内按分区像素布局。请先选择非全屏布局并开启读取并显示 BMS。三区域将本地分区再分为电池数据与实时告警；无新鲜数据时明确显示未知。不能与手动绑定的内容区域同时启用。不改变协议或编码尺寸。", preferredStyle: .alert)
                    let choices: [(String, CarPlayGeometrySession.BatterySplitInteraction?)] = [
                        ("关闭", nil), ("启用 · 只读", .readOnly), ("启用 · 点击切换详情", .details),
                        ("三区域 · 电池与告警 · 只读", .readOnlyWithStatus), ("三区域 · 电池与告警 · 可切换详情", .detailsWithStatus)
                    ]
                    for (title, interaction) in choices {
                        chooser.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                            guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope,
                                  store.read(scope) == saved else { return }
                            do {
                                let next = try CarPlayGeometryEditor.replaceLocalBatterySplit(definition, interaction: interaction)
                                guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                                self.invalidateHomePreviewForUserGeometryChange(force: true)
                                self.reloadVisibleSettings()
                            } catch {
                                self.alert("无法启用分屏", "请选择非全屏布局，并清除冲突的手动内容区域。原配置未修改。")
                            }
                        })
                    }
                    chooser.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    (self.settingsNavigation ?? self).present(chooser, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid },
                .action("选择分屏布局") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let chooser = UIAlertController(title: "本地界面布局", message: "选择布局并设置分区尺寸；另行启用本地 BMS 分屏后，在本机横屏全屏生效。选择全屏将关闭 BMS 分屏预设。", preferredStyle: .alert)
                    let choices: [(CarPlayDisplayGeometry.Layout, String)] = [
                        (.full, "CarPlay 全屏"),
                        (.localLeft, "本地界面在左"),
                        (.localRight, "本地界面在右"),
                        (.localTop, "本地界面在上"),
                        (.localBottom, "本地界面在下")
                    ]
                    for (layout, title) in choices {
                        chooser.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                            guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved else { return }
                            let current = layout == .full ? "0" : (definition.localPixels > 0 ? String(definition.localPixels) : "240")
                            do {
                                let next = try CarPlayGeometryEditor.replaceLocal(definition, display: localDisplayText, layout: layout.rawValue, localPixels: current)
                                guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                                self.invalidateHomePreviewForUserGeometryChange(force: true)
                                self.reloadVisibleSettings()
                            } catch {
                                self.alert("布局设置无效", "请先设置有效的本地显示画布，或检查分区尺寸。")
                            }
                        })
                    }
                    chooser.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    (self.settingsNavigation ?? self).present(chooser, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid },
                .action("编辑本地画布及分区尺寸") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: "本地界面区域", message: "画布格式 x,y,宽,高。左右布局填写本地宽度；上下布局填写本地高度。全屏布局填写 0。", preferredStyle: .alert)
                    prompt.addTextField { field in field.placeholder = "本地 Display · x,y,宽,高"; field.text = localDisplayText; field.keyboardType = .numbersAndPunctuation }
                    prompt.addTextField { field in field.placeholder = "本地分区尺寸（px）"; field.text = localPixelsText; field.keyboardType = .numberPad }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved,
                              let fields = prompt?.textFields, fields.count == 2 else { return }
                        do {
                            let next = try CarPlayGeometryEditor.replaceLocal(definition, display: fields[0].text ?? "", layout: definition.layout.rawValue, localPixels: fields[1].text ?? "")
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch {
                            self.alert("本地布局无效", "请检查画布坐标和分区尺寸。左右布局的本地宽度、上下布局的本地高度必须小于画布对应尺寸。原配置未修改。")
                        }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            ]
            let advancedRows = CarPlayGeometryEditor.AdvancedField.allCases.map { field -> SettingsRow in
                let value = CarPlayGeometryEditor.advancedText(field, definition.advanced)
                return .action("\(field.title)：\(value.isEmpty ? "未指定" : value)") { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: field.title, message: "\(field.hint)；空白清除。仅保存候选配置，不发送协议。", preferredStyle: .alert)
                    prompt.addTextField { $0.text = value; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, let input = prompt?.textFields?.first?.text else { return }
                        do {
                            let next = try CarPlayGeometryEditor.editAdvanced(definition, field: field, input: input)
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch { self.alert("高级参数无效", "请检查格式及圆角遮罩与外围绘制冲突。原配置未修改。") }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            }
            let paneRows = CarPlayGeometrySession.PaneItem.Content.allCases.map { content -> SettingsRow in
                let item = definition.panes?.items.first { $0.content == content }
                let title = content.rawValue + (item == nil ? " · 未指定" : " · 已配置")
                return .action(title) { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: content.rawValue, message: "来源：phoneMainVideo / phoneNavigationVideo / phoneMetadata / vehicle / receiver。渲染：phone / receiver。用途：primary / auxiliary / instrument / vehicleInterface / overlay。三项全空清除。仅保存配置。", preferredStyle: .alert)
                    for (hint, value) in [("来源", item?.source.rawValue), ("渲染", item?.renderer.rawValue), ("用途", item?.role.rawValue)] {
                        prompt.addTextField { $0.placeholder = hint; $0.text = value; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
                    }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, let fields = prompt?.textFields, fields.count == 3 else { return }
                        do {
                            let next = try CarPlayGeometryEditor.editPane(definition, content: content, source: fields[0].text ?? "", renderer: fields[1].text ?? "", role: fields[2].text ?? "")
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch { self.alert("内容配置无效", "请检查内容、来源和渲染方的组合。原配置未修改。") }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            }
            let paneRegionRows = (definition.panes?.items ?? []).map { item -> SettingsRow in
                let value = CarPlayGeometryEditor.text(item.region)
                return .action(item.content.rawValue + " · " + (value.isEmpty ? "未绑定" : value)) { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: item.content.rawValue + " 显示区域", message: "本地 Display 像素坐标 x,y,宽,高；留空清除区域，不清除内容。允许重叠，未实现实际合成。", preferredStyle: .alert)
                    prompt.addTextField { $0.text = value; $0.placeholder = "x,y,宽,高"; $0.autocorrectionType = .no }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, let input = prompt?.textFields?.first?.text else { return }
                        do {
                            let next = try CarPlayGeometryEditor.editPaneRegion(definition, content: item.content, input: input)
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch { self.alert("区域配置无效", "请检查像素坐标、尺寸及本地 Display 边界。原配置未修改。") }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            }
            let layerRows = (definition.panes?.items ?? []).map { item -> SettingsRow in
                let value = item.layer.map { "\($0.z) · \($0.touch.rawValue)" } ?? "未指定"
                return .action(item.content.rawValue + " · " + value) { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid else { return }
                    let prompt = UIAlertController(title: item.content.rawValue + " 图层", message: "层序 -1024 至 1024，不可重复，数值越大越靠前。触控 receive 接收 / passthrough 穿透 / block 阻断。独立且不重叠的 BMS 区域可选择 receive 切换详情；其他未支持组合仍为候选。两项全空清除。", preferredStyle: .alert)
                    prompt.addTextField { $0.placeholder = "层序"; $0.text = item.layer.map { String($0.z) } }
                    prompt.addTextField { $0.placeholder = "触控策略"; $0.text = item.layer?.touch.rawValue; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak prompt] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, let fields = prompt?.textFields, fields.count == 2 else { return }
                        do {
                            let next = try CarPlayGeometryEditor.editPaneLayer(definition, content: item.content, order: fields[0].text ?? "", touch: fields[1].text ?? "")
                            guard store.save(next, mode: scope) else { throw CarPlayGeometryEditor.EditError.invalidDefinition }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                        } catch { self.alert("图层配置无效", "请检查层序、重复值及触控策略。原配置未修改。") }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid }
            }
            let visualRows = (definition.panes?.items ?? []).map { item -> SettingsRow in
                .action("可视化编辑 · " + item.content.rawValue) { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved, saved != .invalid,
                          let display = definition.localPolicy.display, display.valid else { return }
                    let editor = CarPlayPanePreviewController(display: display, item: item, others: definition.panes?.items ?? []) { [weak self] region in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved else { return false }
                        do {
                            let next = try CarPlayGeometryEditor.editPaneRegion(definition, content: item.content, input: CarPlayGeometryEditor.text(region))
                            guard store.save(next, mode: scope) else { return false }
                            self.invalidateHomePreviewForUserGeometryChange(force: true)
                            self.reloadVisibleSettings()
                            return true
                        } catch { return false }
                    }
                    let navigation = UINavigationController(rootViewController: editor)
                    navigation.modalPresentationStyle = .fullScreen
                    (self.settingsNavigation ?? self).present(navigation, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .invalid && definition.localPolicy.display != nil }
            }
            let resetRows: [SettingsRow] = [
                .action("重置当前模式区域定义", destructive: true) { [weak self] in
                    guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope else { return }
                    let prompt = UIAlertController(title: "重置当前模式？", message: "清除当前模式的协议及本地自定义区域，不影响其他模式。", preferredStyle: .alert)
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: "重置", style: .destructive) { [weak self] _ in
                        guard let self, self.connectionSettingsEditable, self.currentPreferenceScope == scope, store.read(scope) == saved else { return }
                        if store.reset(scope) { self.invalidateHomePreviewForUserGeometryChange(force: true); self.reloadVisibleSettings() }
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true && saved != .absent }
            ]
            return [
                SettingsSection("协议参数 · \(scope)", footer: "像素坐标 x,y,宽,高；空白表示自动。当前仅支持与视频画布一致的 Display/View Area 下的安全区覆盖，其他协议定义仅保存。停止连接后修改，下次启动生效。", protocolRows),
                SettingsSection("本地界面合成 · \(scope)", footer: "此处独立保存本地分区。BMS 分屏预设仅在本机稳定横屏及有效安全尺寸、BMS 已开启时采用；否则保留原布局。坐标预览按配置画布计算，运行时分区按安全可用像素计算。不会改变 CarPlay 协议或视频尺寸；动态分屏及其他输出模式的实际合成仍待验证。停止连接后修改，下次启动读取。", localRows),
                SettingsSection("高级参数候选", footer: "仅保存用户意图，未验证的字段不发送。", advancedRows),
                SettingsSection("多来源内容候选", footer: "仅保存来源、渲染和用途，不启动数据流或改变布局。", paneRows),
                SettingsSection("内容独立显示区域", footer: "先配置内容，再绑定本地像素区域。未指定 Display 时等待真实尺寸校验；不修改协议、视频或触控。", paneRegionRows),
                SettingsSection("可视化布局编辑", footer: "先明确设置本地 Display 和内容。预览仅编辑区域，不定义实际图层顺序。", visualRows),
                SettingsSection("图层顺序与触控候选", footer: "所有已绑定区域须明确层序及触控策略，才生成候选方案。尚未接入实际合成或 HID。", layerRows),
                SettingsSection(resetRows)
            ]
        }
    }

    fileprivate func displayPage() -> SettingsPageController {
        page("画面设置") { [unowned self] in
            let common = SettingsSection(CWL("CarPlay 设置"), [
                .page(CWL("Dock 栏"), icon: ("rectangle.bottomthird.inset.filled", .systemIndigo), detail: { [unowned self] in self.effectiveDock.title }) { [unowned self] in self.dockPositionPage() }
            ])
            let existingSections: () -> [SettingsSection] = { [unowned self] in
            if let cfmoto = cfmotoProfile {
                let name = outputMode == .cfmoto5 ? "春风 5 寸" : "春风 6.2 寸"
                return [
                    SettingsSection(name, [.info(CWL("仪表画面"), "\(cfmoto.width)×\(cfmoto.height) · H.264 · PXC(TCP) · \(cfmoto.fps) FPS")]),
                    SettingsSection(CWL("图标"), [.control(CWL("CarPlay 图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)])
                ]
            }
            if let profile = outputMode.zeehoProfile {
                let size = profile != .zeeho62 ? "跟随仪表上报尺寸" : profile.preferredSize.description
                return [
                    SettingsSection(headUnitOutput.selectedTitle, [.info(CWL("仪表画面"), "\(size) · H.264 · 目标 \(selectedZeehoFrameRate.rawValue) FPS")]),
                    SettingsSection(CWL("图标"), [.control(CWL("CarPlay 图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)])
                ]
            }
            if let mode = outputMode.ninebotMode {
                let format: String
                switch mode {
                case .fiveInch: format = CWL("848×480 · H.264 · 最高 30 FPS")
                case .sevenInch: format = CWL("1024×600 · H.264 · 最高 25 FPS")
                case .fourThreeInch: format = CWL("480×272 · JPEG · 最高 10 FPS")
                }
                return [
                    SettingsSection(headUnitOutput.selectedTitle, [
                        .info(CWL("仪表画面"), format)
                    ]),
                    SettingsSection(CWL("图标"), [.control(CWL("CarPlay 图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)])
                ]
            }
            if outputMode == .tailing {
                return [
                    SettingsSection(CWL("台铃 4.3 寸"), footer: CWL("选择台铃输出时自动使用匹配的画面参数；切回其他输出后恢复原设置。"), [
                        .info(CWL("仪表画面"), CWL("480×272 · JPEG · 最高 20 FPS")),
                        .info(CWL("本机 CarPlay"), "960×544 · H.264 · 30 FPS")
                    ]),
                    SettingsSection(CWL("图标"), [.control(CWL("CarPlay 图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)])
                ]
            }
            var size: [SettingsRow] = [.control(CWL("画面比例"), icon: ("aspectratio.fill", .systemGreen), sizeModeControl)]
            if followsCarScreen || outputMode == .carLife {
                size.append(.page(CWL("车机屏幕"), icon: ("display", .systemGreen), detail: { [unowned self] in
                    if self.outputMode == .carLife {
                        guard let screen = self.carLifeScreen ?? CarScreenStore.lastCarLifeNegotiation() else { return CWL("尚未记录") }
                        return "\(screen.width) × \(screen.height)"
                    }
                    return self.targetScreen?.title ?? CWL("尚未记录")
                }) { [unowned self] in self.screensPage() })
            }
            size.append(.control(CWL("默认分辨率"), icon: ("arrow.up.left.and.arrow.down.right", .systemBlue), resolutionControl))
            if !followsCarScreen {
                size.append(.control(CWL("画面比例"), icon: ("aspectratio", .systemBlue), aspectRatioControl))
            }
            let previewPlan = planDisplay(for: targetScreen)
            size.append(.info(CWL("实际输出分辨率"), actualOutputResolutionLabel(for: previewPlan), icon: ("rectangle.expand.vertical", .systemGreen)).enabledWhen { [weak self] in self?.connectionSettingsEditable == true })
            if UIDevice.current.userInterfaceIdiom == .pad, modeControl.selectedSegmentIndex != 2 {
                size.append(.control(CWL("CarPlay 方向"), icon: ("rotate.right.fill", .systemGreen), orientationControl))
            }
            let plan = planDisplay(for: targetScreen)
            return [
                SettingsSection(footer: (followsCarScreen
                    ? (outputMode == .carLife ? "CarLife 在首次出画前按接收端上报尺寸自动协商，不为适配自动重连。实际显示区域未知时可能有误差；可切换固定尺寸并选择画面比例。" : CWL("清晰度档位限定输出宽高上限。启动时使用已识别的接收屏幕规格；网页上报尺寸后记录设备原生比例，供后续选择和适配。"))
                    : CWL("清晰度档位限定输出宽高上限；画面比例决定画布形状，短边至少 320 像素，实际输出尺寸见下方。极端比例会在协议能力内自动提高清晰度，无法保持比例时不启动。2K/4K 会增加发热和带宽。"))
                    + (!followsCarScreen && outputMode != .browser ? CWL("\n此输出受 1920×1080 限制，较长的竖屏比例以实际尺寸为准。") : "")
                    + (outputMode == .carLife && followsCarScreen && targetScreen == nil
                       ? "\n下次启动：等待接收端协商分辨率 · H.264"
                       : CWL("\n下次启动：{1}×{2} · {3} FPS · {4}", [String(describing: plan.width), String(describing: plan.height), String(describing: plan.fps), String(describing: plan.codec.displayName)])), size),
                SettingsSection(footer: CWL("自动帧率根据主网页选择 30 或 60 FPS。支持 H.265 的主网页会优先使用 H.265。"), [
                    .control(CWL("视频编码"), icon: ("film.fill", .systemIndigo), codecControl),
                    .control(CWL("帧率"), icon: ("gauge.with.dots.needle.67percent", .systemOrange), frameRateControl)
                ]),
                SettingsSection(footer: CWL("浏览器画面持续卡顿时，自动以更轻的画面重启 CarPlay（先降到 30 FPS，再降到 720P），每次连接最多两次。"), [
                    .control(CWL("自动重启"), icon: ("arrow.clockwise", .systemGreen), autoRestartSwitch)
                ]),
                SettingsSection(CWL("图标"), footer: outputMode == .carLife ? "图标大小随下次连接生效。CarLife 不使用浏览器屏幕档案。" : CWL("图标越小，一页放下的越多。可以在「车机屏幕」为不同屏幕保存图标大小。"), [
                    .control(CWL("CarPlay 图标大小"), icon: ("square.grid.2x2.fill", .systemPurple), iconSizeControl)
                ]),
                SettingsSection(footer: editingLockedFooter, [])
            ].filter { !$0.rows.isEmpty || $0.footer != nil }
            }
            return [common, SettingsSection("区域定义", [
                .page("CarPlay 区域定义", icon: ("rectangle.inset.filled", .systemIndigo)) { [unowned self] in self.officialGeometryPage() }
            ])] + existingSections()
        }
    }

    /// Third level: screens CWL("跟随车机") has recorded. Tap to tick, swipe to delete.
    fileprivate func screensPage() -> SettingsPageController {
        page(CWL("车机屏幕")) { [unowned self] in
            if outputMode == .carLife {
                var rows: [SettingsRow] = []
                if let current = carLifeScreen {
                    rows.append(.info("本次自动协商输出", "\(current.width) × \(current.height)"))
                }
                if let last = CarScreenStore.lastCarLifeNegotiation() {
                    rows.append(.info("最近自动协商输出", "\(last.width) × \(last.height)"))
                    rows.append(.info("记录时间", DateFormatter.localizedString(from: last.lastUsed, dateStyle: .short, timeStyle: .short)))
                    if !running && !waitingForNetwork {
                        rows.append(.action("清除最近记录", destructive: true) { [unowned self] in
                            guard !self.running, !self.waitingForNetwork else { return }
                            CarScreenStore.clearCarLifeNegotiation()
                            self.reloadVisibleSettings()
                        })
                    }
                }
                if rows.isEmpty { rows.append(.info("CarLife 屏幕", "尚未协商")) }
                return [SettingsSection(footer: "跟随车机模式记录自动协商输出尺寸，不是实际显示区域或浏览器屏幕档案。固定尺寸模式不更新此记录；每次自动连接仍按协议重新协商，记录不参与下次启动。", rows)]
            }
            let screens = CarScreenStore.screens()
            guard !screens.isEmpty else {
                return [SettingsSection(footer: CWL("启动 CarPlay 后，在车机浏览器打开接收页，屏幕会自动记录在这里。"), [])]
            }
            if running || waitingForNetwork {
                return [SettingsSection(footer: editingLockedFooter, screens.map { screen in
                    SettingsRow.action(screen.title, detail: { screen.subtitle }) {}
                        .enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
                })]
            }
            var rows: [SettingsRow] = screens.map { screen in
                var row = SettingsRow.action(screen.title) { [unowned self] in
                    guard !self.running, !self.waitingForNetwork else { return }
                    CarScreenStore.setDefault(screen.key)
                    self.invalidateHomePreviewForUserGeometryChange(force: true)
                }
                row.subtitle = { screen.subtitle }
                row.checked = { CarScreenStore.defaultKeyValue == screen.key }
                row.onDelete = { [unowned self] in
                    guard !self.running, !self.waitingForNetwork else { return }
                    CarScreenStore.remove(screen.key)
                    self.invalidateHomePreviewForUserGeometryChange(force: true)
                    if self.reportedScreen?.key == screen.key { self.reportedScreen = nil }
                }
                return row
            }
            var latest = SettingsRow.action(CWL("不勾选，使用最近一次")) { [unowned self] in
                guard !self.running, !self.waitingForNetwork else { return }
                CarScreenStore.setDefault(nil)
                self.invalidateHomePreviewForUserGeometryChange(force: true)
            }
            latest.checked = { CarScreenStore.defaultKeyValue == nil }
            rows.append(latest)
            let iconRows = screens.map { screen in
                SettingsRow.page(screen.title, detail: {
                    ReceiverConfiguration.iconSizes.first { $0.widthMM == screen.iconWidthMM }?.title ?? CWL("跟随默认")
                }) { [unowned self] in
                    self.screenIconSizePage(key: screen.key, title: screen.title)
                }
            }
            return [
                SettingsSection(footer: CWL("启动时使用勾选的屏幕。左滑可删除。"), rows),
                SettingsSection(CWL("按屏幕设置图标大小"), iconRows)
            ]
        }
    }

    private func screenIconSizePage(key: String, title: String) -> SettingsPageController {
        page(title) {
            guard let screen = CarScreenStore.screens().first(where: { $0.key == key }) else { return [] }
            let choices: [(title: String, width: Int?)] =
                [(CWL("跟随默认"), nil)] + ReceiverConfiguration.iconSizes.map { ($0.title, Optional($0.widthMM)) }
            let rows = choices.map { choice in
                var row = SettingsRow.action(choice.title) { [weak self] in
                    guard let self, !self.running, !self.waitingForNetwork else { return }
                    CarScreenStore.setIconWidth(choice.width, for: key)
                }
                row.checked = { screen.iconWidthMM == choice.width }
                return row.enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
            }
            return [SettingsSection(footer: CWL("设置会在下次使用这块屏幕时应用。"), rows)]
        }
    }

    // MARK: 声音 / 车辆

    fileprivate func vehiclePage() -> SettingsPageController {
        page(CWL("车辆")) { [unowned self] in
            var sections: [SettingsSection] = []
            if modeControl.selectedSegmentIndex != 2 {
                sections.append(SettingsSection(footer: CWL("车辆名称显示在 iPhone 的 CarPlay 车辆列表中。"), [
                    .field(CWL("车辆名称"), nameField, placeholder: "DerPlay", icon: ("tag", .systemGray))
                ]))
            }
            var button: [SettingsRow] = []
            if let data = customVehicleIcon ?? defaultVehicleIcon(), let image = UIImage(data: data) {
                let thumbnail = UIImageView(image: image.withRenderingMode(.alwaysOriginal))
                // Keep even transparent custom artwork legible without altering its transmitted PNG.
                thumbnail.backgroundColor = UIColor(white: 0.17, alpha: 1)
                thumbnail.contentMode = .scaleAspectFit
                thumbnail.layer.cornerCurve = .continuous
                thumbnail.layer.cornerRadius = 8
                thumbnail.clipsToBounds = true
                thumbnail.widthAnchor.constraint(equalToConstant: 32).isActive = true
                thumbnail.heightAnchor.constraint(equalToConstant: 32).isActive = true
                let preview = UILabel()
                preview.text = customVehicleIcon == nil ? CWL("当前图标 · 默认") : CWL("当前图标 · 自选图片")
                preview.font = .preferredFont(forTextStyle: .body)
                let row = UIStackView(arrangedSubviews: [thumbnail, preview])
                row.spacing = 12; row.alignment = .center
                button.append(.view(row))
            }
            if importingVehicleIcon {
                button.append(.info(CWL("正在读取照片…"), ""))
            } else if !running && !waitingForNetwork {
                button.append(.action(CWL("从照片选择图标"), icon: ("photo", .systemBlue)) { [unowned self] in
                    self.pickVehicleIcon()
                })
                if customVehicleIcon != nil {
                    button.append(.action(CWL("恢复默认图标"), icon: ("arrow.counterclockwise", .systemGray)) { [unowned self] in
                        guard !self.running, !self.waitingForNetwork else { return }
                        UserDefaults.standard.removeObject(forKey: Self.customVehicleIconKey)
                        self.reloadVisibleSettings()
                    })
                }
            }
            let footer = (running || waitingForNetwork) ? CWL("停止 CarPlay 后可更换图标。") : CWL("图片会居中裁成正方形，下次启动 CarPlay 时生效。")
            sections.append(SettingsSection(CWL("CarPlay 车辆按钮"), footer: footer, button))
            return sections
        }
    }

    private func pickVehicleIcon() {
        guard !running, !waitingForNetwork, !importingVehicleIcon else { return }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        (settingsNavigation ?? self).present(picker, animated: true)
    }

    private static func vehicleIconPNG(at url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let size = CGSize(width: 120, height: 120)
        let image = UIImage(cgImage: thumbnail)
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            image.draw(in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
        }
    }

    // MARK: Wi-Fi

    // Explicitly entering Add Wi-Fi permits a best-effort read even in an unsigned
    // build where automatic network switching is disabled. iOS still enforces entitlement.
    private func detectDraftWiFiName(completion: @escaping (String?) -> Void) {
        guard !running, !waitingForNetwork, !wifiAddSavePending else { completion(nil); return }
        let authorization = locationManager.authorizationStatus
        if authorization == .notDetermined {
            wifiDraftPermissionCompletion = { [weak self] in self?.detectDraftWiFiName(completion: completion) }
            locationManager.requestWhenInUseAuthorization()
            return
        }
        guard authorization == .authorizedWhenInUse || authorization == .authorizedAlways else {
            completion(nil); return
        }
        NEHotspotNetwork.fetchCurrent { network in
            let ssid = network?.ssid
            DispatchQueue.main.async { completion(ssid) }
        }
    }

    fileprivate func wifiPage() -> SettingsPageController { wifiListPage() }

    // List owns selection and connection only; editors own independent drafts.
    private func wifiListPage() -> SettingsPageController {
        let form = UUID()
        let controller = page(CWL("Wi-Fi 网络")) { [unowned self] in
            let editable = self.connectionSettingsEditable && !self.wifiAddSavePending
                && !self.wifiPasswordReadPending && !self.wifiJoinPending
            var rows = WiFiPresetStore.presets().map { preset in
                var row = SettingsRow.action(preset.ssid, icon: ("wifi", .systemBlue)) { [weak self] in
                    guard let self, self.connectionSettingsEditable, !self.wifiAddSavePending,
                          !self.wifiPasswordReadPending, !self.wifiJoinPending else { return }
                    self.applyWiFiPreset(preset)
                }
                row.checked = { WiFiPresetStore.selected()?.ssid == preset.ssid }
                row.subtitle = { WiFiPresetStore.selected()?.ssid == preset.ssid ? CWL("已选用") : (preset.isOpen ? CWL("开放网络") : nil) }
                if editable {
                    row.onDetail = { [unowned self] in self.wifiEditorPage(preset: preset) }
                    row.onDelete = { [weak self] in self?.deleteWiFiPreset(preset.ssid) }
                }
                return row.enabledWhen { editable }
            }
            rows.append(.page(CWL("添加 Wi-Fi"), icon: ("plus", .systemGreen)) { [unowned self] in
                self.wifiEditorPage(preset: nil)
            }.enabledWhen { editable })
            var sections = [SettingsSection(CWL("已保存的网络"), footer: CWL("轻点选用，点击信息按钮编辑，左滑后确认删除。"), rows)]
            if WiFiPresetStore.selected() != nil {
                sections.append(SettingsSection([.action(CWL("连接所选 Wi-Fi"), icon: ("wifi", .systemBlue)) { [weak self] in
                    self?.joinConfiguredWiFi()
                }.enabledWhen { editable }]))
            }
            if self.modeControl.selectedSegmentIndex == 0 {
                sections.append(SettingsSection([.field(CWL("本机 IP 地址"), self.ipField)]))
            }
            if self.passwordStatus.text?.isEmpty == false { sections.append(SettingsSection([.note(self.passwordStatus)])) }
            return sections
        }
        controller.onAppear = { [weak self] in
            self?.wifiDeferredExitReadID = nil
            self?.activeWiFiForm = form
        }
        controller.onLeave = { [weak self, weak controller] in
            guard let self, let controller, self.activeWiFiForm == form else { return }
            if let navigation = controller.navigationController,
               navigation.viewControllers.contains(where: { $0 === controller }), !navigation.isBeingDismissed { return }
            self.activeWiFiForm = nil
        }
        return controller
    }

    private func wifiEditorPage(preset: WiFiPreset?) -> SettingsPageController {
        let name = UITextField(), password = UITextField(), channel = UITextField()
        let open = UISwitch()
        name.text = preset?.ssid ?? ""
        name.isEnabled = preset == nil
        channel.text = String(preset?.channel ?? 36)
        channel.keyboardType = .numberPad
        password.isSecureTextEntry = true
        password.textContentType = .password
        let reveal = UIButton(type: .system)
        reveal.frame = CGRect(x: 0, y: 0, width: 44, height: 36)
        reveal.setImage(UIImage(systemName: "eye"), for: .normal)
        reveal.accessibilityLabel = CWL("显示密码")
        reveal.addAction(UIAction { [weak password, weak reveal] _ in
            guard let password, let reveal else { return }
            password.isSecureTextEntry.toggle()
            reveal.setImage(UIImage(systemName: password.isSecureTextEntry ? "eye" : "eye.slash"), for: .normal)
            reveal.accessibilityLabel = password.isSecureTextEntry ? CWL("显示密码") : CWL("隐藏密码")
        }, for: .touchUpInside)
        password.rightView = reveal
        password.rightViewMode = .always
        open.isOn = preset?.isOpen ?? false
        for field in [name, password, channel] {
            field.returnKeyType = .done
            field.addTarget(field, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        }
        let form = UUID()
        var draftActive = true
        var draftTouched = false
        var loading = preset != nil && !open.isOn
        weak var editor: SettingsPageController?
        func commit(connect: Bool) {
            guard let controller = editor, draftActive, !loading,
                  self.connectionSettingsEditable, !self.wifiAddSavePending,
                  !self.wifiPasswordReadPending, !self.wifiJoinPending else { return }
            controller.view.endEditing(true)
            let ssid = name.text ?? "", isOpen = open.isOn
            let secret = isOpen ? "" : (password.text ?? "")
            let channelText = channel.text ?? ""
            guard !ssid.isEmpty, ssid.utf8.count <= 32,
                  let validatedChannel = channelText.isEmpty ? UInt8(36) : UInt8(channelText),
                  (1...196).contains(validatedChannel), isOpen || (8...63).contains(secret.utf8.count) else {
                self.alert(CWL("Wi-Fi 未保存"), CWL("请输入有效的 Wi-Fi 名称、密码和兼容信道。"))
                return
            }
            self.wifiAddSavePending = true
            controller.reload()
            self.wifiAddSaveQueue.async { [weak self, weak controller] in
                let result: Result<Bool, Error> = Result {
                    try WiFiCredentials.save(secret, for: ssid)
                    return WiFiCredentials.isTemporary(for: ssid)
                }
                DispatchQueue.main.async { [weak self, weak controller] in
                    guard let self else { return }
                    self.wifiAddSavePending = false
                    switch result {
                    case .success(let temporary):
                        let select = preset == nil || connect || WiFiPresetStore.selected()?.ssid == ssid
                        WiFiPresetStore.upsert(ssid: ssid, channel: validatedChannel, isOpen: isOpen, selectAfterSave: select)
                        if select {
                            self.ssidField.text = ssid; self.passwordField.text = secret
                            self.channelField.text = String(validatedChannel)
                            self.openNetworkSwitch.isOn = isOpen; self.passwordLoadedForSSID = ssid
                        }
                        self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已保存 Wi-Fi 预设“{1}”", [ssid])
                        self.refreshNetworkSummary()
                        if let controller, self.settingsNavigation?.topViewController === controller {
                            if connect, UIApplication.shared.applicationState == .active {
                                self.activeWiFiForm = form
                                self.joinConfiguredWiFi()
                                controller.reload()
                            } else { controller.navigationController?.popViewController(animated: true) }
                        }
                        if temporary { self.alert(CWL("Wi-Fi 密码仅本次使用"), WiFiCredentials.temporaryNotice) }
                    case .failure(let error):
                        self.alert(CWL("Wi-Fi 未保存"), error.localizedDescription)
                    }
                    self.reloadVisibleSettings()
                }
            }
        }
        let controller = page(preset?.ssid ?? CWL("添加 Wi-Fi")) { [weak self] in
            guard let self else { return [] }
            let editable = self.connectionSettingsEditable && !loading && !self.wifiAddSavePending && !self.wifiJoinPending
            var fields: [SettingsRow] = [
                .field(CWL("Wi-Fi 名称"), name),
                .control(CWL("开放网络（无密码）"), open)
            ]
            if !open.isOn { fields.append(.field(CWL("密码"), password)); password.clearButtonMode = .never }
            fields.append(.field(CWL("兼容信道"), channel, placeholder: "36"))
            name.isEnabled = preset == nil && editable
            password.isEnabled = editable; channel.isEnabled = editable; open.isEnabled = editable
            var sections = [SettingsSection(footer: CWL("兼容信道通常保持 36。"), fields)]
            sections.append(SettingsSection([.action(preset == nil ? CWL("添加") : CWL("保存")) { commit(connect: false) }.enabledWhen { editable }]))
            if let preset {
                sections.append(SettingsSection([.action(CWL("连接此 Wi-Fi"), icon: ("wifi", .systemBlue)) { commit(connect: true) }.enabledWhen { editable }]))
                sections.append(SettingsSection([.action(CWL("删除此网络"), destructive: true) { [weak self] in
                    guard let self, let controller = editor else { return }
                    let confirmation = UIAlertController(title: CWL("删除“{1}”？", [preset.ssid]), message: CWL("删除后无法撤销。"), preferredStyle: .alert)
                    confirmation.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    confirmation.addAction(UIAlertAction(title: CWL("删除"), style: .destructive) { [weak self, weak controller] _ in
                        self?.deleteWiFiPreset(preset.ssid) { [weak controller] deleted in
                            guard deleted, let controller,
                                  controller.navigationController?.topViewController === controller else { return }
                            controller.navigationController?.popViewController(animated: true)
                        }
                    })
                    controller.present(confirmation, animated: true)
                }.enabledWhen { editable }]))
            }
            if loading { sections.append(SettingsSection([.info(CWL("密码"), CWL("请稍候"))])) }
            if self.passwordStatus.text?.isEmpty == false, self.activeWiFiForm == form {
                sections.append(SettingsSection([.note(self.passwordStatus)]))
            }
            return sections
        }
        editor = controller
        for field in [name, password, channel] {
            field.addAction(UIAction { _ in draftTouched = true }, for: .editingChanged)
            field.addAction(UIAction { _ in draftTouched = true }, for: .editingDidBegin)
        }
        open.addAction(UIAction { [weak controller] _ in
            draftTouched = true
            controller?.view.endEditing(true)
            controller?.reload()
        }, for: .valueChanged)
        controller.onAppear = { [weak self, weak controller] in
            guard let self, let controller else { return }
            controller.onAppear = nil
            if let preset, loading {
                self.wifiAddSaveQueue.async {
                    let result = Result { try WiFiCredentials.password(for: preset.ssid) }
                    DispatchQueue.main.async { [weak self, weak controller] in
                        guard let self, let controller, draftActive else { return }
                        loading = false
                        if case .success(let secret) = result { password.text = secret ?? "" }
                        else { self.alert(CWL("Wi-Fi 未保存"), CWL("无法读取已保存的密码，请重新输入。")) }
                        controller.reload()
                    }
                }
            } else if preset == nil {
                self.detectDraftWiFiName { [weak self, weak controller] ssid in
                    guard let self, let controller, self.settingsNavigation?.topViewController === controller, draftActive, !draftTouched, let ssid, !ssid.isEmpty, ssid.utf8.count <= 32 else { return }
                    name.text = ssid
                    if let saved = WiFiPresetStore.presets().first(where: { $0.ssid == ssid }) { channel.text = String(saved.channel) }
                }
            }
        }
        controller.onLeave = { [weak self, weak controller] in
            guard let self, let controller else { return }
            if let navigation = controller.navigationController,
               navigation.viewControllers.contains(where: { $0 === controller }), !navigation.isBeingDismissed { return }
            draftActive = false
            password.text = nil
            self.wifiDraftPermissionCompletion = nil
            if self.activeWiFiForm == form { self.activeWiFiForm = nil }
        }
        return controller
    }

    private func wifiForm() -> SettingsPageController {
        let editable = !running && !waitingForNetwork
        let form = UUID()
        wifiDeferredExitReadID = nil
        activeWiFiForm = form
        let controller = page(CWL("Wi-Fi 网络")) { [unowned self] in
            if self.wifiAddSavePending {
                return [SettingsSection([.info(CWL("正在保存 Wi-Fi"), CWL("请稍候"))])]
            }
            var current: [SettingsRow] = []
            if canDetectWiFiName && editable {
                current.append(.action(CWL("读取当前 Wi-Fi"), icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                    guard !self.running, !self.waitingForNetwork else { return }
                    self.detectNetwork()
                })
            }
            if editable {
                current.append(.action(CWL("连接此 Wi-Fi"), icon: ("wifi", .systemBlue)) { [unowned self] in
                    self.joinConfiguredWiFi()
                })
            }
            var fields: [SettingsRow] = []
            if modeControl.selectedSegmentIndex == 0 {
                fields.append(.field(CWL("本机 IP 地址"), ipField))
            }
            fields += [
                .field(CWL("Wi-Fi 名称"), ssidField),
                .field(CWL("密码"), passwordField, placeholder: CWL("开放网络留空")),
                .control(CWL("开放网络（无密码）"), openNetworkSwitch),
                .field(CWL("兼容信道"), channelField, placeholder: "36")
            ]
            var sections: [SettingsSection] = self.wifiPresetSections(inline: true)
            if !current.isEmpty { sections.append(SettingsSection(current)) }
            sections.append(SettingsSection(footer: editingLockedFooter ?? CWL("返回自动保存。同名网络会更新原预设，兼容信道通常保持 36。"), fields))
            if editable, passwordStatus.text?.isEmpty == false { sections.append(SettingsSection([.note(passwordStatus)])) }
            return sections
        }
        controller.onAppear = { [weak self] in
            self?.wifiDeferredExitReadID = nil
            self?.activeWiFiForm = form
        }
        controller.onLeave = { [weak self, weak controller] in
            guard let self, let controller, self.activeWiFiForm == form else { return }
            // A pushed child or temporary presentation is not an exit from this form.
            if let navigation = controller.navigationController,
               navigation.viewControllers.contains(where: { $0 === controller }),
               !navigation.isBeingDismissed { return }
            self.activeWiFiForm = nil
            self.awaitingNetworkPermission = false
            guard editable, !self.running, !self.waitingForNetwork, !self.wifiAddSavePending else { return }
            if let readID = self.wifiPasswordReadID {
                self.wifiDeferredExitReadID = readID
                return
            }
            let ssid = self.ssidField.text ?? ""
            let secret = self.passwordField.text ?? ""
            let channelText = self.channelField.text ?? ""
            let isOpen = self.openNetworkSwitch.isOn
            guard !ssid.isEmpty else { return }
            let validatedChannel = channelText.isEmpty ? UInt8(36) : UInt8(channelText)
            guard ssid.utf8.count <= 32, let validatedChannel, (1...196).contains(validatedChannel),
                  isOpen || (8...63).contains(secret.utf8.count) else {
                self.passwordStatus.text = CWL("请输入有效的 Wi-Fi 名称、密码和兼容信道。")
                DispatchQueue.main.async { [weak self] in
                    self?.alert(CWL("Wi-Fi 未保存"), CWL("请输入有效的 Wi-Fi 名称、密码和兼容信道。"))
                }
                return
            }
            // Share the add transaction's pending guard and serial credential queue.
            self.wifiAddSavePending = true
            let savedPassword = isOpen ? "" : secret
            DispatchQueue.main.async { [weak self] in self?.reloadVisibleSettings() }
            self.wifiAddSaveQueue.async { [weak self] in
                let result: Result<Bool, Error> = Result {
                    try WiFiCredentials.save(savedPassword, for: ssid)
                    return WiFiCredentials.isTemporary(for: ssid)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.wifiAddSavePending = false
                    switch result {
                    case .success(let temporary):
                        WiFiPresetStore.upsert(ssid: ssid, channel: validatedChannel, isOpen: isOpen)
                        self.passwordLoadedForSSID = ssid
                        self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已保存 Wi-Fi 预设“{1}”", [ssid])
                    case .failure(let error):
                        // Keep the edited draft available for retry; persisted metadata is untouched.
                        self.passwordStatus.text = CWL("保存 Wi-Fi 预设失败：{1}", [error.localizedDescription])
                    }
                    self.refreshNetworkSummary()
                    self.refreshWiFiPresetMenu()
                    switch result {
                    case .success(let temporary) where temporary:
                        self.alert(CWL("Wi-Fi 密码仅本次使用"), WiFiCredentials.temporaryNotice)
                    case .failure(let error):
                        self.alert(CWL("Wi-Fi 未保存"), error.localizedDescription)
                    default: break
                    }
                }
            }
        }
        return controller
    }

    // The add page owns its controls; never move live controls out of the parent table.
    private func addWiFiPage() -> SettingsPageController {
        let name = UITextField(), password = UITextField(), channel = UITextField()
        let open = UISwitch()
        channel.text = "36"; channel.keyboardType = .numberPad
        password.isSecureTextEntry = true; password.textContentType = .password
        for field in [name, password, channel] {
            field.returnKeyType = .done
            field.addTarget(field, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        }
        // Suppress the parent leave handler while pushing this draft, not its saved values.
        activeWiFiForm = nil
        awaitingNetworkPermission = false
        let controller = page(CWL("添加 Wi-Fi")) {
            [SettingsSection(footer: CWL("返回自动保存。同名网络会更新原预设，兼容信道通常保持 36。"), [
                .field(CWL("Wi-Fi 名称"), name),
                .field(CWL("密码"), password, placeholder: CWL("开放网络留空")),
                .control(CWL("开放网络（无密码）"), open),
                .field(CWL("兼容信道"), channel, placeholder: "36")
            ])]
        }
        var draftActive = true
        var draftEdited = false
        var draftTouched = false
        for field in [name, password, channel] {
            field.addAction(UIAction { _ in draftTouched = true }, for: .editingDidBegin)
            field.addAction(UIAction { _ in draftTouched = true; draftEdited = true }, for: .editingChanged)
        }
        open.addAction(UIAction { _ in draftTouched = true; draftEdited = true }, for: .valueChanged)
        controller.onAppear = { [weak self, weak controller] in
            guard let self, let controller else { return }
            controller.onAppear = nil
            self.detectDraftWiFiName { [weak self, weak controller] ssid in
                guard let self, let controller, draftActive, !draftTouched,
                      self.settingsNavigation?.topViewController === controller,
                      !self.running, !self.waitingForNetwork, !self.wifiAddSavePending,
                      let ssid, !ssid.isEmpty, ssid.utf8.count <= 32 else {
                    return
                }
                // R254: only the network name may be suggested. Never read, fill,
                // clear, or toggle saved credentials/open-network state here.
                name.text = ssid
                if let preset = WiFiPresetStore.presets().first(where: { $0.ssid == ssid }) {
                    channel.text = String(preset.channel)
                }
            }
        }
        controller.onLeave = { [weak self, weak controller] in
            guard let self, let controller else { return }
            // Ignore temporary disappearance (system dialogs, cancelled interactive pop).
            if let navigation = controller.navigationController,
               navigation.viewControllers.contains(where: { $0 === controller }),
               !navigation.isBeingDismissed { return }
            controller.onLeave = nil
            draftActive = false
            self.wifiDraftPermissionCompletion = nil
            // Preserve return-to-save for a complete known network; an untouched,
            // incomplete new draft must not raise an error or overwrite a preset.
            // An untouched SSID suggestion is not a save request. Only explicit edits save.
            guard draftEdited else { return }
            let ssid = name.text ?? "", secret = password.text ?? ""
            let channelText = channel.text ?? "", isOpen = open.isOn
            guard !ssid.isEmpty, !self.running, !self.waitingForNetwork else { return }
            guard !self.wifiAddSavePending else { return }
            let validatedChannel = channelText.isEmpty ? UInt8(36) : UInt8(channelText)
            guard ssid.utf8.count <= 32, let validatedChannel, (1...196).contains(validatedChannel),
                  isOpen || (8...63).contains(secret.utf8.count) else {
                DispatchQueue.main.async { [weak self] in
                    self?.alert(CWL("Wi-Fi 未保存"), CWL("请输入有效的 Wi-Fi 名称、密码和兼容信道。"))
                }
                return
            }
            // Reserve the transaction before returning from the navigation callback.
            if self.wifiPasswordReadPending {
                self.wifiPasswordReadID = nil
                self.wifiDeferredExitReadID = nil
                self.passwordLoadedForSSID = nil
            }
            self.wifiAddSavePending = true
            let savedPassword = isOpen ? "" : secret
            DispatchQueue.main.async { [weak self] in self?.reloadVisibleSettings() }
            self.wifiAddSaveQueue.async { [weak self] in
                let result: Result<Bool, Error> = Result {
                    try WiFiCredentials.save(savedPassword, for: ssid)
                    return WiFiCredentials.isTemporary(for: ssid)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.wifiAddSavePending = false
                    switch result {
                    case .success(let temporary):
                        WiFiPresetStore.upsert(ssid: ssid, channel: validatedChannel, isOpen: isOpen)
                        self.ssidField.text = ssid; self.passwordField.text = savedPassword
                        self.channelField.text = String(validatedChannel)
                        self.openNetworkSwitch.isOn = isOpen; self.passwordLoadedForSSID = ssid
                        self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已保存 Wi-Fi 预设“{1}”", [ssid])
                    case .failure(let error):
                        if self.passwordLoadedForSSID == nil { self.loadWiFiPassword() }
                        // No shared fields or preset metadata were changed before success.
                        self.passwordStatus.text = CWL("保存 Wi-Fi 预设失败：{1}", [error.localizedDescription])
                    }
                    self.refreshNetworkSummary()
                    self.refreshWiFiPresetMenu()
                    switch result {
                    case .success(let temporary) where temporary:
                        self.alert(CWL("Wi-Fi 密码仅本次使用"), WiFiCredentials.temporaryNotice)
                    case .failure(let error):
                        self.alert(CWL("Wi-Fi 未保存"), error.localizedDescription)
                    default: break
                    }
                }
            }
        }
        return controller
    }

    /// Select, edit or remove a saved Wi-Fi preset.
    fileprivate func presetsPage() -> SettingsPageController {
        wifiListPage()
    }

    private func wifiPresetSections(inline: Bool) -> [SettingsSection] {
        if wifiAddSavePending { return [SettingsSection([.info(CWL("正在保存 Wi-Fi"), CWL("请稍候"))])] }
        let editable = !running && !waitingForNetwork
        var rows = WiFiPresetStore.presets().map { preset in
            var row = SettingsRow.action(preset.ssid, icon: ("wifi", .systemBlue)) { [unowned self] in
                guard !self.running, !self.waitingForNetwork, !self.wifiAddSavePending, !self.wifiPasswordReadPending else { return }
                self.view.endEditing(true)
                self.settingsNavigation?.view.endEditing(true)
                guard !self.wifiPasswordReadPending else { return }
                if let selected = WiFiPresetStore.selected(), selected.ssid != preset.ssid,
                   !(self.ssidField.text ?? "").isEmpty {
                    self.saveCurrentWiFiPreset { [weak self] saved in
                        guard let self else { return }
                        guard saved else {
                            self.alert(CWL("Wi-Fi 未保存"), self.passwordStatus.text ?? "")
                            return
                        }
                        guard !self.running, !self.waitingForNetwork,
                              WiFiPresetStore.selected()?.ssid == self.ssidField.text else { return }
                        self.applyWiFiPreset(preset)
                    }
                    self.reloadVisibleSettings()
                    return
                }
                self.applyWiFiPreset(preset)
            }
            if preset.isOpen { row.subtitle = { CWL("开放网络") } }
            row.checked = { WiFiPresetStore.selected()?.ssid == preset.ssid }
            if editable {
                row.onDelete = { [unowned self] in
                    guard !self.running, !self.waitingForNetwork, !self.wifiAddSavePending, !self.wifiPasswordReadPending else { return }
                    self.deleteWiFiPreset(preset.ssid)
                }
            }
            return row.enabledWhen { [weak self] in self?.connectionSettingsEditable == true }
        }
        if editable {
            if !inline { rows.append(.page(CWL("编辑当前预设"), icon: ("pencil", .systemBlue)) { [unowned self] in self.wifiPage() }) }
            rows.append(.page(CWL("添加 Wi-Fi"), icon: ("plus", .systemGreen)) { [unowned self] in
                return self.addWiFiPage()
            })
        }
        return [SettingsSection(CWL("Wi-Fi 预设"), footer: editable ? CWL("轻点选用，左滑后确认删除。") : editingLockedFooter, rows)]
    }

    // MARK: 输出方式

    fileprivate func headUnitPage() -> SettingsPageController {
        page(CWL("输出设置")) { [unowned self] in
            switch outputMode {
            case .browser: return browserOutputSections()
            case .carLife: return carLifeOutputSections()
            case .airPlay: return airPlayOutputSections()
            case .tailing: return tailingOutputSections()
            case .zeeho, .zeehoSEPlus, .zeehoAE2:
                let name = outputMode == .zeehoAE2 ? "极核 AE2 Pro 5 寸" : outputMode == .zeehoSEPlus ? "极核 AE4 SE+ 升级版 5/5.5 寸" : CWL("极核 AE4 MAX2+ 6.2 寸")
                var rows: [SettingsRow] = []
                rows.append(.control("自动查找仪表 IP", icon: ("network", .systemBlue), outputMode == .zeehoSEPlus ? zeehoSEPlusAutomaticSwitch : zeeho62AutomaticSwitch))
                if outputMode == .zeehoSEPlus {
                    rows.append(.control("仪表目标帧率", icon: ("gauge.with.dots.needle.67percent", .systemOrange), zeehoSEPlusFrameRateControl))
                    rows.append(.control("CarPlay 画面", icon: ("aspectratio", .systemBlue), zeehoSEPlusCanvasControl))
                    rows.append(.control("视频发送方式", icon: ("film", .systemIndigo), zeehoSEPlusVideoModeControl))
                    rows.append(.info("当前发送方式", selectedZeehoVideoMode.title))
                    rows.append(.info(CWL("使用说明"), "全宽适合本机 1600×770 仪表。直传兼容性待实测，黑屏时改回兼容转码。25 FPS 自动使用转码。锁屏时暂停手机预览，后台保持默认开启。"))
                }
                if usesAutomaticZeehoAddress {
                    rows.append(.info("仪表 IP", "连接时自动匹配，结果见日志"))
                } else {
                    rows.append(.field(CWL("仪表 IP 地址"), activeZeehoAddressField, placeholder: "192.168.0.1"))
                }
                return [SettingsSection(name, footer: CWL("让 iPhone 加入仪表 Wi-Fi，确认当前网络。结束其他投屏，打开仪表投屏后启动 CarPlay。声音由 iPhone 或蓝牙输出。"), rows)]
            case .cfmoto5, .cfmoto62:
                return [SettingsSection(headUnitOutput.selectedTitle, footer: "iPhone 加入春风仪表 Wi-Fi 并开启仪表投屏，TCP 10920/10921/10922，探测 10930。留空 IP 时尝试同网段 .1，失败请填写实际仪表 IP。", [
                    .field(CWL("仪表 IP 地址"), cfmotoAddressField, placeholder: "留空尝试 .1")
                ])]
            case .ninebot, .ninebotSeven, .ninebot43:
                let fiveInch = outputMode == .ninebot
                let startup = fiveInch
                    ? CWL("iPhone 连上仪表 Wi-Fi，确认当前网络，在 DerPlay 启动 CarPlay。")
                    : Self.ninebotOfficialInstructions
                let keepOfficialApp = fiveInch
                    ? CWL("没有画面时，保持 DerPlay 运行，再到九号出行开启投屏导航。仪表出画后，可尝试从多任务界面划掉九号出行；若仪表随之退出投屏，则该型号需要保留官方会话。")
                    : CWL("九号出行必须保留在后台，不能从多任务界面划掉。DerPlay 默认支持后台运行，但仍受 iOS 系统限制。")
                var instructions: [SettingsRow] = [
                    .guide(CWL("启动顺序"), icon: ("play.circle", .systemBlue), startup),
                    .guide(fiveInch ? CWL("没有画面时") : CWL("九号出行需保留后台"),
                           icon: ("info.circle", .systemBlue), keepOfficialApp)
                ]
                if fiveInch {
                    instructions.append(.guide(CWL("端口被占用"), icon: ("exclamationmark.triangle", .systemOrange),
                        CWL("若提示 UDP 5012 被占用，先停止 DerPlay，退出九号出行投屏导航及其他投屏 App，再按上面的顺序重试。")))
                }
                return [
                    SettingsSection(headUnitOutput.selectedTitle, [
                        .field(CWL("仪表 IP 地址"), activeNinebotAddressField, placeholder: outputMode == .ninebot43 ? "192.168.169.1" : "192.168.1.1")
                    ]),
                    SettingsSection(CWL("使用说明"), instructions)
                ]
            }
        }
    }

    private func airPlayOutputSections() -> [SettingsSection] {
        [
            SettingsSection(CWL("AirPlay（实验）"), footer: CWL("在首页选择 AirPlay 设备。画面有缓冲，触控在 iPhone 上操作，声音沿用 iPhone 或车机蓝牙。"), [
                .field(CWL("播放端口"), videoOutputPortField)
            ])
        ]
    }

    private func prepareExternalOutput(configuration: ReceiverConfiguration) {
        if configuration.zeehoAddress != nil { updateZeehoStatus(CWL("正在连接极核仪表…")) }
        if configuration.cfmotoProfile != nil { updateCfmotoStatus("正在推流到春风仪表…") }
        if configuration.ninebotAddress != nil { updateNinebotStatus(CWL("正在连接九号仪表…")) }
        if configuration.tailingAddress != nil { updateTailingStatus(CWL("正在连接台铃仪表…")) }
        if configuration.carLifeEnabled {
            updateCarLifeStatus(CWL("正在等待车机连接…"))
        }
        guard let id = configuration.airPlayStreamID, let port = configuration.videoOutputPort else { return }
        airPlayStreamID = id
        airPlayStreamURL = URL(string: "http://\(configuration.address):\(port)/airplay/\(id.uuidString)/master.m3u8")
        updateAirPlayStatus(CWL("正在准备直播画面…"))
    }

    private var airPlaySourceIsStale: Bool {
        guard let last = airPlayLastVideoAt else { return false }
        return ProcessInfo.processInfo.systemUptime - last >= 10
    }

    private func retryAirPlayTransport() {
        guard running, outputMode == .airPlay else { return }
        receiver.requestKeyFrame(reason: "AirPlay manual recovery")
        airPlayRecoveryCount = 0
        airPlayLastRecoveryAt = nil
        airPlayTransportRecovery.reset()
        startAirPlayTransport()
    }

    private func startAirPlayTransport() {
        guard running, outputMode == .airPlay, airPlayReady, let url = airPlayStreamURL else { return }
        // Invalidate queued observations before retiring the previous player.
        airPlayItemObservation?.invalidate()
        airPlayItemObservation = nil
        airPlayRouteObservation?.invalidate()
        airPlayRouteObservation = nil
        airPlayTimeObservation?.invalidate()
        airPlayTimeObservation = nil
        let previous = airPlayPlayer
        airPlayPlayer = nil
        previous?.pause()
        previous?.allowsExternalPlayback = false
        previous?.replaceCurrentItem(with: nil)
        let player = AVPlayer()
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        airPlayPlayer = player
        airPlayRouteObservation = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self, weak player] _, _ in
            DispatchQueue.main.async { [weak self, weak player] in
                guard let self, let player, self.airPlayPlayer === player else { return }
                self.refreshAirPlayPlaybackStatus()
            }
        }
        resetAirPlayProgress()
        airPlayBufferTelemetry.reset()
        airPlayWaitingSince = nil
        startAirPlayHealthTimerIfNeeded()
        airPlayDiagnostic = ""
        airPlayTimeObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self, weak player] _, _ in
            DispatchQueue.main.async { [weak self, weak player] in
                guard let self, let player, self.airPlayPlayer === player else { return }
                self.refreshAirPlayPlaybackStatus()
            }
        }
        installAirPlayItem(url: url, on: player, reason: "initial stream")
    }

    /// Reloads only the HLS item. The AVPlayer instance and the user's selected
    /// AirPlay route are kept intact; route selection is never automated here.
    private func installAirPlayItem(url: URL, on player: AVPlayer, reason: String) {
        guard airPlayPlayer === player, running, outputMode == .airPlay else { return }
        airPlayItemObservation?.invalidate()
        airPlayItemObservation = nil
        resetAirPlayProgress()
        airPlayBufferTelemetry.reset()
        airPlayWaitingSince = nil
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 3
        airPlayItemObservation = item.observe(\.status, options: [.new]) { [weak self, weak item, weak player] _, _ in
            DispatchQueue.main.async { [weak self, weak item, weak player] in
                guard let self, let item, let player,
                      self.airPlayPlayer === player, player.currentItem === item else { return }
                self.refreshAirPlayPlaybackStatus()
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        log("AirPlay HLS item installed (\(reason)); preferred forward buffer=3s")
        refreshAirPlayPlaybackStatus()
    }

    @objc private func airPlayAudioRouteChanged(_ notification: Notification) {
        // Capture the event's previous route before dispatching to the UI queue.
        // Log only port types, not device identifiers. This is observation, not routing.
        let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
        let previous = (notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?
            .outputs.map { $0.portType.rawValue }.joined(separator: ",") ?? "unknown"
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let session = AVAudioSession.sharedInstance()
            if self.audioPickerPresented, let reason,
               let change = AVAudioSession.RouteChangeReason(rawValue: reason),
               [.oldDeviceUnavailable, .newDeviceAvailable, .categoryChange, .noSuitableRouteForCategory].contains(change) {
                self.audioPickerTopologyChanged = true
            }
            let current = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
            self.log("R231 audio route event: reason=\(reason.map { String($0) } ?? "unknown") previous=\(previous) observedCurrent=\(current) category=\(session.category.rawValue) mode=\(session.mode.rawValue) running=\(self.running)")
            self.refreshAirPlayPlaybackStatus()
            self.log("当前声音路由：\(self.audioRouteDescription)")
            self.reloadVisibleSettings()
        }
    }

    private func resetAirPlayProgress() {
        airPlayTimelineTelemetry.reset()
        airPlayProgressAnchor = nil
        airPlayTimelineStalled = false
    }

    private func airPlayBufferedAheadSeconds(item: AVPlayerItem, player: AVPlayer) -> Double? {
        let current = player.currentTime().seconds
        guard current.isFinite else { return nil }
        return item.loadedTimeRanges.compactMap { value -> Double? in
            let range = value.timeRangeValue
            let start = range.start.seconds
            let end = CMTimeRangeGetEnd(range).seconds
            guard start.isFinite, end.isFinite, end >= current, start <= current + 0.5 else { return nil }
            return max(0, end - current)
        }.max()
    }

    private func refreshAirPlayPlaybackStatus() {
        guard UIApplication.shared.applicationState == .active,
              running, outputMode == .airPlay, airPlayReady, let player = airPlayPlayer,
              let item = player.currentItem else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { "\($0.portType.rawValue)/\($0.portName)" }.joined(separator: ", ")
        let error = item.error as NSError?
        let errorDetail = error.map { "\($0.domain)(\($0.code)) \($0.localizedDescription)" } ?? "–"
        let diagnostic = CWL("AirPlay 播放器：item={1} time={2} 外部视频={3} 路由={4} 等待={5} 错误={6}", [String(describing: item.status.rawValue), String(describing: player.timeControlStatus.rawValue), String(describing: player.isExternalPlaybackActive), String(describing: outputs), String(describing: player.reasonForWaitingToPlay?.rawValue ?? "–"), String(describing: errorDetail)])
        if diagnostic != airPlayDiagnostic { airPlayDiagnostic = diagnostic; log(diagnostic) }
        // A selected audio route is not proof of external video playback.
        // Do not accumulate a video buffering timeout before external playback starts.
        let hasAirPlayRoute = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
        guard player.isExternalPlaybackActive else {
            resetAirPlayProgress()
            airPlayWaitingSince = nil
            airPlayRetryButton.isHidden = true
            updateAirPlayStatus(hasAirPlayRoute ? CWL("正在连接 AirPlay…") : CWL("请选择 AirPlay 设备"))
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let bufferedAhead = airPlayBufferedAheadSeconds(item: item, player: player)
        let bufferSnapshot = DerPlayAirPlayBufferTelemetry.Snapshot(
            isEmpty: item.isPlaybackBufferEmpty,
            likelyToKeepUp: item.isPlaybackLikelyToKeepUp,
            isFull: item.isPlaybackBufferFull,
            bufferedAheadSeconds: bufferedAhead
        )
        if airPlayBufferTelemetry.shouldLog(bufferSnapshot, at: now) {
            let ahead = bufferSnapshot.bufferedAheadBucket.map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double($0) / 2) } ?? "unknown"
            let seekableRanges = item.seekableTimeRanges.map { value -> (start: Double, end: Double) in
                let range = value.timeRangeValue
                return (range.start.seconds, CMTimeRangeGetEnd(range).seconds)
            }
            let liveLag = DerPlayAirPlayLiveEdge.lagSeconds(position: player.currentTime().seconds, ranges: seekableRanges)
            let lag = liveLag.map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "unknown"
            log("AirPlay buffer telemetry: empty=\(bufferSnapshot.isEmpty) likelyToKeepUp=\(bufferSnapshot.likelyToKeepUp) full=\(bufferSnapshot.isFull) ahead≈\(ahead)s localSeekableEdgeLag=\(lag)s")
        }
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            if airPlayWaitingSince == nil { airPlayWaitingSince = now }
        } else { airPlayWaitingSince = nil }
        let prolongedWait = airPlayWaitingSince.map { now - $0 >= 10 } ?? false
        // AVPlayer's clock is evidence of local playback progress, not TV rendering.
        let position = player.currentTime().seconds
        if UIApplication.shared.applicationState == .active, item.status == .readyToPlay,
           player.timeControlStatus == .playing, position.isFinite {
            if let jump = airPlayTimelineTelemetry.sample(position: position, at: now, rate: Double(player.rate)) {
                log("AirPlay local timeline jump: \(jump.rawValue) position=\(position)s")
            }
            if let anchor = airPlayProgressAnchor, now - anchor.uptime <= 60,
               abs(position - anchor.position) < 0.05 {
                if now - anchor.uptime >= 10, !airPlayTimelineStalled {
                    airPlayTimelineStalled = true
                    log("AirPlay player clock stalled >= 10s")
                }
            } else {
                if airPlayTimelineStalled { log("AirPlay player clock advanced or reset") }
                airPlayTimelineStalled = false
                airPlayProgressAnchor = (position, now)
            }
        } else { resetAirPlayProgress() }
        let sourceStale = airPlaySourceIsStale
        if sourceStale != airPlaySourceWasStale {
            airPlaySourceWasStale = sourceStale
            log(sourceStale ? "AirPlay source idle >= 10s (not proof of disconnect)" : "AirPlay source frames resumed")
        }
        let paused = item.status == .readyToPlay && player.timeControlStatus == .paused
        airPlayRetryButton.isHidden = item.status != .failed && !prolongedWait && !paused && !airPlayTimelineStalled
        // Only recover a prolonged external buffering state, never an explicit pause.
        if prolongedWait || airPlayTimelineStalled, item.status != .failed, UIApplication.shared.applicationState == .active,
           airPlayRecoveryCount < 2, airPlayLastRecoveryAt.map({ now - $0 >= 15 }) ?? true {
            airPlayRecoveryCount += 1
            airPlayLastRecoveryAt = now
            receiver.requestKeyFrame(reason: "AirPlay buffering recovery")
            log("AirPlay buffering recovery attempt \(airPlayRecoveryCount)/2")
        }
        // After keyframe requests have been exhausted, a fresh upstream source
        // plus a failed/stalled HLS item may justify reloading that item. Never
        // do this while backgrounded, while explicitly paused, or with stale source.
        let sourceFramesAreFresh = airPlayLastVideoAt.map { now - $0 < 10 } ?? false
        let mayReloadAfterKeyframes = (prolongedWait || airPlayTimelineStalled)
            && airPlayRecoveryCount >= 2
            && (airPlayLastRecoveryAt.map { now - $0 >= 15 } ?? false)
        let reloadAction = airPlayTransportRecovery.evaluate(
            at: now,
            appIsActive: UIApplication.shared.applicationState == .active,
            externalPlaybackIsActive: player.isExternalPlaybackActive,
            sourceFramesAreFresh: sourceFramesAreFresh,
            itemFailed: item.status == .failed,
            playbackWaitIsProlonged: mayReloadAfterKeyframes,
            timelineIsStalled: mayReloadAfterKeyframes,
            explicitlyPaused: item.status == .readyToPlay && player.timeControlStatus == .paused
        )
        switch reloadAction {
        case .none:
            break
        case .reloadCurrentItem(let attempt):
            guard let url = airPlayStreamURL else { break }
            log("AirPlay HLS item recovery attempt \(attempt)/2; source frames are fresh")
            installAirPlayItem(url: url, on: player, reason: "bounded recovery \(attempt)/2")
            return
        case .exhausted:
            log("AirPlay HLS item recovery exhausted; waiting for manual retry")
        }
        if item.status == .failed {
            updateAirPlayStatus(CWL("AirPlay 画面加载失败，可以重试。"))
            return
        }
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            updateAirPlayStatus(prolongedWait ? CWL("AirPlay 缓冲时间较长，可以重试。") : CWL("AirPlay 正在缓冲画面…"))
            return
        }
        if airPlayTimelineStalled {
            updateAirPlayStatus(CWL("AirPlay 播放时间未推进，可以重试。"))
            return
        }
        if paused {
            updateAirPlayStatus(CWL("AirPlay 已暂停，可以重试。"))
            return
        }
        guard item.status == .readyToPlay, player.timeControlStatus == .playing else {
            updateAirPlayStatus(CWL("AirPlay 正在缓冲画面…"))
            return
        }
        let defaults = UserDefaults.standard
        if player.isExternalPlaybackActive {
            let route = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }
            if let name = route?.portName, !name.isEmpty {
                defaults.set(name, forKey: Self.lastAirPlayDeviceKey)
                updateAirPlayStatus(CWL("正在投放到 {1}", [String(describing: name)]))
            } else {
                updateAirPlayStatus(CWL("正在通过 AirPlay 投放"))
            }
        } else if let previous = defaults.string(forKey: Self.lastAirPlayDeviceKey) {
            updateAirPlayStatus(CWL("上次设备：{1}", [String(describing: previous)]))
        } else {
            updateAirPlayStatus(CWL("画面已就绪，可选择设备。"))
        }
    }

    private func tailingOutputSections() -> [SettingsSection] {
        [
            SettingsSection(CWL("台铃 4.3 寸"), footer: CWL("适用于 TL-DASH-V2 仪表。iPhone 加入仪表 Wi-Fi，在「Wi-Fi 网络」填写该网络信息；开启仪表投屏后启动 CarPlay。请先退出其他投屏 App。"), [
                .field(CWL("仪表 IP 地址"), tailingAddressField, placeholder: "192.168.1.1")
            ]),
            SettingsSection(footer: CWL("仪表输出固定为 480×272、JPEG，最高 20 FPS。本机 CarPlay 使用 H.264、960×544、30 FPS。声音由 iPhone／蓝牙输出；仪表不回传触控。"), [])
        ]
    }

    private func carLifeOutputSections() -> [SettingsSection] {
        [
            SettingsSection("CarLife", footer: CWL("车机与 iPhone 连同一个 Wi-Fi，打开车机上的 CarLife 后启动 CarPlay。使用 H.264，最高 1080p、30 FPS。"), [
                .field(CWL("车机 IP 地址"), carLifeAddressField, placeholder: CWL("留空自动发现"), icon: ("network", .systemBlue))
            ])
        ]
    }

    private func browserOutputSections() -> [SettingsSection] {
        let browser = SettingsSection(footer: videoOutputSwitch.isOn ? nil : CWL("开启后，同一局域网的浏览器可以查看并触控 CarPlay。"), [
            .control(CWL("局域网接收页"), icon: ("globe", .systemTeal), videoOutputSwitch)
        ])
        guard videoOutputSwitch.isOn else { return [browser] }
        return [
            browser,
            SettingsSection(CWL("HTTP · 兼容模式"), [
                .field(CWL("HTTP 端口"), videoOutputPortField),
                browserAddressRow(secure: false),
                .action(CWL("在本机浏览器打开")) { [unowned self] in
                    guard self.running, let url = self.localBrowserURL else {
                        self.alert(CWL("请先启动 CarPlay"), CWL("启动后就可以在本机浏览器查看画面。"))
                        return
                    }
                    UIApplication.shared.open(url)
                }
            ]),
            SettingsSection(CWL("播放信息"), [
                .page(CWL("浏览器播放统计"), icon: ("chart.bar", .systemBlue)) { [unowned self] in self.browserPlayerStatsPage() },
                .page(CWL("HTTPS 设置"), icon: ("lock.shield", .systemBlue)) { [unowned self] in self.httpsSettingsPage() }
            ]),
            SettingsSection(CWL("高级"), footer: CWL("浏览器性能默认自动。低延迟频繁跳帧时会回到兼容模式。"), [
                .control(CWL("浏览器性能"), icon: ("speedometer", .systemBlue), performanceControl),
                .control(CWL("显示触摸点"), icon: ("hand.tap.fill", .systemOrange), showTouchesSwitch)
            ])
        ]
    }

    private func browserPlayerStatsPage() -> SettingsPageController {
        let stats = StatusLabel()
        stats.numberOfLines = 0
        stats.font = .preferredFont(forTextStyle: .footnote)
        stats.textColor = .secondaryLabel
        let refresh: () -> Void = { [weak self, weak stats] in
            self?.receiver.readBrowserPlayerStats { [weak stats] text in
                stats?.text = text.isEmpty ? CWL("暂无浏览器连接") : text
            }
        }
        let controller = page(CWL("浏览器播放统计")) {
            [SettingsSection(footer: CWL("统计由接收网页上报，后台冻结时可能停止更新。全屏请使用接收设备的浏览器原生全屏功能。"), [
                .note(stats), .action(CWL("刷新")) { refresh() }
            ])]
        }
        controller.onAppear = refresh
        return controller
    }

    @objc private func httpsModeChanged() {
        guard !running, !waitingForNetwork else { httpsMode.selectedSegmentIndex = HTTPSConfiguration.mode.rawValue; return }
        HTTPSConfiguration.mode = HTTPSConfiguration.Mode(rawValue: httpsMode.selectedSegmentIndex) ?? .local
        refreshVideoOutputSummary(); reloadVisibleSettings()
    }

    @objc private func saveHTTPSFields() {
        guard !running, !waitingForNetwork else { return }
        let input = httpsDomainField.text ?? ""
        if let domain = HTTPSConfiguration.normalizedDomain(input) {
            HTTPSConfiguration.domain = domain
        } else if input.isEmpty { HTTPSConfiguration.domain = "" }
        else { httpsStatus.text = CWL("域名格式应为 name.duckdns.org，不包含协议或端口。"); return }
        do {
            try HTTPSConfiguration.saveSecret(Data((httpsTokenField.text ?? "").utf8), name: "duckToken")
            httpsStatus.text = CWL("配置已保存，停止并重新启动 CarPlay 后使用新证书或地址。")
        } catch { httpsStatus.text = CWL("无法安全保存 Token，请重试。") }
        refreshVideoOutputSummary()
    }

    fileprivate func httpsSettingsPage() -> SettingsPageController {
        let controller = page(CWL("HTTPS 设置")) { [unowned self] in
            self.httpsMode.isEnabled = !self.running && !self.waitingForNetwork
            self.httpsDomainField.isEnabled = !self.running && !self.waitingForNetwork
            self.httpsTokenField.isEnabled = !self.running && !self.waitingForNetwork
            var sections = [SettingsSection(CWL("地址与证书"), footer: self.editingLockedFooter ?? CWL("本地 IP 和 sslip.io 使用这台设备的本地根证书。DuckDNS 可使用自行申请的公开 CA 证书。"), [
                .control(CWL("地址方案"), icon: ("globe", .systemTeal), self.httpsMode),
                .field(CWL("HTTPS 端口"), self.secureVideoOutputPortField), self.browserAddressRow(secure: true),
                .action(CWL("复制证书配置地址")) { [unowned self] in
                    guard self.running, let address = self.browserURL else {
                        self.alert(CWL("无法复制地址"), CWL("请先启动 CarPlay 并连接 Wi-Fi。")); return
                    }
                    UIPasteboard.general.string = address + "/https-setup"
                }
            ])]
            switch HTTPSConfiguration.mode {
            case .local:
                sections.append(SettingsSection(footer: CWL("复制证书配置地址，在接收设备浏览器打开，安装并信任本机根证书。"), [
                    .page(CWL("证书安装说明"), icon: ("doc.text", .systemBlue)) { [unowned self] in self.httpsHelpPage() }
                ]))
            case .sslip:
                sections.append(SettingsSection(footer: CWL("地址根据手机当前 IP 自动生成，无需账号；DNS 解析需要网络。仍需在接收设备信任本机根证书。只改变域名，不保证绕过特斯拉的私网限制。"), [
                    .page(CWL("证书安装说明"), icon: ("doc.text", .systemBlue)) { [unowned self] in self.httpsHelpPage() }
                ]))
            case .duckDNS:
                sections.append(SettingsSection("DuckDNS", footer: CWL("先在 duckdns.org 注册自己的域名。Token 可修改账号中的域名，请像密码一样保管；仅保存在本机 Keychain。此处将域名指向当前局域网地址，不开放公网端口。"), [
                    .externalLink(CWL("注册或管理域名"), icon: ("link", .systemBlue)) { UIApplication.shared.open(URL(string: "https://www.duckdns.org")!) },
                    .field(CWL("域名"), self.httpsDomainField, placeholder: "name.duckdns.org"),
                    .field("Token", self.httpsTokenField),
                    .action(CWL("更新到当前 IP")) { [unowned self] in self.updateDuckDNS() }
                ]))
                sections.append(SettingsSection(CWL("受信任证书"), footer: CWL("使用 ACME DNS-01 等方式在外部申请该域名的公开证书，导出包含私钥与完整证书链的 P12 后导入。当前不自动签发或续期；到期后需重新导入。仅在本机受信任不能保证车机信任；域名和证书也不能保证绕过车机的私网限制。"), [
                    .action(CWL("导入 P12 证书")) { [unowned self] in self.chooseHTTPSCertificate() },
                    .info(CWL("证书文件"), (try? HTTPSConfiguration.secret("certificate")) == nil ? CWL("尚未导入") : CWL("已保存，启动时校验"))
                ]))
            }
            sections.append(SettingsSection([.note(self.httpsStatus), .note(self.portStatus)]))
            return sections
        }
        controller.onLeave = { [weak self] in self?.saveHTTPSFields() }
        return controller
    }

    private func updateDuckDNS() {
        guard !running, !waitingForNetwork, let address = browserAddress else { httpsStatus.text = CWL("请先停止 CarPlay，并连接 Wi-Fi。"); return }
        saveHTTPSFields()
        guard HTTPSConfiguration.normalizedDomain(httpsDomainField.text ?? "") != nil else { return }
        httpsStatus.text = CWL("正在更新解析…")
        Task { [weak self] in
            do { try await HTTPSConfiguration.updateDNS(address: address); self?.httpsStatus.text = CWL("解析已更新到 {1}，DNS 缓存生效可能需要稍等。", [String(describing: address)]) }
            catch { self?.httpsStatus.text = error.localizedDescription }
        }
    }

    private func chooseHTTPSCertificate() {
        guard !running, !waitingForNetwork else { return }
        saveHTTPSFields()
        guard HTTPSConfiguration.normalizedDomain(httpsDomainField.text ?? "") != nil else { httpsStatus.text = CWL("请先填写有效域名。"); return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType(filenameExtension: "p12") ?? .data, UTType(filenameExtension: "pfx") ?? .data], asCopy: true)
        picker.delegate = self
        (settingsNavigation ?? self).present(picker, animated: true)
    }

    private func browserAddressRow(secure: Bool) -> SettingsRow {
        let address = { [unowned self] in secure ? self.secureBrowserURL : self.browserURL }
        var row = SettingsRow.action(secure ? CWL("复制 HTTPS 地址") : CWL("复制 HTTP 地址")) { [unowned self] in
            self.copySettingsAddress(address())
        }
        row.subtitle = { address() ?? CWL("地址暂不可用") }
        return row
    }

    private func copySettingsAddress(_ url: String?) {
        guard let url else {
            alert(CWL("无法复制地址"), browserPortError ?? CWL("请先连接 Wi-Fi。"))
            return
        }
        UIPasteboard.general.string = url
        alert(CWL("已复制"), url)
    }

    // MARK: 日志 / 实验 / 关于

    private func mediaEvidencePage() -> SettingsPageController {
        page("iAP2 结构诊断") { [unowned self] in
            [SettingsSection(footer: "仅本机已建立 CarPlay 控制连接时使用。手动开始，最多采集120秒；仅记录未知消息编号、字段编号、长度和次数。不会订阅音乐或保存载荷。请停车后操作。", [
                .action("开始采集", icon: ("waveform", .systemBlue)) { [unowned self] in
                    let prompt = UIAlertController(title: "开始结构诊断？", message: "仅在当前连接内采集；再次开始会清除上次结果。不会自动上传。", preferredStyle: .alert)
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: "开始", style: .default) { [weak self] _ in
                        guard let self else { return }
                        guard self.running, self.outputMode == .browser, !self.videoOutputSwitch.isOn, self.sameDevice.beginMediaEvidence() else {
                            self.alert("无法开始", "需要已连接的本机 CarPlay，且不能重复启动正在进行的采集。")
                            return
                        }
                        self.alert("采集已开始", "120秒后自动停止；请在连接仍保持时回到此页复制结果。")
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                },
                .action("停止并复制结构报告", icon: ("doc.on.doc", .systemBlue)) { [unowned self] in
                    guard self.running, self.outputMode == .browser, !self.videoOutputSwitch.isOn, let report = self.sameDevice.freezeMediaEvidence() else {
                        self.alert("无报告", "请先开始采集，并保持当前连接。")
                        return
                    }
                    UIPasteboard.general.setItems([["public.utf8-plain-text": report]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                    self.alert("已复制", "结构报告已复制到本机剪贴板，有效期10分钟。空报告不代表协议不支持音乐。")
                },
                .action("清除采集结果", icon: ("trash", .systemRed), destructive: true) { [unowned self] in
                    self.sameDevice.endMediaEvidence()
                    self.alert("已清除", "内存中的报告已清除；已复制的内容不受影响。")
                }
            ])]
        }
    }

    fileprivate func logPage() -> SettingsPageController {
        let controller = page(CWL("日志")) { [unowned self] in
            [
                SettingsSection(footer: CWL("最近 1000 条，不含 Wi-Fi 密码和 MFi 私钥。"), [.view(logView)]),
                SettingsSection([.page("iAP2 结构诊断", icon: ("waveform", .systemBlue)) { [unowned self] in self.mediaEvidencePage() },
                                 .action("复制全屏几何报告", icon: ("doc.on.doc", .systemBlue)) { [unowned self] in
                    guard let report = self.fullscreenGeometryHistory.report else {
                        self.alert("无报告", "请停车后进入和退出一次本机 CarPlay 全屏，再复制报告。")
                        return
                    }
                    UIPasteboard.general.setItems([["public.utf8-plain-text": report]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                    self.alert("已复制", "仅包含内存中的几何记录，最多128条；不会自动上传。剪贴板有效期10分钟。")
                },
                                 .action("清除全屏几何报告", icon: ("trash", .systemRed), destructive: true) { [unowned self] in
                    self.fullscreenGeometryHistory.clear()
                    self.lastFullscreenGeometryEvidence = nil
                    self.alert("已清除", "内存中的几何报告已清除；已复制的内容不受影响。")
                },
                                 .action(CWL("复制日志"), icon: ("doc.on.doc.fill", .systemBlue)) { [unowned self] in
                    self.copyLog(); self.alert(CWL("已复制"), CWL("日志已复制到剪贴板。"))
                }])
            ]
        }
        logView.constraints.filter { $0.firstAttribute == .height }.forEach { $0.constant = 380 }
        controller.onAppear = { [unowned self] in
            self.logView.text = self.lines.joined(separator: "\n")
            if !self.logView.text.isEmpty { self.logView.scrollRangeToVisible(NSRange(location: self.logView.text.utf16.count - 1, length: 1)) }
        }
        return controller
    }

    private func iPadConnectionSections() -> [SettingsSection] {
        var sections: [SettingsSection] = []
        if UIDevice.current.userInterfaceIdiom == .pad {
            sections.append(SettingsSection(CWL("iPad 模式"), footer: CWL("接收其他 iPhone 的 CarPlay，或把这台设备的 CarPlay 投送到另一台 iPad。"), [.view(modeControl)]))
            if modeControl.selectedSegmentIndex == 0 {
                sections.append(SettingsSection(footer: CWL("用蓝牙通知 iPhone 连接这块接收屏。"), [
                    .control(CWL("蓝牙引导"), icon: ("dot.radiowaves.right", .systemBlue), bluetoothSetupSwitch)
                ]))
            }
        }
        return sections
    }

    @objc private func browserViewAreaProbeChanged() {
        let key = ReceiverConfiguration.experimentalBrowserViewAreasKey
        guard !running, !waitingForNetwork else {
            browserViewAreaProbeSwitch.setOn(UserDefaults.standard.bool(forKey: key), animated: true)
            return
        }
        UserDefaults.standard.set(browserViewAreaProbeSwitch.isOn, forKey: key)
    }

    private func browserExperimentsPage() -> SettingsPageController {
        page("实验功能") { [unowned self] in
            guard self.outputMode == .browser, self.videoOutputSwitch.isOn else { return [] }
            self.browserViewAreaProbeSwitch.isOn = UserDefaults.standard.bool(forKey: ReceiverConfiguration.experimentalBrowserViewAreasKey)
            self.browserViewAreaProbeSwitch.isEnabled = !self.running && !self.waitingForNetwork
            return [
                SettingsSection("浏览器原生动态布局（实验）", footer: "默认关闭。仅浏览器独立输出生效；每次连接最多尝试一次原生区域切换，切换后触控暂停至会话结束。Build 9 真机实验失败，修复待验收。请停车测试。停止连接后才能更改。", [
                    .control("原生动态布局探测", icon: ("rectangle.split.2x1", .systemOrange), self.browserViewAreaProbeSwitch)
                ]),
                SettingsSection(footer: "持续卡顿时重新启动会话，先降至 30 FPS，再降至 720P，每次最多两次。默认关闭。", [
                    .control("卡顿自动降级", icon: ("arrow.clockwise", .systemGreen), autoRestartSwitch)
                ])
            ]
        }
    }

    private func aboutDeviceSection() -> SettingsSection {
        var system = utsname(); uname(&system)
        let model = withUnsafeBytes(of: &system.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return SettingsSection([
            .page(CWL("日志"), icon: ("doc.text.fill", .systemGray)) { [unowned self] in self.logPage() },
            .info(CWL("设备"), "\(model) · iOS \(UIDevice.current.systemVersion)"),
            .info(CWL("MFi 证书"), identity != nil ? CWL("已载入") : CWL("未载入"))
        ])
    }

    // DerPlay uses a single native multi-file picker; HTTPS import is unchanged.
    private func derPlayIdentityPage() -> SettingsPageController {
        page(CWL("MFi 证书管理")) { [unowned self] in
            return [SettingsSection(footer: CWL("选择完整的两个或三个证书及私钥文件，自动识别格式。仅在本机处理合法认证材料；本地自检通过不代表车机认证成功。"), [
                .info(CWL("证书状态"), self.derPlayIdentityImporting ? CWL("验证中…") : self.identity == nil ? CWL("未配置") : CWL("已载入")),
                .action(self.identity == nil ? CWL("导入 MFi 证书") : CWL("重新导入 MFi 证书"), icon: ("square.and.arrow.down", .systemGreen)) { [unowned self] in
                    guard !self.running, !self.waitingForNetwork, !self.derPlayIdentityImporting, self.derPlayIdentityPicker == nil else { self.alert(CWL("当前无法导入"), CWL("请先停止连接或完成当前文件选择。")); return }
                    // Explicit extension hints plus generic data for unknown or renamed files.
                    // Actual format is still verified from contents, not the extension.
                    let hints = ["p7b", "pk8", "cer", "x963"].compactMap { UTType(filenameExtension: $0, conformingTo: .data) }
                    let picker = UIDocumentPickerViewController(forOpeningContentTypes: hints + [.data], asCopy: true)
                    picker.allowsMultipleSelection = true
                    self.derPlayIdentityPicker = picker
                    picker.delegate = self
                    self.log("MFi：已请求系统复制式多文件选择器")
                    (self.settingsNavigation ?? self).present(picker, animated: true)
                },
                .action(CWL("重新检测证书"), icon: ("arrow.clockwise", .systemBlue)) { [unowned self] in
                    guard !self.running, !self.waitingForNetwork, !self.derPlayIdentityImporting else { self.alert(CWL("请先停止连接"), CWL("连接期间不能重新载入证书。")); return }
                    self.identity = (try? AccessoryIdentityStore.load()) ?? (try? AccessoryIdentityStore.loadFromBundle())
                    self.modeChanged(); self.reloadVisibleSettings()
                    self.alert(CWL("证书检测"), self.identity == nil ? CWL("未找到有效的本机证书。") : CWL("本地证书已载入，仍需实际连接验证。"))
                },
                .action(CWL("清除已导入证书"), icon: ("trash", .systemRed), destructive: true) { [unowned self] in
                    guard !self.running, !self.waitingForNetwork, !self.derPlayIdentityImporting else { self.alert(CWL("请先停止连接"), CWL("连接期间不能清除证书。")); return }
                    let prompt = UIAlertController(title: CWL("清除证书？"), message: CWL("清除本机保存的证书后，需要重新导入才能启动。原始文件不会被删除。"), preferredStyle: .alert)
                    prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    prompt.addAction(UIAlertAction(title: CWL("清除"), style: .destructive) { [weak self] _ in
                        guard let self, !self.running, !self.waitingForNetwork, !self.derPlayIdentityImporting else { return }
                        do { try AccessoryIdentityStore.clearIdentity() }
                        catch { self.alert(CWL("清除未完整完成"), error.localizedDescription) }
                        self.identity = (try? AccessoryIdentityStore.load()) ?? (try? AccessoryIdentityStore.loadFromBundle())
                        self.modeChanged(); self.reloadVisibleSettings()
                    })
                    (self.settingsNavigation ?? self).present(prompt, animated: true)
                }
            ])]
        }
    }

    // UI terminology only; the original recognition/Keychain implementation is unchanged.
    private func certificateImportErrorMessage(_ error: Error) -> String {
        guard let failure = error as? DerPlayIdentityImport.Failure else {
            return CWL("证书验证或本机保存失败，原有证书未被替换。")
        }
        switch failure {
        case .selection: return CWL("请选择一组完整的两个或三个证书及私钥文件。")
        case .missingChain: return CWL("缺少 DER PKCS#7 证书链文件。")
        case .missingKey: return CWL("缺少支持的 P-256 私钥文件。")
        case .missingLeaf: return CWL("X9.63 私钥需要同时选择 DER 叶证书文件。")
        case .file: return CWL("无法读取证书及私钥文件，或文件超过 64 KB。")
        case .format: return CWL("证书及私钥文件格式不受支持。需要 DER PKCS#7 证书链和 P-256 PKCS#8 私钥，或证书链、DER 叶证书和 X9.63 私钥。")
        case .mismatch: return CWL("证书链中没有与私钥匹配的叶证书，或所选叶证书不在证书链中。")
        case .ambiguous: return CWL("检测到重复文件或多组可能的证书材料，请只选择一组。")
        case .keychain(let status): return CWL("本机 Keychain 操作失败（{1}）。", [String(status)])
        }
    }
    private func importDerPlayIdentity(_ files: Result<[Data], Error>) {
        guard !running, !waitingForNetwork, !derPlayIdentityImporting else { alert(CWL("请先停止连接或等待导入完成"), CWL("当前无法替换证书。")); return }
        derPlayIdentityImporting = true
        startButton.isEnabled = false
        refreshDerPlayPanel()
        reloadVisibleSettings()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = files.flatMap { data in Result { try DerPlayIdentityImport.recognize(data) } }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.derPlayIdentityImporting = false
                if case .success = files { self.log("MFi：文件读取完成，已执行格式与匹配检查") }
                else { self.log("MFi：文件数量或复制文件读取检查未通过") }
                defer { self.modeChanged(); self.reloadVisibleSettings() }
                guard !self.running, !self.waitingForNetwork else { return }
                do {
                    self.identity = try AccessoryIdentityStore.importMaterial(result.get())
                    self.log("MFi：本地匹配检查与 Keychain 保存成功")
                    self.alert(CWL("导入成功"), CWL("已通过证书与私钥本地匹配检查并保存。实际 CarPlay 认证仍需连接验证。"))
                } catch {
                    // Never include file paths, raw key material or provider errors in logs.
                    let message = self.certificateImportErrorMessage(error)
                    self.log(CWL("MFi：导入失败，未替换原有证书"))
                    self.alert(CWL("导入失败"), message)
                }
            }
        }
    }

    fileprivate func aboutPage() -> SettingsPageController {
        page(CWL("关于")) { [unowned self] in
            [
                SettingsSection([.view(self.aboutIdentityCard())]),
                SettingsSection(nil, footer: "AGPL-3.0\n上游版权 Copyright © 2026 xmz28", centered: true, self.aboutDeviceSection().rows + self.aboutLinks())
            ]
        }
    }

    private func aboutIdentityCard() -> UIView {
        let info = Bundle.main.infoDictionary ?? [:]
        let primaryIcon = (info["CFBundleIcons"] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
        let iconName = (primaryIcon?["CFBundleIconFiles"] as? [String])?.first
        let image = iconName.flatMap { UIImage(named: $0) } ?? Self.carButtonIcon.flatMap { UIImage(data: $0) }
        let icon = UIImageView(image: image)
        icon.contentMode = .scaleAspectFit
        icon.layer.cornerRadius = 17
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true
        icon.isAccessibilityElement = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 76),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor)
        ])
        let name = UILabel()
        name.text = "DerPlay"
        name.font = .preferredFont(forTextStyle: .title2)
        name.adjustsFontForContentSizeCategory = true
        name.accessibilityTraits.insert(.header)
        let version = UILabel()
        version.text = CWL("版本 {1}（{2}）", [String(describing: info["CFBundleShortVersionString"] as? String ?? "-"), String(describing: info["CFBundleVersion"] as? String ?? "-")])
        version.font = .preferredFont(forTextStyle: .subheadline)
        version.textColor = .secondaryLabel
        version.adjustsFontForContentSizeCategory = true
        version.textAlignment = .center
        let introduction = UILabel()
        introduction.text = "iPhone 通用无线车机互联工具"
        introduction.font = .preferredFont(forTextStyle: .subheadline)
        introduction.textColor = .secondaryLabel
        introduction.adjustsFontForContentSizeCategory = true
        introduction.textAlignment = .center
        introduction.numberOfLines = 0

        let card = UIStackView(arrangedSubviews: [icon, name, introduction, version])
        card.axis = .vertical
        card.alignment = .center
        card.spacing = 4
        card.setCustomSpacing(12, after: icon)
        card.setCustomSpacing(8, after: name)
        card.setCustomSpacing(8, after: introduction)
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 8, bottom: 16, trailing: 8)
        return card
    }

}

extension ReceiverViewController: UIDocumentPickerDelegate {
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if controller === derPlayIdentityPicker {
            derPlayIdentityPicker = nil
            log("MFi：用户取消文件选择")
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if controller === derPlayIdentityPicker {
            derPlayIdentityPicker = nil
            log("MFi：已收到系统文件选择回调（\(urls.count) 个文件）")
            // Capture bounded local copies while the picker still owns its URLs.
            let files = Result<[Data], Error> {
                guard (2...3).contains(urls.count) else { throw DerPlayIdentityImport.Failure.selection }
                return try urls.map(DerPlayIdentityImport.readCopiedFile)
            }
            let perform: () -> Void = { [weak self] in self?.importDerPlayIdentity(files) }
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true) { perform() }
            } else { DispatchQueue.main.async { perform() } }
            return
        }
        guard let url = urls.first, !running, !waitingForNetwork else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024,
              let data = try? Data(contentsOf: url) else { alert(CWL("无法导入"), CWL("请选择不超过 512 KB 的 P12 证书。")); return }
        let prompt = UIAlertController(title: CWL("证书密码"), message: CWL("密码与证书仅保存在本机 Keychain。"), preferredStyle: .alert)
        prompt.addTextField { $0.isSecureTextEntry = true; $0.placeholder = CWL("P12 密码，可为空") }
        prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        prompt.addAction(UIAlertAction(title: CWL("导入"), style: .default) { [weak self, weak prompt] _ in
            guard let self, !self.running, !self.waitingForNetwork else { return }
            do {
                try HTTPSConfiguration.importCertificate(data, password: prompt?.textFields?.first?.text ?? "")
                self.httpsStatus.text = CWL("证书通过本机域名、有效期和信任校验，重新启动 CarPlay 后生效。")
                self.reloadVisibleSettings()
            } catch { self.httpsStatus.text = error.localizedDescription }
        })
        let presentPrompt = { [weak self] in
            guard let self else { return }
            (self.settingsNavigation ?? self).present(prompt, animated: true)
        }
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: presentPrompt)
        } else {
            DispatchQueue.main.async(execute: presentPrompt)
        }
    }
}

extension ReceiverViewController: UIAdaptivePresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === updateSheet {
            if updateSheetAutomatic { AppUpdatePolicy().snooze() }
            updateSheetAutomatic = false
        } else if presentationController.presentedViewController === settingsNavigation {
            settingsDismissed()
        }
    }
}

extension ReceiverViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true)
            return
        }
        let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        picker.dismiss(animated: true) { [weak self] in
            self?.importVehicleIcon(from: provider, typeIdentifier: identifier)
        }
    }

    private func importVehicleIcon(from provider: NSItemProvider, typeIdentifier: String) {
        importingVehicleIcon = true
        reloadVisibleSettings()
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] url, _ in
            let png = url.flatMap(Self.vehicleIconPNG(at:))
            DispatchQueue.main.async {
                guard let self else { return }
                self.importingVehicleIcon = false
                defer { self.reloadVisibleSettings() }
                guard !self.running, !self.waitingForNetwork else { return }
                guard let png else {
                    self.alert(CWL("无法读取图片"), CWL("请选择另一张照片再试。"))
                    return
                }
                UserDefaults.standard.set(png, forKey: Self.customVehicleIconKey)
            }
        }
    }
}

/// Status content can change independently of the root layout callback.
private final class HomeDashboardHostingController: UIHostingController<DerPlayGlassDashboard> {
    var onSizeChanged: (() -> Void)?
    private var lastSize: CGSize?
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard lastSize != view.bounds.size else { return }
        lastSize = view.bounds.size
        onSizeChanged?()
    }
}

// Persist only dimensions observed from a real decoded frame. Each output mode
// and preference scope has an independent record; missing/invalid records fall
// back to that mode's planned default until its first valid frame is displayed.
struct HomePreviewDimensionMemory {
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func key(scope: String, mode: Int) -> String {
        "derplay.homePreview.lastEffectiveSize.v1.\(scope).\(mode)"
    }

    static func validated(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard (1...16_384).contains(width), (1...16_384).contains(height) else { return nil }
        return (width, height)
    }

    func read(scope: String, mode: Int) -> (width: Int, height: Int)? {
        let base = key(scope: scope, mode: mode)
        guard let width = defaults.object(forKey: base + ".width") as? Int,
              let height = defaults.object(forKey: base + ".height") as? Int else { return nil }
        return Self.validated(width: width, height: height)
    }

    func save(width: Int, height: Int, scope: String, mode: Int) {
        guard let size = Self.validated(width: width, height: height) else { return }
        let base = key(scope: scope, mode: mode)
        defaults.set(size.width, forKey: base + ".width")
        defaults.set(size.height, forKey: base + ".height")
    }
}

// R242: a saved browser record supplies only its usable width/height, never live capabilities.
enum BrowserInitialGeometry {
    static func savedRatio(history: CarScreen?, landscapeBounds: [DisplayGeometry.Size]) -> (width: Int, height: Int)? {
        guard let history, (1...16384).contains(history.width), (1...16384).contains(history.height),
              DisplayGeometry.fitPreservingRatio(ratioWidth: history.width, ratioHeight: history.height,
                                                 landscapeBounds: landscapeBounds) != nil else { return nil }
        return (history.width, history.height)
    }
}

// R241: platform-independent validation of measured landscape safe-area geometry.
struct LocalPhoneGeometryEvidence: Codable, Equatable {
    struct ScreenSignature: Codable, Equatable {
        let logicalShortSide: Double
        let logicalLongSide: Double
        let nativeShortSide: Double
        let nativeLongSide: Double
        let scale: Double
        let nativeScale: Double
        let systemVersion: String

        var landscapeCanvasRatio: (width: Int, height: Int)? {
            guard [logicalShortSide, logicalLongSide, nativeShortSide, nativeLongSide, scale, nativeScale]
                .allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }) else { return nil }
            return LocalPhoneGeometryEvidence.ratio(width: logicalLongSide, height: logicalShortSide,
                containerWidth: logicalLongSide, containerHeight: logicalShortSide)
        }
    }
    let signature: ScreenSignature
    let width: Double
    let height: Double
    let containerWidth: Double
    let containerHeight: Double
    struct MeasuredInsets: Codable, Equatable {
        let top: Double
        let left: Double
        let bottom: Double
        let right: Double
    }
    var measuredInsets: MeasuredInsets? = nil
    var measurementDirection: Int? = nil

    /// A present measurement must describe a nonempty physical safe rectangle.
    /// Missing insets are legacy ratio-only evidence, not a measured zero inset.
    private func validMeasuredInsets(_ insets: MeasuredInsets) -> Bool {
        guard [containerWidth, containerHeight].allSatisfy({ $0.isFinite && $0 > 0 }),
              [insets.top, insets.left, insets.bottom, insets.right].allSatisfy({ $0.isFinite && $0 >= 0 }) else { return false }
        return insets.top + insets.bottom < containerHeight && insets.left + insets.right < containerWidth
    }

    // R258: keep canvas and content geometry independent. Both landscape directions
    // use the larger measured side inset because the peer has one static safeArea.
    // UIKit does not identify the precise cutout shape. Do not guess its position.
    func protocolSafeArea(for current: ScreenSignature, rasterWidth: Int, rasterHeight: Int) -> LocalProtocolSafeArea? {
        guard ratio(for: current) != nil, let insets = measuredInsets,
              (320...16384).contains(rasterWidth), (320...16384).contains(rasterHeight),
              rasterWidth > rasterHeight,
              validMeasuredInsets(insets) else { return nil }
        let side = max(insets.left, insets.right)
        guard side * 2 < containerWidth else { return nil }
        let x = Int(ceil(side / containerWidth * Double(rasterWidth)))
        let y = Int(ceil(insets.top / containerHeight * Double(rasterHeight)))
        // R397: measured bottom remains evidence, not an operational inset.
        // The Home Indicator does not reserve CarPlay content space.
        let result = LocalProtocolSafeArea(x: x, y: y, width: rasterWidth - 2 * x, height: rasterHeight - y)
        return result.isValid(canvasWidth: rasterWidth, canvasHeight: rasterHeight) ? result : nil
    }

    /// Full encoded canvas ratio comes from the screen signature, not the
    /// smaller safe content rectangle measured inside the fullscreen window.
    func canvasRatio(for current: ScreenSignature) -> (width: Int, height: Int)? {
        guard signature == current,
              [current.logicalShortSide, current.logicalLongSide, current.nativeShortSide, current.nativeLongSide,
               current.scale, current.nativeScale].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              current.logicalLongSide > current.logicalShortSide,
              abs(containerWidth - current.logicalLongSide) <= 1,
              abs(containerHeight - current.logicalShortSide) <= 1 else { return nil }
        return current.landscapeCanvasRatio
    }

    func ratio(for current: ScreenSignature) -> (width: Int, height: Int)? {
        guard signature == current,
              [current.logicalShortSide, current.logicalLongSide, current.nativeShortSide, current.nativeLongSide,
               current.scale, current.nativeScale].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              current.logicalLongSide > current.logicalShortSide,
              abs(containerWidth - current.logicalLongSide) <= 1,
              abs(containerHeight - current.logicalShortSide) <= 1 else { return nil }
        if let insets = measuredInsets, !validMeasuredInsets(insets) { return nil }
        return Self.ratio(width: width, height: height, containerWidth: containerWidth, containerHeight: containerHeight)
    }

    static func ratio(width: Double, height: Double, containerWidth: Double, containerHeight: Double) -> (width: Int, height: Int)? {
        guard [width, height, containerWidth, containerHeight].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              containerWidth > containerHeight, width > height,
              width <= containerWidth, height <= containerHeight else { return nil }
        // Work in logical points, not physical pixels. First retain hundredth-point
        // precision; if coprime terms exceed the existing encoder planner limit,
        // approximate at a bounded scale. Reject unusable geometry rather than trap.
        func reduce(_ w: Int, _ h: Int) -> (width: Int, height: Int)? {
            guard h > 0, w > h else { return nil }
            var a = w, b = h
            while b != 0 { let remainder = a % b; a = b; b = remainder }
            let result = (width: w / a, height: h / a)
            return result.width <= 16_384 && result.height <= 16_384 ? result : nil
        }
        let w = Int((width * 100).rounded()), h = Int((height * 100).rounded())
        guard h > 0, w > h else { return nil }
        if let exact = reduce(w, h) { return exact }
        let factor = min(100.0, 16_384.0 / width)
        return reduce(Int((width * factor).rounded()), Int((height * factor).rounded()))
    }
}

// R258: protocol rectangle in encoded raster pixels, not UIKit points.

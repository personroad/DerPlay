import DerPlayCore
import DerPlayIntegrationContracts
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if canImport(DerPlayVehicleProfiles)
import DerPlayVehicleProfiles
#endif
#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import UIKit
#if os(iOS) && !targetEnvironment(macCatalyst)
import CallKit
#endif
import MediaPlayer
import SwiftUI
import Combine
import VideoToolbox
import AudioToolbox
import AVFoundation

// Normalized geometry stays independent of device orientation and image scale.
private enum DerPlayHomeCropGeometry {
    static func bounded(_ rect: CGRect) -> CGRect {
        let w = min(1, max(0.000001, rect.width)), h = min(1, max(0.000001, rect.height))
        return CGRect(x: max(0, min(1-w, rect.minX)), y: max(0, min(1-h, rect.minY)), width: w, height: h)
    }
    static func restored(_ values: [Double]?) -> CGRect? {
        guard let values, values.count == 4, values.allSatisfy({ $0.isFinite }),
              values[2] > 0, values[3] > 0 else { return nil }
        return bounded(CGRect(x: values[0], y: values[1], width: values[2], height: values[3]))
    }
    static func encoded(_ rect: CGRect) -> [Double] {
        [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)]
    }
    // The preview and displayed photo are measured in the same UIKit points.
    // Use the preview's actual dimensions, shrinking uniformly only if needed.
    static func defaultSelection(preview: CGSize, displayedImage: CGSize) -> CGRect {
        guard preview.width.isFinite, preview.height.isFinite, displayedImage.width.isFinite, displayedImage.height.isFinite,
              preview.width > 0, preview.height > 0, displayedImage.width > 0, displayedImage.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let scale = min(1, displayedImage.width / preview.width, displayedImage.height / preview.height)
        let w = preview.width * scale / displayedImage.width
        let h = preview.height * scale / displayedImage.height
        return bounded(CGRect(x: (1-w)/2, y: (1-h)/2, width: w, height: h))
    }
    static func differsFromDefault(_ selection: CGRect, _ baseline: CGRect, image: CGSize) -> Bool {
        // Ignore at most one source pixel of integral crop rounding on re-entry.
        let xTolerance = 1 / max(1, image.width) + 1e-9, yTolerance = 1 / max(1, image.height) + 1e-9
        return abs(selection.minX-baseline.minX) > xTolerance || abs(selection.maxX-baseline.maxX) > xTolerance
            || abs(selection.minY-baseline.minY) > yTolerance || abs(selection.maxY-baseline.maxY) > yTolerance
    }
    // A drag of a side or corner changes only the corresponding edges; no aspect lock.
    static func resized(_ rect: CGRect, delta: CGPoint, horizontal: Int, vertical: Int, minimum: CGSize) -> CGRect {
        var l = rect.minX, r = rect.maxX, t = rect.minY, b = rect.maxY
        let mw = min(rect.width, minimum.width), mh = min(rect.height, minimum.height)
        if horizontal < 0 { l = max(0, min(r-mw, l+delta.x)) }
        if horizontal > 0 { r = min(1, max(l+mw, r+delta.x)) }
        if vertical < 0 { t = max(0, min(b-mh, t+delta.y)) }
        if vertical > 0 { b = min(1, max(t+mh, b+delta.y)) }
        return bounded(CGRect(x: l, y: t, width: r-l, height: b-t))
    }
    static func scaled(_ rect: CGRect, factor: CGFloat, minimum: CGSize) -> CGRect {
        let lower = min(1, max(minimum.width/rect.width, minimum.height/rect.height))
        let f = min(1/rect.width, 1/rect.height, max(lower, factor))
        let w = rect.width*f, h = rect.height*f
        return bounded(CGRect(x: rect.midX-w/2, y: rect.midY-h/2, width: w, height: h))
    }
}

// Full-photo crop editor. Pan anywhere to move, pinch anywhere to scale, drag
// sides/corners to freely resize. The home preview supplies a reset baseline, never an aspect lock.
@MainActor private final class DerPlayImageCropViewController: UIViewController, UIGestureRecognizerDelegate {
    private let sourceImage: UIImage
    private let previewSize: CGSize
    private let onFinish: (UIImage?, CGRect?) -> Void
    private let canvas = DerPlayCropCanvas()
    private let imageView = UIImageView()
    private let tip = UILabel()
    private let resetButton = UIButton(type: .system)
    // Reserve the reset row so showing/hiding it never moves the photo mid-gesture.
    private let resetRow = UIView()
    private lazy var footer = UIStackView(arrangedSubviews: [resetRow, tip])
    private var defaultSelection: CGRect?
    private var imageRect: CGRect = .zero
    private var selection: CGRect
    private var panEdges = (horizontal: 0, vertical: 0)
    private var finished = false

    init(image: UIImage, previewSize: CGSize, initialSelection: CGRect? = nil, onFinish: @escaping (UIImage?, CGRect?) -> Void) {
        self.sourceImage = image
        self.previewSize = previewSize
        self.selection = initialSelection ?? .zero
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CWL("调整预览窗图片")
        view.backgroundColor = .black
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: CWL("完成"), style: .done, target: self, action: #selector(done))
        navigationItem.rightBarButtonItem?.isEnabled = false
        imageView.image = sourceImage
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        view.addSubview(imageView)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isMultipleTouchEnabled = true
        canvas.accessibilityLabel = CWL("图片裁切框")
        view.addSubview(canvas)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(moveSelection(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.isMultipleTouchEnabled = true
        view.addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(resizeSelection(_:)))
        pinch.delegate = self
        view.addGestureRecognizer(pinch)
        resetButton.setTitle(CWL("重新调整"), for: .normal)
        resetButton.titleLabel?.font = .preferredFont(forTextStyle: .body)
        resetButton.titleLabel?.adjustsFontForContentSizeCategory = true
        resetButton.addTarget(self, action: #selector(resetSelection), for: .touchUpInside)
        resetButton.isHidden = true
        resetButton.translatesAutoresizingMaskIntoConstraints = false
        resetRow.addSubview(resetButton)
        NSLayoutConstraint.activate([
            resetButton.topAnchor.constraint(equalTo: resetRow.topAnchor),
            resetButton.bottomAnchor.constraint(equalTo: resetRow.bottomAnchor),
            resetButton.centerXAnchor.constraint(equalTo: resetRow.centerXAnchor),
            resetRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        tip.text = CWL("拖动屏幕移动选框，双指缩放，拖动边角自由调整宽高。点击完成保存。")
        tip.font = .preferredFont(forTextStyle: .footnote)
        tip.adjustsFontForContentSizeCategory = true
        tip.textColor = .white
        tip.numberOfLines = 0
        tip.textAlignment = .center
        footer.axis = .vertical
        footer.spacing = 10
        view.addSubview(footer)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        let width = max(1, safe.width - 32)
        tip.preferredMaxLayoutWidth = width
        let footerHeight = footer.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let bottom = safe.maxY - 12
        footer.frame = CGRect(x: safe.minX+16, y: bottom-footerHeight, width: width, height: footerHeight)
        let available = CGRect(x: safe.minX + 16, y: safe.minY + 12,
                               width: width, height: max(0, footer.frame.minY-safe.minY-24))
        guard available.width > 1, available.height > 1, sourceImage.size.width > 0, sourceImage.size.height > 0 else {
            navigationItem.rightBarButtonItem?.isEnabled = false
            return
        }
        let scale = min(available.width / sourceImage.size.width, available.height / sourceImage.size.height)
        let size = CGSize(width: sourceImage.size.width * scale, height: sourceImage.size.height * scale)
        imageRect = CGRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2,
                           width: size.width, height: size.height)
        imageView.frame = imageRect
        canvas.frame = imageRect
        if defaultSelection == nil {
            defaultSelection = DerPlayHomeCropGeometry.defaultSelection(preview: previewSize, displayedImage: size)
            if selection.isEmpty, let baseline = defaultSelection { selection = baseline }
        }
        redraw()
        navigationItem.rightBarButtonItem?.isEnabled = true
    }

    private func redraw() {
        canvas.selection = CGRect(x: selection.minX * canvas.bounds.width, y: selection.minY * canvas.bounds.height,
                                  width: selection.width * canvas.bounds.width, height: selection.height * canvas.bounds.height)
        canvas.setNeedsDisplay()
        resetButton.isHidden = defaultSelection.map {
            !DerPlayHomeCropGeometry.differsFromDefault(selection, $0, image: sourceImage.size)
        } ?? true
    }
    private var minimumSize: CGSize {
        CGSize(width: min(1, 24/max(1, imageRect.width)), height: min(1, 24/max(1, imageRect.height)))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The reset button owns its taps; do not interfere with controls.
        var target = touch.view
        while let item = target, item !== view {
            if item is UIControl { return false }
            target = item.superview
        }
        return true
    }
    @objc private func resetSelection() {
        guard let baseline = defaultSelection else { return }
        selection = baseline
        redraw()
    }
    @objc private func moveSelection(_ gesture: UIPanGestureRecognizer) {
        guard imageRect.width > 0, imageRect.height > 0 else { return }
        if gesture.state == .began {
            let location = gesture.location(in: canvas), translation = gesture.translation(in: canvas)
            let point = CGPoint(x: location.x-translation.x, y: location.y-translation.y), box = canvas.selection
            let dx = min(22, box.width/3), dy = min(22, box.height/3)
            let near = box.insetBy(dx: -22, dy: -22).contains(point)
            panEdges = (0, 0)
            if near {
                if abs(point.x-box.minX) <= dx { panEdges.horizontal = -1 }
                else if abs(point.x-box.maxX) <= dx { panEdges.horizontal = 1 }
                if abs(point.y-box.minY) <= dy { panEdges.vertical = -1 }
                else if abs(point.y-box.maxY) <= dy { panEdges.vertical = 1 }
            }
        }
        if gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
            let delta = gesture.translation(in: view)
            gesture.setTranslation(.zero, in: view)
            let d = CGPoint(x: delta.x/imageRect.width, y: delta.y/imageRect.height)
            if panEdges.horizontal != 0 || panEdges.vertical != 0 {
                selection = DerPlayHomeCropGeometry.resized(selection, delta: d, horizontal: panEdges.horizontal, vertical: panEdges.vertical, minimum: minimumSize)
            } else {
                selection = DerPlayHomeCropGeometry.bounded(selection.offsetBy(dx: d.x, dy: d.y))
            }
            redraw()
        }
    }
    @objc private func resizeSelection(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .changed || gesture.state == .ended {
            guard selection.width > 0, selection.height > 0 else { return }
            selection = DerPlayHomeCropGeometry.scaled(selection, factor: gesture.scale, minimum: minimumSize)
            gesture.scale = 1
            redraw()
        }
    }
    @objc private func cancel() { finish(nil, nil) }
    @objc private func done() {
        guard let source = sourceImage.cgImage, !selection.isEmpty else { return }
        let w = CGFloat(source.width), h = CGFloat(source.height)
        let rect = CGRect(x: selection.minX * w, y: selection.minY * h,
                          width: selection.width * w, height: selection.height * h).integral
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard rect.width >= 1, rect.height >= 1, let result = source.cropping(to: rect) else { return }
        finish(UIImage(cgImage: result), CGRect(x: rect.minX/w, y: rect.minY/h, width: rect.width/w, height: rect.height/h))
    }
    private func finish(_ image: UIImage?, _ rect: CGRect?) {
        guard !finished else { return }; finished = true
        dismiss(animated: true) { self.onFinish(image, rect) }
    }
}

private final class DerPlayCropCanvas: UIView {
    var selection: CGRect = .zero
    override func draw(_ rect: CGRect) {
        guard !selection.isEmpty else { return }
        let mask = UIBezierPath(rect: bounds)
        mask.append(UIBezierPath(rect: selection))
        mask.usesEvenOddFillRule = true
        UIColor.black.withAlphaComponent(0.48).setFill(); mask.fill()
        UIColor.white.setStroke()
        let outline = UIBezierPath(rect: selection); outline.lineWidth = 2; outline.stroke()
        let grid = UIBezierPath()
        for i in 1...2 {
            let f = CGFloat(i) / 3
            let x = selection.minX + selection.width * f, y = selection.minY + selection.height * f
            grid.move(to: CGPoint(x: x, y: selection.minY)); grid.addLine(to: CGPoint(x: x, y: selection.maxY))
            grid.move(to: CGPoint(x: selection.minX, y: y)); grid.addLine(to: CGPoint(x: selection.maxX, y: y))
        }
        UIColor.white.withAlphaComponent(0.6).setStroke(); grid.lineWidth = 0.5; grid.stroke()
        // Visible handles invite independent side and corner resizing.
        UIColor.white.setFill()
        for x in [selection.minX, selection.midX, selection.maxX] {
            for y in [selection.minY, selection.midY, selection.maxY] where x != selection.midX || y != selection.midY {
                UIBezierPath(ovalIn: CGRect(x: x-3, y: y-3, width: 6, height: 6)).fill()
            }
        }
    }
}

#if !targetEnvironment(macCatalyst)
import VisionKit
#endif
import Network
import NetworkExtension
import CoreLocation
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import Security

final class ReceiverViewController: UIViewController, CLLocationManagerDelegate, UIScrollViewDelegate {
    private let receiver: NativeReceiver
    private var projectionAvailable: Bool {
        ReceiverAppHost.supportsProjection(mode: modeControl.selectedSegmentIndex, hasLocalSource: receiver.hasProjectionSource)
    }
    private var requiresProjectionIdentity: Bool {
        ReceiverAppHost.requiresIdentity(mode: modeControl.selectedSegmentIndex,
                                         receiverRequiresIdentity: receiver.requiresAccessoryIdentity)
    }
    private var projectionUnavailableMessage: String { CWL("当前构建未包含本机 CarPlay 接收引擎。") }


    init(receiver: NativeReceiver, antBMS: ANTBMSController) {
        self.receiver = receiver
        self.antBMS = antBMS
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }
    private let antBMS: ANTBMSController
    private let bluetooth = BLEBootstrap()
    private let sameDevice = SameDeviceProbe()
    private let transportProbe = DirectAccessoryTransport()
    private let controlBrowser = CarPlayControlBrowser()
    private let receiverBrowser = CarPlayReceiverBrowser()
    private let receiverPicker = UIButton(type: .system)
    private var remoteTarget: CarPlayReceiverBrowser.Target?
    private let modeControl = UISegmentedControl(items: [CWL("接收其他设备"), CWL("本机 CarPlay"), CWL("投送到 iPad")])
    private let nameField = UITextField()
    private let ipField = UITextField()
    private let ssidField = UITextField()
    private let passwordField = UITextField()
    private var passwordLoadedForSSID: String?
    private let channelField = UITextField()
    private let openNetworkSwitch = UISwitch()
    private let soundSettings = SoundSettingsStore()
    private var audioPreferenceVehicle: SoundSettingsStore.Vehicle? {
        if let id = importedVehicle?.id { return .preset(id) }
        guard outputMode.usesInstrumentWiFi else { return nil }
        return .instrument(outputMode.rawValue)
    }
    private var isLocalCarPlayOnly: Bool {
        modeControl.selectedSegmentIndex == 1 && outputMode == .browser && !videoOutputSwitch.isOn
    }
    private var carPlayAudioChannelEnabled: Bool {
        if isLocalCarPlayOnly { return false } // Local playback always uses the system audio route.
        return soundSettings.carPlayAudioChannelEnabled(for: audioPreferenceVehicle,
            fallbackToGlobal: outputMode == .automotiveEasyConn)
    }
    // Evidence uses the same generic audio scope as the PCM wire format.
    private var genericAudioEvidenceMode: NativeReceiver.AudioEvidenceMode? {
        let mode = outputMode
        if mode == .browser { return .browser }
        if mode == .carLife { return .carLife }
        if mode.motorcycleProfile?.usesGenericEasyConnMedia == true { return .genericEasyConn }
        return nil
    }
    private func carPlayAudioChannelSwitch() -> UISwitch {
        let toggle = UISwitch()
        let mode = settingsOutputMode
        let scope = settingsOutputChoice
        let vehicle: SoundSettingsStore.Vehicle? = settingsImportedVehicle.map { .preset($0.id) }
            ?? (mode.usesInstrumentWiFi ? .instrument(mode.rawValue) : nil)
        let local = modeControl.selectedSegmentIndex == 1 && settingsLocalOnly
        let current = !local && soundSettings.carPlayAudioChannelEnabled(for: vehicle, fallbackToGlobal: mode == .automotiveEasyConn)
        let key: String
        switch vehicle {
        case .instrument(let raw): key = "nativeAudio.instrument.\(raw)"
        case .preset(let id): key = "nativeAudio.preset.\(id)"
        case nil: key = "nativeAudio.global"
        }
        let fallback = mode == .automotiveEasyConn && soundSettings.storedCarPlayAudioChannelEnabled(for: vehicle) == nil
            ? pendingConnectionSettings.value("nativeAudio.global", fallback: soundSettings.carPlayAudioChannelEnabled(for: nil)) : current
        toggle.isOn = usesPendingConnectionSettings ? pendingConnectionSettings.value(key, fallback: fallback) : current
        toggle.isEnabled = canEditNextConnectionSettings && !local
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle, !local, scope == self.settingsOutputChoice else { return }
            if self.usesPendingConnectionSettings, self.canStageConnectionSettings {
                self.stageConnectionSetting(key, current: fallback, value: toggle.isOn) { [weak self] value in
                    guard let self else { return }
                    guard !local else { return }
                    self.soundSettings.setCarPlayAudioChannelEnabled(value, for: vehicle)
                }
                return
            }
            guard self.connectionSettingsEditable, vehicle == self.audioPreferenceVehicle, local == self.isLocalCarPlayOnly else {
                toggle.isOn = self.carPlayAudioChannelEnabled
                return
            }
            guard !local else { return }
            self.soundSettings.setCarPlayAudioChannelEnabled(toggle.isOn, for: vehicle)
        }, for: .valueChanged)
        return toggle
    }
    private let videoOutputSwitch = UISwitch()
    private let browserMapSwitch = UISwitch()
    private let videoOutputPortField = UITextField()
    private let secureVideoOutputPortField = UITextField()
    private let httpsMode = ChoiceMenu(items: [CWL("本地 IP"), "sslip.io", "DuckDNS"])
    private let httpsDomainField = UITextField()
    private let httpsTokenField = UITextField()
    private let httpsStatus = StatusLabel()
    private let portStatus = StatusLabel()
    private let pictureInPictureButton = UIButton(type: .system)
    private let networkSummary = UILabel()
    private let locationManager = CLLocationManager()
    private var awaitingNetworkPermission = false
    private var activeWiFiForm: UUID?
    private var wifiDraftPermissionCompletion: (() -> Void)?
    private var wifiAddSavePending = false
    private var wifiJoinPending = false
    private let wifiAddSaveQueue = DispatchQueue(label: "derplay.wifi.add-save", qos: .userInitiated)
    private var connectionSettingsEditable: Bool { !running && !waitingForNetwork && pendingConnectionSettings.isEmpty && pendingSettingsRefreshID == nil && connectionRefreshRecovery == nil && !derPlayIdentityImporting && !automotiveTestActive }
    private var pendingConnectionSettings = DerPlayPendingConnectionSettings()
    private var pendingSettingsRefreshID: UUID?
    private var connectionRefreshRecovery: DerPlayConnectionRefreshRecovery?
    private var failedConnectionRefreshTarget: DerPlayConnectionTarget?
    // If even restoring the original failed, require an explicit user start.
    private var refreshRecoveryRequiresManualStart = false
    private struct PendingOutputChoice: Equatable {
        let rawMode: Int?
        let presetID: String?
        let browser: Bool
    }
    private func outputChoice(index: Int, browser: Bool?) -> PendingOutputChoice? {
        if HeadUnitOutput.menuOrder.indices.contains(index) {
            let mode = HeadUnitOutput.menuOrder[index]
            return .init(rawMode: mode.rawValue, presetID: nil, browser: mode == .browser ? (browser ?? videoOutputSwitch.isOn) : false)
        }
        let offset = index - HeadUnitOutput.menuOrder.count
        guard vehiclePresets.indices.contains(offset) else { return nil }
        return .init(rawMode: nil, presetID: vehiclePresets[offset].id, browser: false)
    }
    private func outputChoiceIndex(_ choice: PendingOutputChoice) -> Int? {
        if let raw = choice.rawMode { return HeadUnitOutput.menuOrder.firstIndex { $0.rawValue == raw } }
        guard let id = choice.presetID, let offset = vehiclePresets.firstIndex(where: { $0.id == id }) else { return nil }
        return HeadUnitOutput.menuOrder.count + offset
    }
    private var liveOutputChoice: PendingOutputChoice? { outputChoice(index: headUnitOutput.selectedSegmentIndex, browser: nil) }
    private var pendingOutputChoice: PendingOutputChoice? { pendingConnectionSettings.value("outputMode", fallback: liveOutputChoice) }
    // Settings presentation follows the staged selection, never mutate the
    // active output selector merely to render another mode's settings.
    private var settingsOutputChoice: PendingOutputChoice? {
        usesPendingConnectionSettings ? pendingOutputChoice : liveOutputChoice
    }
    private var settingsImportedVehicle: VehiclePreset? {
        guard let id = settingsOutputChoice?.presetID else { return nil }
        return vehiclePresets.first(where: { $0.id == id })?.preset
    }
    private var settingsOutputMode: HeadUnitOutput {
        if let preset = settingsImportedVehicle {
            switch preset.engine {
            case .ninebotFiveV1: return .ninebot
            case .ninebotSevenV1: return .ninebotSeven
            case .declaredJPEGV1: return .declaredProtocol
            }
        }
        if let raw = settingsOutputChoice?.rawMode, let mode = HeadUnitOutput(rawValue: raw) { return mode }
        return outputMode
    }
    private var settingsLocalOnly: Bool {
        settingsOutputMode == .browser && !(settingsOutputChoice?.browser ?? videoOutputSwitch.isOn)
    }
    private var settingsOutputDiffers: Bool {
        usesPendingConnectionSettings && settingsOutputChoice != liveOutputChoice
    }
    private var settingsOutputName: String {
        settingsImportedVehicle?.displayName ?? (settingsLocalOnly ? CWL("本机 CarPlay") : settingsOutputMode.title)
    }
    private var settingsNeedsLiveGeometryNotice: String {
        CWL("此操作需切换至所选互联模式后进行；当前 CarPlay 会话保持运行。")
    }
    private func applyOutputChoice(_ choice: PendingOutputChoice) {
        guard let index = outputChoiceIndex(choice) else { return }
        headUnitOutput.selectedSegmentIndex = index
        if choice.rawMode == HeadUnitOutput.browser.rawValue { videoOutputSwitch.isOn = choice.browser }
        headUnitOutputChanged()
        if choice.rawMode == HeadUnitOutput.browser.rawValue { videoOutputToggled() }
    }
    private var pendingOutputTitle: String {
        guard let choice = pendingOutputChoice, choice != liveOutputChoice else {
            return outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
        }
        let title: String
        if let raw = choice.rawMode, let mode = HeadUnitOutput(rawValue: raw) {
            title = mode == .browser && !choice.browser ? CWL("本机 CarPlay") : mode.title
        } else { title = vehiclePresets.first(where: { $0.id == choice.presetID })?.preset.displayName ?? headUnitOutput.selectedTitle }
        return title + " · " + CWL("待生效")
    }
    // Passwords for next-connection edits stay in memory until explicit refresh.
    private struct PendingWiFiEdit: Equatable {
        let preset: WiFiPreset
        let password: String
    }
    private var pendingWiFiEdits: [String: PendingWiFiEdit] {
        pendingConnectionSettings.value("wifiEdits", fallback: [String: PendingWiFiEdit]())
    }
    private var editableWiFiPresets: [WiFiPreset] {
        let edits = pendingWiFiEdits
        var values = WiFiPresetStore.presets().filter { edits[$0.ssid] == nil }
        values.append(contentsOf: edits.values.map(\.preset))
        return values.sorted { $0.ssid.localizedStandardCompare($1.ssid) == .orderedAscending }
    }
    private var pendingWiFiPreset: WiFiPreset? { pendingConnectionSettings.value("wifiPreset", fallback: WiFiPresetStore.selected()) }
    private var wifiEditorEditable: Bool { canEditNextConnectionSettings && !wifiAddSavePending && !wifiJoinPending }
    private func stageWiFiEdit(_ preset: WiFiPreset, password: String, select: Bool) {
        guard canStageConnectionSettings else { return }
        var edits = pendingWiFiEdits
        edits[preset.ssid] = PendingWiFiEdit(preset: preset, password: password)
        stageConnectionSetting("wifiEdits", current: [String: PendingWiFiEdit](), value: edits, reload: false) { _ in }
        if select || pendingWiFiPreset?.ssid == preset.ssid {
            stageConnectionSetting("wifiPreset", current: WiFiPresetStore.selected(), value: Optional(preset), priority: 110, reload: false) { [weak self] value in
                if let value { self?.applyWiFiPreset(value) }
            }
        }
        pendingSettingsChanged()
    }
    private func persistPendingWiFiEdits(_ edits: [String: PendingWiFiEdit]) -> Bool {
        // Explicit apply only, after the old session has stopped. Never save a
        // draft password to UserDefaults or modify live connection fields here.
        var previous: [String: String] = [:]
        for ssid in edits.keys {
            do { previous[ssid] = try WiFiCredentials.password(for: ssid) }
            catch {
                let error = error as NSError
                guard error.domain == NSOSStatusErrorDomain, error.code == Int(errSecMissingEntitlement) else {
                    alert(CWL("Wi-Fi 未保存"), CWL("无法读取已保存的密码，请重新输入。")); return false
                }
            }
        }
        var written: [String] = []
        do {
            for ssid in edits.keys.sorted() {
                guard let edit = edits[ssid] else { continue }
                try WiFiCredentials.save(edit.password, for: ssid)
                written.append(ssid)
            }
        } catch {
            // Best-effort compensation; never proceed to start after a failed write.
            for ssid in written.reversed() {
                if let old = previous[ssid] { try? WiFiCredentials.save(old, for: ssid) }
                else { try? WiFiCredentials.forget(ssid) }
            }
            alert(CWL("Wi-Fi 未保存"), CWL("无法安全保存 Wi-Fi 密码，请重试。"))
            return false
        }
        for edit in edits.values {
            let preset = edit.preset
            WiFiPresetStore.upsert(ssid: preset.ssid, channel: preset.channel, isOpen: preset.isOpen, selectAfterSave: false)
        }
        return true
    }
    private var pendingVehicleIcon: Data? { pendingConnectionSettings.value("vehicleIcon", fallback: customVehicleIcon) }
    private func setNextVehicleIcon(_ png: Data?) {
        guard canEditNextConnectionSettings else { return }
        if usesPendingConnectionSettings {
            stageConnectionSetting("vehicleIcon", current: customVehicleIcon, value: png) { data in
                UserDefaults.standard.set(data, forKey: Self.customVehicleIconKey)
            }
        } else { UserDefaults.standard.set(png, forKey: Self.customVehicleIconKey); reloadVisibleSettings() }
    }
    private var usesPendingConnectionSettings: Bool { modeControl.selectedSegmentIndex == 1 && (running || !pendingConnectionSettings.isEmpty || pendingSettingsRefreshID != nil || connectionRefreshRecovery != nil) }
    private var canStageConnectionSettings: Bool {
        modeControl.selectedSegmentIndex == 1 && !waitingForNetwork && pendingSettingsRefreshID == nil && connectionRefreshRecovery == nil &&
            !derPlayIdentityImporting && !automotiveTestActive && !wifiJoinPending && !wifiAddSavePending && !physicalSafeArea.isCalibrating
    }
    private var canEditNextConnectionSettings: Bool { wholeConnectionTarget == nil && (usesPendingConnectionSettings ? canStageConnectionSettings : connectionSettingsEditable) }
    private var connectionRefreshCanCancel: Bool {
        connectionRefreshRecovery != nil && pendingSettingsRefreshID == nil && !running && !waitingForNetwork
    }
    private var showsPendingRefresh: Bool { pendingSettingsRefreshID != nil || (running && !waitingForNetwork && !pendingConnectionSettings.isEmpty) }
    private func pendingKey(_ control: UIControl) -> String { "control.\(ObjectIdentifier(control))" }
    private func pendingSettingsChanged(reload: Bool = true) {
        refreshHomePlaybackMaterial()
        if reload { reloadVisibleSettings() }
    }
    private func stageConnectionSetting<T: Equatable>(_ key: String, current: T, value: T, priority: Int = 0,
        reload: Bool = true, prepare: @escaping (T) -> Void = { _ in }, commit: @escaping (T) -> Void) {
        guard canStageConnectionSettings, wholeConnectionTarget == nil else { return }
        pendingConnectionSettings.stage(key, current: current, value: value, priority: priority, prepare: prepare, commit: commit)
        pendingSettingsChanged(reload: reload)
    }
    private func pendingChoice(_ live: ChoiceMenu, key explicitKey: String? = nil, commitOverride: ((Int) -> Void)? = nil) -> ChoiceMenu {
        guard usesPendingConnectionSettings else { return live }
        let key = explicitKey ?? pendingKey(live)
        let current = live.selectedSegmentIndex
        let draft = live.pendingCopy(selection: pendingConnectionSettings.value(key, fallback: current))
        draft.isEnabled = canStageConnectionSettings
        let scope = settingsOutputChoice
        draft.addAction(UIAction { [weak self, weak draft] _ in
            guard let self, let draft, self.usesPendingConnectionSettings, self.settingsOutputChoice == scope else { return }
            self.stageConnectionSetting(key, current: current, value: draft.selectedSegmentIndex,
                prepare: { live.selectedSegmentIndex = $0 }, commit: { value in
                    if let commitOverride { commitOverride(value) }
                    else { live.sendActions(for: .valueChanged) }
                })
        }, for: .valueChanged)
        return draft
    }
    private func pendingSwitch(_ live: UISwitch) -> UISwitch {
        guard usesPendingConnectionSettings else { return live }
        let key = pendingKey(live), current = live.isOn
        let draft = UISwitch()
        draft.isOn = pendingConnectionSettings.value(key, fallback: current)
        draft.isEnabled = canStageConnectionSettings
        let scope = settingsOutputChoice
        draft.addAction(UIAction { [weak self, weak draft] _ in
            guard let self, let draft, self.usesPendingConnectionSettings, self.settingsOutputChoice == scope else { return }
            self.stageConnectionSetting(key, current: current, value: draft.isOn,
                prepare: { live.isOn = $0 }, commit: { _ in live.sendActions(for: .valueChanged) })
        }, for: .valueChanged)
        return draft
    }
    private func pendingField(_ live: UITextField) -> UITextField {
        guard usesPendingConnectionSettings else { return live }
        let key = pendingKey(live), current = live.text ?? ""
        let draft = UITextField()
        draft.text = pendingConnectionSettings.value(key, fallback: current)
        draft.placeholder = live.placeholder; draft.keyboardType = live.keyboardType
        draft.returnKeyType = .done; draft.isEnabled = canStageConnectionSettings
        draft.addTarget(draft, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        let toolbar = UIToolbar()
        toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak draft] _ in draft?.resignFirstResponder() })]
        toolbar.sizeToFit(); draft.inputAccessoryView = toolbar
        let scope = settingsOutputChoice
        draft.addAction(UIAction { [weak self, weak draft] _ in
            guard let self, let draft, draft.markedTextRange == nil, self.usesPendingConnectionSettings, self.settingsOutputChoice == scope else { return }
            self.stageConnectionSetting(key, current: current, value: draft.text ?? "", reload: false,
                prepare: { live.text = $0 }, commit: { _ in live.sendActions(for: .editingDidEnd) })
        }, for: [.editingChanged, .editingDidEnd])
        draft.addAction(UIAction { [weak self] _ in DispatchQueue.main.async { self?.reloadVisibleSettings() } }, for: .editingDidEnd)
        return draft
    }
    private func pendingDockPosition(output: Int) -> DerPlayDockPosition {
        pendingConnectionSettings.value("dock.\(output)", fallback: DerPlayDockPosition.saved(output: output))
    }
    private func pendingAreaKey(output: Int, instrument: String?) -> String { "area.\(output).\(instrument ?? "")" }
    private func pendingSettingsError() -> String? {
        if let target = wholeConnectionTarget {
            do {
                guard canStageWholeConnection else { throw DerPlayProfileError.unavailable }
                try validateConnectionProfileReferences(target.snapshot)
                return nil
            } catch { return profileMessage(error) }
        }
        if let choice = pendingOutputChoice, outputChoiceIndex(choice) == nil { return CWL("待应用的互联模式已不存在，请重新选择或取消修改。") }
        if let preset = pendingWiFiPreset, !editableWiFiPresets.contains(preset) { return CWL("待应用的 Wi-Fi 配置已变化，请重新选择或取消修改。") }
        // Validate the combined browser port pair before stopping the old session.
        let http = pendingConnectionSettings.value(pendingKey(videoOutputPortField), fallback: videoOutputPortField.text ?? "")
        let https = pendingConnectionSettings.value(pendingKey(secureVideoOutputPortField), fallback: secureVideoOutputPortField.text ?? "")
        if http != (videoOutputPortField.text ?? "") || https != (secureVideoOutputPortField.text ?? "") {
            guard let a = portNumber(http) else { return CWL("HTTP 端口请输入 1–65535。") }
            let b = https.isEmpty ? (a < UInt16.max ? a + 1 : 9889) : portNumber(https)
            guard let b else { return CWL("HTTPS 端口请输入 1–65535，或留空使用默认值。") }
            guard a != b else { return CWL("HTTP 和 HTTPS 端口不能相同。") }
        }
        return nil
    }
    @discardableResult private func applyPendingConnectionSettings() -> Bool {
        guard !running, !waitingForNetwork else { return false }
        guard !pendingConnectionSettings.isEmpty else { return true }
        if let target = wholeConnectionTarget { return applyWholeConnectionTarget(target) }
        let edits = pendingWiFiEdits
        let selection = pendingWiFiPreset
        guard persistPendingWiFiEdits(edits) else { return false }
        let count = pendingConnectionSettings.count
        let apply = pendingConnectionSettings.take()
        apply()
        // Password-only edits have identical preset metadata; explicitly reload
        // the selected credentials even when no wifiPreset entry was necessary.
        if let selection, edits[selection.ssid] != nil { applyWiFiPreset(selection) }
        log("Deferred connection preferences applied: count=\(count)")
        updateVideoAspect()
        refreshConnectionProfilePresentation()
        pendingSettingsChanged()
        return true
    }
    private func refreshCarPlayWithPendingSettings() {
        guard running, !waitingForNetwork, pendingSettingsRefreshID == nil,
              canStageConnectionSettings, !importingVehicleIcon, !pendingConnectionSettings.isEmpty else { return }
        guard !isCallTransitionProtected else { alert(CWL("刷新 CarPlay"), CWL("通话结束后再刷新 CarPlay。")); return }
        if let error = pendingSettingsError() { alert(CWL("刷新 CarPlay"), error); return }
        if let target = wholeConnectionTarget { beginWholeConnectionRefresh(target); return }
        log("Deferred connection refresh requested: count=\(pendingConnectionSettings.count)")
        stop(reason: "settings-refresh")
        let token = UUID()
        pendingSettingsRefreshID = token
        localStartupID = token
        startButton.isEnabled = false
        statusLabel.text = CWL("正在刷新 CarPlay…")
        pendingSettingsChanged()
        // Same settling interval as the existing automatic restart, but manual
        // refresh uses a fresh normal start, never automatic-recovery state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.pendingSettingsRefreshID == token else { return }
            self.pendingSettingsRefreshID = nil
            self.startButton.isEnabled = self.projectionAvailable && !self.derPlayIdentityImporting
            guard !self.running, !self.waitingForNetwork, self.localStartupID == token,
                  self.canStageConnectionSettings, !self.isCallTransitionProtected, UIApplication.shared.applicationState == .active else {
                self.pendingSettingsChanged(); return
            }
            if let error = self.pendingSettingsError() {
                self.pendingSettingsChanged(); self.alert(CWL("刷新 CarPlay"), error); return
            }
            guard self.applyPendingConnectionSettings() else { self.pendingSettingsChanged(); return }
            self.toggleReceiver()
            self.pendingSettingsChanged()
        }
    }
    /// Whole-connection refresh is the only path that owns a complete rollback
    /// target. Key-level/device operations keep their existing protected path.
    private func beginWholeConnectionRefresh(_ target: DerPlayConnectionTarget) {
        guard connectionRefreshRecovery == nil, canStageWholeConnection else { return }
        do {
            var snapshot = try captureConnectionProfile()
            try validateConnectionProfileReferences(snapshot)
            let active = try connectionProfiles.load().active
            let matching = active.flatMap { $0.snapshot.matches(snapshot) ? $0 : nil }
            snapshot.modePreferences = matching?.snapshot.modePreferences
            let original = DerPlayConnectionTarget(profileID: matching?.id, snapshot: snapshot)
            let recovery = DerPlayConnectionRefreshRecovery(original: original, target: target)
            connectionRefreshRecovery = recovery
            failedConnectionRefreshTarget = nil
            connectionDraftCache.discard(.failedRefresh)
            refreshRecoveryRequiresManualStart = false
            stop(reason: "settings-refresh")
            pendingSettingsRefreshID = recovery.id
            localStartupID = recovery.id
            startButton.isEnabled = false
            statusLabel.text = CWL("正在刷新 CarPlay…")
            pendingSettingsChanged()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.connectionRefreshRecovery?.id == recovery.id,
                      self.pendingSettingsRefreshID == recovery.id else { return }
                self.pendingSettingsRefreshID = nil
                self.startButton.isEnabled = self.projectionAvailable && !self.derPlayIdentityImporting
                guard !self.running, !self.waitingForNetwork, self.localStartupID == recovery.id,
                      !self.isCallTransitionProtected, UIApplication.shared.applicationState == .active,
                      self.pendingSettingsError() == nil,
                      self.applyWholeConnectionTarget(target, reportFailure: false) else {
                    self.connectionRefreshStartupFailed(); return
                }
                guard self.connectionRefreshRecovery?.beginTarget() == true else { return }
                self.watchConnectionRefreshStartup(recovery.id, phase: .targetStarting)
                self.toggleReceiver()
                self.pendingSettingsChanged()
            }
        } catch {
            // No stop occurred. The old connection is still running.
            alert(CWL("刷新 CarPlay"), profileMessage(error))
        }
    }

    private func watchConnectionRefreshStartup(_ id: UUID, phase: DerPlayConnectionRefreshRecovery.Phase) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.connectionRefreshRecovery?.id == id,
                  self.connectionRefreshRecovery?.phase == phase else { return }
            let safe = UIApplication.shared.applicationState == .active && !self.isCallTransitionProtected && !self.physicalSafeArea.isCalibrating && self.carLinkPairingAlert == nil
            if self.connectionRefreshRecovery?.tick(foregroundAndSafe: safe) == true {
                self.stop(reason: "connection-refresh-startup-timeout")
            } else {
                self.watchConnectionRefreshStartup(id, phase: phase)
            }
        }
    }

    private func connectionRefreshStartupFailed() {
        guard let recovery = connectionRefreshRecovery else { return }
        switch connectionRefreshRecovery?.fail() {
        case .restoreOriginal:
            // Failed target is retained for explicit editing, never silently
            // re-staged on the next start. The rollback uses the frozen original.
            failedConnectionRefreshTarget = recovery.target
            pendingConnectionSettings.clear()
            pendingSettingsRefreshID = nil
            pendingSettingsChanged()
            log("Connection refresh failed; attempting original configuration once")
            statusLabel.text = CWL("刷新失败，正在恢复原连接…")
            modeControl.isEnabled = false
            setPlaybackActionTitle(CWL("取消连接"))
            refreshHomePlaybackMaterial()
            scheduleOriginalConnectionRestore(recovery.id)
        case .finishFailed:
            finishConnectionRefreshFailure(CWL("原配置已恢复，但原连接未能重新启动。请检查设备后手动启动。"))
        default: break
        }
    }

    private func scheduleOriginalConnectionRestore(_ id: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let recovery = self.connectionRefreshRecovery,
                  recovery.id == id, recovery.phase == .restoring else { return }
            // A background or call-protected transition never initiates a start.
            guard UIApplication.shared.applicationState == .active, !self.isCallTransitionProtected else {
                self.scheduleOriginalConnectionRestore(id); return
            }
            guard !self.running, !self.waitingForNetwork, self.canStageWholeConnection, self.profileDeviceOperationsIdle else {
                self.finishConnectionRefreshFailure(CWL("无法安全恢复原配置，未自动启动连接。")); return
            }
            do {
                try self.restoreConnectionTarget(recovery.original)
            } catch {
                self.finishConnectionRefreshFailure(CWL("无法安全恢复原配置，未自动启动连接。")); return
            }
            guard self.connectionRefreshRecovery?.beginOriginal() == true else { return }
            self.log("Original connection configuration restored; requesting normal startup")
            self.watchConnectionRefreshStartup(id, phase: .originalStarting)
            self.toggleReceiver()
        }
    }

    private func finishConnectionRefreshFailure(_ message: String) {
        connectionRefreshRecovery = nil
        pendingSettingsRefreshID = nil
        refreshRecoveryRequiresManualStart = true
        modeControl.isEnabled = true
        setPlaybackActionTitle(CWL("启动本机 CarPlay"))
        startButton.isEnabled = projectionAvailable && !derPlayIdentityImporting
        pendingSettingsChanged()
        statusLabel.text = message
        log("Connection refresh recovery ended without source video; manual start required")
        if (settingsNavigation ?? self).presentedViewController == nil { alert(CWL("刷新 CarPlay"), message) }
    }

    private func connectionRefreshSourceReady() {
        guard let phase = connectionRefreshRecovery?.sourceReady() else { return }
        connectionRefreshRecovery = nil
        pendingSettingsRefreshID = nil
        refreshRecoveryRequiresManualStart = false
        if phase == .originalStarting {
            log("Connection refresh rollback: original source video ready")
            statusLabel.text = CWL("原连接已恢复 CarPlay 源画面。")
        } else {
            failedConnectionRefreshTarget = nil
            log("Connection refresh: target source video ready")
        }
        pendingSettingsChanged()
    }

    private func cancelConnectionRefreshRecovery() {
        guard let recovery = connectionRefreshRecovery else { return }
        connectionRefreshRecovery = nil
        if pendingSettingsRefreshID == recovery.id { pendingSettingsRefreshID = nil }
        refreshRecoveryRequiresManualStart = true
        log("Connection refresh recovery cancelled by explicit stop")
    }

    private var fetchingNetwork = false
    private var canDetectWiFiName: Bool { (Bundle.main.object(forInfoDictionaryKey: "TDSWiFiNameDetection") as? String) == "YES" }
    /// The settings sheet while it is shown.
    private weak var settingsNavigation: UINavigationController?
    private let transportProbeButton = UIButton(type: .system)
    private let orientationControl = ChoiceMenu(items: [CWL("横屏"), CWL("竖屏")])
    private let carLifeDirectionControl = ChoiceMenu(items: [CWL("自动"), CWL("横屏"), CWL("竖屏")])
    private var carLifeCanvasDirection: ProjectionConfigurationPolicy.CarLifeCanvasDirection {
        .init(rawValue: carLifeDirectionControl.selectedSegmentIndex) ?? .report
    }
    private var carLifePreparedConfiguration: ReceiverConfiguration?
    private var carLifeSourceRecoveryAttempted = false
    private let wifiPathMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private var networkStartupTask: Task<Void, Never>?
    private var waitingForNetwork = false { didSet { refreshHomePlaybackMaterial(); scheduleDashboardRefresh() } }
    private var networkStartupRecovery = NetworkStartupRecovery()
    private var localStartupID: UUID?
    private let aspectRatioControl = ChoiceMenu(items: [CWL("预设比例")] + ReceiverConfiguration.aspectRatios.map(\.title))
    private let resolutionControl = ChoiceMenu(items: [CWL("低清"), CWL("标清"), CWL("高清")])
    private let frameRateControl = ChoiceMenu(items: [CWL("自动"), "30 FPS", "60 FPS"])
    private let easyConnFPSControl = ChoiceMenu(items: ["30 FPS（兼容）", "60 FPS（实验）", "自动匹配帧率"])
    private var easyConnDiscoveryToken: UUID?
    private let codecControl = ChoiceMenu(items: [CWL("自动"), "H.264", "H.265"])
    /// 0 = follow the head unit's screen, 1 = the fixed resolution.
    private let sizeModeControl = ChoiceMenu(items: [CWL("跟随车机"), CWL("固定尺寸")])
    private let autoRestartSwitch = UISwitch()
    private let performanceControl = ChoiceMenu(items: BrowserPerformance.allCases.map(\.title))
    private let showTouchesSwitch = UISwitch()
    private static let customVehicleIconKey = "customVehicleButtonPNG"
    private static let customHomeBackdropKey = "derplay.homeBackdropPNG"
    private static let customHomePreviewImageKey = "derplay.homePreviewIdlePNG"
    private var customVehicleIcon: Data? { UserDefaults.standard.data(forKey: Self.customVehicleIconKey) }
    private var customHomeBackdrop: Data? { UserDefaults.standard.data(forKey: Self.customHomeBackdropKey) }
    private var customHomePreviewImage: Data? { UserDefaults.standard.data(forKey: Self.customHomePreviewImageKey) }
    private var importingVehicleIcon = false
    private var importingHomeBackdrop = false
    private enum PhotoImportPurpose { case vehicleIcon, draftVehicleIcon(UUID), homeBackdrop(previewSize: CGSize) }
    private var photoImportPurpose: PhotoImportPurpose?
    private var homeBackdropTimer: Timer?
    private var homeBackdropInitialized = false
    private var renderedBackdropData: Data?
    private static let homeThemeKey = "derplay.homeTheme.v287"
    private var renderedHomeTheme: String?
    private static let homeMusicFollowsKey = "derplay.homeMusicFollows"
    private static let lastHomePresetKey = "derplay.lastHomePreset"
    private static let homePreviewSelectionKey = "derplay.homePreviewSelection"
    private var lastHomePreset: String {
        let saved = UserDefaults.standard.string(forKey: Self.lastHomePresetKey) ?? "crimson"
        return DerPlayGlassPalette.themePresets.contains(where: { $0.id == saved }) ? saved : "crimson"
    }
    // Migrate the original mutually exclusive selection without changing existing appearance.
    private var homeTheme: String {
        let saved = UserDefaults.standard.string(forKey: Self.homeThemeKey) ?? "automatic"
        if saved == "custom", customHomeBackdrop != nil { return saved }
        if DerPlayGlassPalette.themePresets.contains(where: { $0.id == saved }) { return saved }
        return saved == "automatic" && customHomeBackdrop != nil ? "custom" : lastHomePreset
    }
    private var homeMusicFollows: Bool {
        let defaults = UserDefaults.standard
        if let saved = defaults.object(forKey: Self.homeMusicFollowsKey) as? Bool { return saved }
        return (defaults.string(forKey: Self.homeThemeKey) ?? "automatic") == "automatic"
    }
    private func selectHomeTheme(_ id: String) {
        // Persist migration before changing selection; theme and music are independent.
        let defaults = UserDefaults.standard
        let previous = homeTheme
        defaults.set(homeMusicFollows, forKey: Self.homeMusicFollowsKey)
        if DerPlayGlassPalette.themePresets.contains(where: { $0.id == id }) {
            defaults.set(id, forKey: Self.lastHomePresetKey)
        } else if id == "custom", DerPlayGlassPalette.themePresets.contains(where: { $0.id == previous }) {
            defaults.set(previous, forKey: Self.lastHomePresetKey)
        }
        defaults.set(id, forKey: Self.homeThemeKey)
        refreshHomeBackdrop(force: true)
        reloadVisibleSettings()
    }
    private func saveHomePreview(_ png: Data, selection: CGRect, newBackground: Data?) {
        let defaults = UserDefaults.standard
        if let newBackground {
            // Resolve the prior theme before storing the image, which may affect legacy automatic selection.
            let previous = homeTheme
            defaults.set(homeMusicFollows, forKey: Self.homeMusicFollowsKey)
            if DerPlayGlassPalette.themePresets.contains(where: { $0.id == previous }) {
                defaults.set(previous, forKey: Self.lastHomePresetKey)
            }
            defaults.set(newBackground, forKey: Self.customHomeBackdropKey)
        }
        defaults.set(png, forKey: Self.customHomePreviewImageKey)
        defaults.set(DerPlayHomeCropGeometry.encoded(selection), forKey: Self.homePreviewSelectionKey)
        if newBackground != nil { selectHomeTheme("custom") }
        else { refreshHomeBackdrop(force: true); reloadVisibleSettings() }
    }
    private func removeCustomHomeTheme() {
        let defaults = UserDefaults.standard
        let selected = homeTheme == "custom", follows = homeMusicFollows
        defaults.removeObject(forKey: Self.customHomeBackdropKey)
        defaults.removeObject(forKey: Self.customHomePreviewImageKey)
        defaults.removeObject(forKey: Self.homePreviewSelectionKey)
        if selected { defaults.set(lastHomePreset, forKey: Self.homeThemeKey) }
        defaults.set(follows, forKey: Self.homeMusicFollowsKey)
        refreshHomeBackdrop(force: true)
        reloadVisibleSettings()
    }
    private var nativeArtworkWireData: Data?
    private var nativeArtworkData: Data?
    private var nativeArtworkImage: UIImage?
    private var artworkClearGeneration = UUID()
    // R518: the native switch controls automatic PiP on leaving the app.
    private let pictureInPictureSwitch = UISwitch()
    /// What the running session was started with; compared against what the head unit reports.
    private var liveDisplay: DisplayPlan?
    private var startupOperation: DerPlayGeometryAdapter.StartupOperation?
    /// Screen reported by a browser in this run; it wins over the saved default.
    private var reportedLocalAAC: Bool?
    // Endpoint API evidence and fixed transport format are separate facts.
    private var reportedLocalPCM: Bool?
    private var reportedLocalPCMFormat: NativeReceiver.NativePCMFormatSnapshot?
    // Keep the current endpoint report intact; derive music parameters at use.
    private var reportedBrowserDisplay: BrowserDisplay?
    private enum PCMTransportFormat { case signed16LittleEndian }
    private var reportedPCMTransport: PCMTransportFormat?
    // Current route values, not a list of supported formats.
    private var reportedLocalAudioRate: Double?
    private var reportedLocalAudioChannels: Int?
    private var reportedLocalAudioMaxChannels: Int?
    private var reportedH264: Bool?
    private var reportedH265: Bool?
    private var reportedScreen: CarScreen?
    // Fresh CarLife evidence is scoped to a manual connection and its single corrective restart.
    private var carLifeCurrentRequest: ProjectionVideoFormat?
    private var carLifeCorrectionAttempted = false
    private var easyConnCurrentRequest: ProjectionVideoFormat?
    private var easyConnCanvasPreflightPending = false
    private var browserPreflightPending = false
    private var nativeInputCorrectionAttempted = false
    private var nativeInputCorrectionLimitLogged = false
    private var primaryViewer: UUID?
    private var screenAdaptation: DispatchWorkItem?
    private var screenAdaptationID: UUID?
    private let projectionRestart = ProjectionRestartCoordinator()
    // Capability renegotiation is a protocol restart, not a performance restart.
    // It has its own bounded budget so picture-quality changes cannot starve it.
    private var lightLevel: Int { projectionRestart.performance.lightLevel }
    private var instrumentSourceRecovery: NativeReceiver.ReconnectingInstrument?
    private var instrumentRecoveryDeferred = false
    /// CarPlay keys under the inline video.
    private let controlBar = UIStackView()
    private let secureBrowserURLLabel = UILabel()
    private let secureBrowserCopyButton = UIButton(type: .system)
    private let secureBrowserRow = UIStackView()
    private let secureBrowserDisclosure = UIButton(type: .system)
    private let httpsExpandedKey = "browserHTTPSExpanded"
    private var httpsExpanded: Bool { UserDefaults.standard.bool(forKey: httpsExpandedKey) }
    private let browserCard = UIStackView()
    private weak var browserHTTPRow: UIView?
    private weak var browserHTTPCaption: UIView?
    private let zeehoCard = UIStackView()
    private let zeehoCardStatus = UILabel()
    private let zeehoStatus = StatusLabel()
    private let zeehoAddressField = UITextField()
    private let zeehoSEPlusAddressField = UITextField()
    private let qjZeehoAddressField = UITextField()
    private let zeehoSEPlusAutomaticSwitch = UISwitch()
    private let zeeho62AutomaticSwitch = UISwitch()
    private let zeehoSEPlusFrameRateControl = ChoiceMenu(items: ZeehoFrameRate.allCases.map(\.title))
    private let zeehoSEPlusCanvasControl = ChoiceMenu(items: ZeehoCanvas.allCases.map(\.title))
    private let zeehoSEPlusVideoModeControl = ChoiceMenu(items: ZeehoVideoMode.allCases.map(\.title))
    /// AE4i Pro+ 单独可调：帧率、码率、H.264 档位。
    private let zeehoAE4iFrameRateControl = ChoiceMenu(items: ZeehoFrameRate.allCases.map(\.title))
    private let zeehoAE4iBitrateControl = ChoiceMenu(items: ZeehoBitrate.allCases.map(\.title))
    private let zeehoAE4iEncodeProfileControl = ChoiceMenu(items: ZeehoEncodeProfile.allCases.map(\.title))
    private var selectedZeehoCanvas: ZeehoCanvas {
        ZeehoCanvas(rawValue: zeehoSEPlusCanvasControl.selectedSegmentIndex) ?? .wide
    }
    private var selectedZeehoVideoMode: ZeehoVideoMode {
        guard outputMode == .zeehoSEPlus else { return .transcode }
        let mode = ZeehoVideoMode(rawValue: zeehoSEPlusVideoModeControl.selectedSegmentIndex) ?? .transcode
        return mode.effective(for: selectedZeehoFrameRate)
    }
    private var audioRouteDescription: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map { "\($0.portName)（\($0.portType.rawValue)）" }.joined(separator: "、")
    }
    private var selectedZeehoFrameRate: ZeehoFrameRate {
        if outputMode == .zeehoAE4i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3 { return selectedZeehoAE4iFrameRate }
        guard outputMode == .zeehoSEPlus else { return .fps25 }
        let rates = ZeehoFrameRate.allCases
        let index = max(0, min(zeehoSEPlusFrameRateControl.selectedSegmentIndex, rates.count - 1))
        return rates[index]
    }
    private var selectedZeehoAE4iFrameRate: ZeehoFrameRate {
        let rates = ZeehoFrameRate.allCases
        let index = max(0, min(zeehoAE4iFrameRateControl.selectedSegmentIndex, rates.count - 1))
        return rates[index]
    }
    private var selectedZeehoAE4iBitrate: ZeehoBitrate {
        let options = ZeehoBitrate.allCases
        let index = max(0, min(zeehoAE4iBitrateControl.selectedSegmentIndex, options.count - 1))
        return options[index]
    }
    private var selectedZeehoAE4iEncodeProfile: ZeehoEncodeProfile {
        let options = ZeehoEncodeProfile.allCases
        let index = max(0, min(zeehoAE4iEncodeProfileControl.selectedSegmentIndex, options.count - 1))
        return options[index]
    }
    private var usesAutomaticZeehoAddress: Bool {
        if outputMode == .zeehoSEPlus { return zeehoSEPlusAutomaticSwitch.isOn }
        if outputMode == .zeehoAE5i { return true }
        return (outputMode == .zeeho || outputMode == .zeehoAE4i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3) && zeeho62AutomaticSwitch.isOn
    }
    private var activeZeehoAddressField: UITextField {
        if outputMode == .qjSaisai450 { return qjZeehoAddressField }
        return outputMode == .zeehoSEPlus ? zeehoSEPlusAddressField : zeehoAddressField
    }
    private func updateZeehoStatus(_ message: String) {
        zeehoStatus.text = message
        zeehoCardStatus.text = message
    }
    private let motorcycleCard = UIStackView()
    private var motorcycleCardInstructions: UILabel?
    private let motorcycleCardStatus = UILabel()
    private let motorcycleStatus = StatusLabel()
    private let motorcycleAddressField = UITextField()
    private let vogeTestPatternButton = UIButton(type: .system)
    private let vogeTestOutput = CfmotoOutput(name: "voge250rr-test-pattern", makeInputFlow: { VideoOutputFlow() })
    private var vogeTestSessionID: UUID?
    private var automotiveTestActive = false
    private let eryaVideoPortField = UITextField()
    private let eryaControlPortField = UITextField()
    private var motorcycleLoadedAddressKey: String?
    private var motorcycleScanner: ThinkerRideBLE?
    private var motorcycleScanGeneration = 0
    private var motorcycleBluetoothKey: String { "motorcycleBLE-" + (outputMode.motorcycleProfile?.rawValue ?? "") }
    private var motorcycleAddressKey: String { "motorcycleIP-" + (outputMode.motorcycleProfile?.rawValue ?? "") }
    private func updateMotorcycleStatus(_ message: String) { motorcycleStatus.text = message; motorcycleCardStatus.text = message }

    private let cfmotoCard = UIStackView()
    private let cfmotoCardStatus = UILabel()
    private let cfmotoStatus = StatusLabel()
    private let cfmotoAddressField = UITextField()
    private let instrumentAutoStartSwitch = UISwitch()
    private let connectionAutoStartSwitch = UISwitch()
    private var instrumentAutoStartTimer: Timer?
    private var deviceAutoStart = DeviceAutoStart<AutomotiveEasyConnAdapter.NetworkKey>()
    private var ninebotAutoStartProbe: NinebotOutput.DiscoveryProbe?
    private var automotiveAutoStartEnabled: Bool { UserDefaults.standard.bool(forKey: AutomotiveEasyConnAdapter.autoStartKey) }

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
    }
    private let eylinkCard = UIStackView()
    private let eylinkCardStatus = UILabel()
    private let eylinkStatus = StatusLabel()
    private let eylinkAddressField = UITextField()
    /// EYLink 输出只保留 820R（500RR 改用 ZxMoto 预设）。车机 OK 实测镜像窗口 800×368；
    /// CarPlay 画布按同比例 2 倍声明 1600×736，再由 EYLink 输出精确缩小 0.5。
    private var eylinkProfile: EylinkProfile? {
        outputMode == .zxmoto820r ? .zxmoto820r : nil
    }
    private func updateEylinkStatus(_ message: String) {
        eylinkStatus.text = message
        eylinkCardStatus.text = message
    }
    private let ninebotCard = UIStackView()
    private static let ninebotVehicleInstructions = CWL("让 iPhone 加入车机 Wi-Fi。配对并选择车辆后，DerPlay 会在启动投屏时自动开启车机导航。")
    private var ninebotInstructions: String {
        return outputMode == .ninebot
            ? CWL("连接车机 Wi-Fi，先启动本机 CarPlay。没有画面时，再到九号出行开启投屏导航。")
            : CWL("加入车机 Wi-Fi 后，先在这里启动 CarPlay，再到九号出行开启投屏导航，并让九号出行留在后台。")
    }
    private let ninebotCardStatus = UILabel()
    private let ninebotStatus = StatusLabel()
    private let ninebotAddressField = UITextField()
    private let ninebot43AddressField = UITextField()
    private var ninebotVehicle: NinebotVehicleConnection?
    private var ninebotCardInstructions: UILabel?
    private let ninebotVehicleAutoWakeSwitch = UISwitch()
    private static let ninebotVehicleAutoWakeKey = "ninebot43VehiclePairingExperiment"
    private let ninebotVehicleButton = UIButton(type: .system)
    private let ninebotQuickRePairButton = UIButton(type: .system)
    private let ninebotVehicleStatus = UILabel()
    private var ninebotVehicleObservation: AnyCancellable?
    private var requestedVehicleProjection = false
    private var activeNinebotAddressField: UITextField { outputMode == .ninebot43 ? ninebot43AddressField : ninebotAddressField }
    private var offersNinebotVehicleAutoWake: Bool {
        modeControl.selectedSegmentIndex != 2 && outputMode.ninebotMode != nil
    }

    private var ninebotVehicleProfileSuffix: String {
        switch outputMode.ninebotMode {
        case .fiveInch: return ".5inch"
        case .sevenInch: return ".7inch"
        default: return ""
        }
    }
    private var ninebotVehicleProfileEnabledKey: String {
        Self.ninebotVehicleAutoWakeKey + ninebotVehicleProfileSuffix
    }

    private var supportsNinebotVehicle: Bool {
        offersNinebotVehicleAutoWake && ninebotVehicleAutoWakeSwitch.isOn
    }
    private var settingsSupportsNinebotVehicle: Bool {
        guard settingsOutputDiffers else { return supportsNinebotVehicle }
        let suffix: String
        switch settingsOutputMode.ninebotMode {
        case .fiveInch: suffix = ".5inch"
        case .sevenInch: suffix = ".7inch"
        case .fourThreeInch: suffix = ""
        case nil: return false
        }
        let key = Self.ninebotVehicleAutoWakeKey + suffix
        return pendingConnectionSettings.value("nextPreference.\(key)", fallback: UserDefaults.standard.object(forKey: key) as? Bool ?? true)
    }

    private var retriesNinebotNavigation: Bool {
        supportsNinebotVehicle && (outputMode == .ninebot43 || outputMode == .ninebotSeven)
    }

    private func updateNinebotStatus(_ message: String) {
        ninebotStatus.text = message
        ninebotCardStatus.text = message
    }
    private func refreshNinebotQuickRePairButton() {
        guard supportsNinebotVehicle, let ninebotVehicle else {
            ninebotQuickRePairButton.isHidden = true
            return
        }
        let hasSelected = ninebotVehicle.garage.selected != nil
        ninebotQuickRePairButton.isHidden = !hasSelected
        guard hasSelected else { return }
        if ninebotVehicle.isPairing {
            ninebotQuickRePairButton.configuration?.title = CWL("取消配对")
            ninebotQuickRePairButton.isEnabled = !running && !waitingForNetwork
        } else {
            ninebotQuickRePairButton.configuration?.title = CWL("一键重新配对（按 P 键）")
            ninebotQuickRePairButton.isEnabled = !running && !waitingForNetwork && ninebotVehicle.canQuickRePair
        }
    }
    private let tailingCard = UIStackView()
    private let tailingCardTitle = UILabel()
    private var tailingCardHelp: UILabel?
    private let tailingCardStatus = UILabel()
    private let tailingAddressField = UITextField()
    private let tailingSevenAddressField = UITextField()
    private let tailingStatus = StatusLabel()
    private func updateTailingStatus(_ message: String) {
        tailingStatus.text = message; tailingCardStatus.text = message
    }
    private let zxmotoAddressField = UITextField()
    private let zxmotoPortField = UITextField()
    private let zxmotoStatus = StatusLabel()
    private func updateZxMotoStatus(_ message: String) { zxmotoStatus.text = message }
    private let carLinkCard = UIStackView()
    private let carLinkCardStatus = UILabel()
    private let carLifeCard = UIStackView()
    private let carLifeCardStatus = UILabel()
    private let browserURLLabel = UILabel()
    private let browserViewersLabel = StatusLabel()
    private let browserCopyButton = UIButton(type: .system)
    private let bluetoothSetupSwitch = UISwitch()
    private var needsNetworkDetails: Bool { modeControl.selectedSegmentIndex != 0 || bluetoothSetupSwitch.isOn }
    private let startButton = UIButton(type: .system)
    private var playbackUsesGlass = false
    private let connectionProfiles = DerPlayConnectionProfileStore()
    private var profileRefreshWork: DispatchWorkItem?
    private var displayedConnectionName: String?
    private var detachedConnectionDraft: DerPlayConnectionDraft?
    private var connectionDraftCache = DerPlayConnectionDraftCache()
    private var connectionDraftEntry: DerPlayConnectionDraftCache.Entry?
    private var connectionDraftUnavailable = false

    private func leaveConnectionDraft() {
        if let draft = detachedConnectionDraft, let entry = connectionDraftEntry { connectionDraftCache.retain(draft, at: entry) }
        detachedConnectionDraft = nil
        connectionDraftEntry = nil
        connectionDraftUnavailable = false
    }

    private func openConnectionDraft(_ entry: DerPlayConnectionDraftCache.Entry,
                                     acceptingCache: (DerPlayConnectionDraft) -> Bool = { _ in true },
                                     make: () throws -> DerPlayConnectionDraft) throws {
        leaveConnectionDraft()
        let cached = connectionDraftCache.resume(entry)
        detachedConnectionDraft = try cached.flatMap { acceptingCache($0) ? $0 : nil } ?? make()
        connectionDraftEntry = entry
    }
    private var wholeConnectionTarget: DerPlayConnectionTarget? {
        pendingConnectionSettings.value("wholeConnection", fallback: Optional<DerPlayConnectionTarget>.none)
    }
    private weak var connectionEditor: SettingsPageController?
    private weak var profileNavigation: DerPlayGlassNavigationController?
    private var settingsLayerConnectionOnly = true
    private let homeControlProgressView = DerPlayHomeConnectionProgressView()
    private let homeControlModeTapButton = UIButton(type: .system)
    // One real, live home composition. UIKit rotates its ancestor; only its
    // center moves during the transition, never its internal viewport size.
    private let homeContainer = UIView()
    private let homeSafeAreaGuide = UILayoutGuide()
    private var homeSafeAreaConstraints: [NSLayoutConstraint] = []
    private var homeGeometryFrozen = false
    private var homeScrollWasEnabled = true
    private let playbackHomeSlot = UIView()
    private let homeControlModeLabel = UILabel()
    private let homeControlOutputLabel = UILabel()
    private weak var homePlaybackRow: UIStackView?
    private weak var homeControlCard: DerPlayHomeControlCard?
    private var lastHomeCornerDiagnostic: String?
    private var homePlaybackHeight: NSLayoutConstraint?
    private weak var elasticHomeTitleLabel: UILabel?
    private var elasticHomeTitleTop: NSLayoutConstraint?
    private var elasticHomeTitleHeight: NSLayoutConstraint?
    private var elasticHomeCardBottom: NSLayoutConstraint?
    private var appliedHomeElasticLayout: DerPlayHomeElasticLayout?

    // Equal halves about the progress track: center the controls in the lower half.
    private static func homeControlMetrics(compact: Bool) -> (buttonHeight: CGFloat, margins: NSDirectionalEdgeInsets) {
        let buttonHeight: CGFloat = compact ? 52 : 56
        let padding: CGFloat = compact ? 10 : 14
        return (buttonHeight, NSDirectionalEdgeInsets(top: buttonHeight + 3 * padding, leading: 12, bottom: padding, trailing: 12))
    }
    private static let homeFlexibleGapMinimum: CGFloat = 12
    private var connectionControlLayer: ConnectionControlLayer?
    private var pendingFullscreenAfterConnectionClose = false
    // DerPlay presentation only; Build25 remains the session and settings owner.
    private let derPlayShell = DerPlayShellCoordinator()
    private let physicalSafeArea = DerPlayPhysicalSafeAreaService()
    private let derPlayAppearance = DerPlayAppearanceService()
    private let heading = UILabel()
    private let explanation = UILabel()
    private let statusLabel = StatusLabel()
    private let startupHint = StatusLabel()
    private var startupHintTask: DispatchWorkItem?
    private var startupHintGeneration = UUID()
    private let connectionHelp = UILabel()
    private let logView = UITextView()
    private let debugModeSwitch = UISwitch()
    private let videoSurface = H264Surface()
    private let inlineVideoContainer = UIView()
    private var inlinePreviewRotated = false
    private var sessionPreviewCrop: DerPlayGeometryAdapter.PreviewCrop?
    private var appliedInlineOperation: DerPlayGeometryAdapter.PreviewCrop?
    private var inlineCropCenterX: NSLayoutConstraint?
    private var inlineCropCenterY: NSLayoutConstraint?
    private var homePreviewRecheckPending = false
    private var homePreviewHasAppeared = false
    private var inlineGeometryTransitionID: UUID?
    private var inlinePreviewVisibleRect: CGRect?
    private var inlineVideoConstraints: [NSLayoutConstraint] = []
    private lazy var pictureInPicture = CarPlayPictureInPicture(surface: videoSurface)
    private let keepAlive = BackgroundKeepAlive()
    private let headUnitOutput = ChoiceMenu(items: HeadUnitOutput.menuOrder.map(\.title), wrapsTitle: true)
    private enum HeadUnitOutput: Int {
        // Persisted in headUnitOutputV2. Append new modes after existing values.
        case browser, carLife, tailing = 3, ninebot, zeeho, ninebotSeven, ninebot43, zeehoSEPlus, zeehoAE2, cfmoto5, cfmoto62, cfmoto700MT, cfmoto800MT, cfmoto675SRR, benelliTRK, vogeDS800X, zontes368E, zontes368G, zontes703RR, qjSRT550, kove625X, moriniXCape1200, kove450Rally, kove800X, shouqu, zeehoAE4i, koveInstrument, zxmoto25, zxmoto26, ns150la, sundiroNS125LA, ns150gx25, zongshenRT150E, zeehoAE5i
        case kove650, qjSaisai450, qjSaisai600RS, cfmoto500SR, vogeSR150C, kove800XEasyConn, kove800XTravel24, kove450R, kove450RR, kove450RRHighPerf
        case kove450RRManIsland2 = 45
        case kove800XHard = 46
        case shouqu5 = 47, shouqu62 = 48
        case shouqu5JPEG = 49
        // 极核 AE6 系列（Pro/Max/Ultra）：车机上报 2048×968，参数沿用 AE4i Pro+ 档。
        case zxmoto820r = 50
        case zeehoAE6 = 51
        case wuyangNWG150 = 52
        case ufr150vvl = 53
        case tailingSeven = 54
        case benelli552X2024 = 55, benelli552X2024Test2 = 56, benelli552X2025 = 57, benelli552X2026 = 58
        case zeehoAE3 = 59
        case zontes150D = 60
        case cfmoto800MTX = 61
        case voge250RR = 62
        case nwt150Pro2025 = 63
        // Pinned upstream MotoPlay IDs; existing DerPlay IDs stay unchanged.
        case cfmoto450MT = 64, cfmoto450NK = 65, cfmoto675NK = 66, cfmoto800NKAdvanced = 67
        case wuyangNWF150 = 68, storr500 = 69, vogeDS625X = 70
        case carLinkDirect = 201
        case declaredProtocol = 202
        case easyConnGeneric = 203, easyConnGenericLegacy = 204, easyConnGenericAuto = 205
        case automotiveEasyConn = 206
        // Display order is independent of the persisted raw values above.
        static let menuOrder: [Self] = [.browser, .carLinkDirect, .carLife, .automotiveEasyConn, .ninebot43, .ninebot, .ninebotSeven, .tailing, .tailingSeven, .zeeho, .zeehoAE5i, .zeehoSEPlus, .zeehoAE2, .zeehoAE4i, .zeehoAE6, .zeehoAE3, .cfmoto5, .cfmoto62, .cfmoto700MT, .cfmoto800MT, .cfmoto800MTX, .cfmoto675SRR, .shouqu, .shouqu5, .shouqu5JPEG, .shouqu62, .ns150la, .sundiroNS125LA, .ns150gx25, .wuyangNWG150, .nwt150Pro2025, .zongshenRT150E, .ufr150vvl, .zxmoto820r, .zxmoto25, .zxmoto26, .benelli552X2024, .benelli552X2024Test2, .benelli552X2025, .benelli552X2026, .benelliTRK, .vogeDS800X, .zontes150D, .zontes368E, .zontes368G, .zontes703RR, .qjSRT550, .kove625X, .moriniXCape1200, .kove450Rally, .kove800X, .kove650, .qjSaisai450, .qjSaisai600RS, .cfmoto500SR, .vogeSR150C, .voge250RR, .kove800XEasyConn, .kove800XTravel24, .kove450R, .kove450RR, .kove450RRHighPerf, .kove450RRManIsland2, .kove800XHard, .wuyangNWF150, .storr500, .vogeDS625X, .cfmoto450MT, .cfmoto450NK, .cfmoto675NK, .cfmoto800NKAdvanced]
        // Retired DerPlay-only experiment IDs are reserved for preference migration, not selectable.
        var selectableOutput: Self {
            switch self {
            case .easyConnGeneric, .easyConnGenericLegacy, .easyConnGenericAuto: return .automotiveEasyConn
            default: return self
            }
        }
        /// Device telemetry settings are available only for local CarPlay and dedicated instruments.
        var isDedicatedBMSMode: Bool {
            switch self {
            case .browser, .carLife, .carLinkDirect, .automotiveEasyConn,
                 .easyConnGeneric, .easyConnGenericLegacy, .easyConnGenericAuto: return false
            default: return true
            }
        }
        var menuIndex: Int { Self.menuOrder.firstIndex(of: selectableOutput)! }
        var isZXMoto: Bool { self == .zxmoto25 || self == .zxmoto26 }
        var zxmotoPresetAddress: String? {
            switch self {
            case .zxmoto25: return "192.168.13.1"
            case .zxmoto26: return "192.168.21.1"
            default: return nil
            }
        }
        var title: String {
            switch self {
            case .browser: return CWL("浏览器")
            case .carLife: return "CarLife"
            case .automotiveEasyConn: return CWL("亿连")
            case .carLinkDirect: return CWL("CarLink（实验）")
            case .ninebot43: return CWL("九号 4.3 寸")
            case .ninebot: return CWL("九号 5 寸")
            case .ninebotSeven: return CWL("九号 7 寸")
            case .tailing: return CWL("台铃 4.3 寸")
            case .declaredProtocol: return CWL("协议预设车机")
            case .tailingSeven: return CWL("台铃 7 寸") + CWL("（实验）")
            case .zxmoto25: return CWL("张雪 500RR（25）") + CWL("（实验）")
            case .zxmoto26: return CWL("张雪 500RR（26）") + CWL("（实验）")
            case .zeehoAE4i: return CWL("极核 AE4i Pro+ 6.2 寸")
            case .zeehoAE6: return CWL("极核 AE6 Pro 6.2 寸")
            case .zeehoAE5i: return "极核 AE5i/AE5i Pro 6.2 寸"
            case .zeehoAE3: return CWL("极核 AE3 / AE3i 5 寸") + CWL("（实验）")
            case .zeeho: return CWL("极核 AE4 MAX2+ 6.2 寸")
            case .zeehoSEPlus: return CWL("极核 SE+ 5/5.5 寸")
            case .qjSaisai450: return CWL("钱江 赛 450 / 骁 650") + CWL("（实验）")
            case .zeehoAE2: return CWL("极核 AE2 Pro 5 寸")
            case .cfmoto5: return CWL("春风 5 寸")
            case .cfmoto62: return CWL("春风 6.2 寸")
            case .zxmoto820r: return CWL("张雪 820R")
            default: return motorcycleProfile?.menuTitle ?? ""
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
            case .zeehoAE4i: return .zeehoAE4i
            case .zeehoAE6: return .zeehoAE4i
            case .zeehoAE3: return .zeehoAE3
            case .zeehoAE5i: return .zeehoAE5i
            case .zeehoAE2: return .zeehoAE2
            case .zeehoSEPlus, .qjSaisai450: return .zeehoSEPlus
            default: return nil
            }
        }
        var motorcycleProfile: MotorcycleProfile? {
            switch self {
            case .automotiveEasyConn: return .automotiveEasyConn
            case .easyConnGeneric: return .easyConnGeneric
            case .easyConnGenericLegacy: return .easyConnGenericLegacy
            case .easyConnGenericAuto: return .easyConnGenericAuto
            case .cfmoto700MT: return .cfmoto700MT
            case .cfmoto800MT: return .cfmoto800MT
            case .cfmoto800MTX: return .cfmoto800MTX
            case .cfmoto450MT: return .cfmoto450MT
            case .cfmoto450NK: return .cfmoto450NK
            case .cfmoto675NK: return .cfmoto675NK
            case .cfmoto800NKAdvanced: return .cfmoto800NKAdvanced
            case .cfmoto675SRR: return .cfmoto675SRR
            case .benelli552X2024: return .benelli552X2024
            case .benelli552X2024Test2: return .benelli552X2024Test2
            case .benelli552X2025: return .benelli552X2025
            case .benelli552X2026: return .benelli552X2026
            case .benelliTRK: return .benelliTRK
            case .vogeDS800X: return .vogeDS800X
            case .zontes150D: return .zontes150D
            case .voge250RR: return .voge250RR
            case .zontes368E: return .zontes368E
            case .zontes368G: return .zontes368G
            case .zontes703RR: return .zontes703RR
            case .qjSRT550: return .qjSRT550
            case .kove625X: return .kove625X
            case .moriniXCape1200: return .moriniXCape1200
            case .kove450Rally: return .kove450Rally
            case .kove800X: return .kove800X
            case .koveInstrument: return .koveInstrument
            case .kove450RRManIsland2: return .kove450RRManIsland2
            case .shouqu: return .shouqu
            case .shouqu5: return .shouqu5
            case .shouqu5JPEG: return .shouqu5JPEG
            case .shouqu62: return .shouqu62
            case .ns150la: return .ns150la
            case .sundiroNS125LA: return .sundiroNS125LA
            case .ns150gx25: return .ns150gx25
            case .wuyangNWG150: return .wuyangNWG150
            case .wuyangNWF150: return .wuyangNWF150
            case .storr500: return .storr500
            case .vogeDS625X: return .vogeDS625X
            case .nwt150Pro2025: return .nwt150Pro2025
            case .zongshenRT150E: return .zongshenRT150E
            case .kove650: return .kove650
            case .qjSaisai600RS: return .qjSaisai600RS
            case .cfmoto500SR: return .cfmoto500SR
            case .vogeSR150C: return .vogeSR150C
            case .kove800XEasyConn: return .kove800XEasyConn
            case .kove800XHard: return .kove800XHard
            case .kove800XTravel24: return .kove800XTravel24
            case .kove450R: return .kove450R
            case .kove450RR: return .kove450RR
            case .kove450RRHighPerf: return .kove450RRHighPerf
            case .ufr150vvl: return .ufr150vvl
            default: return nil
            }
        }
        var cfmoto: Bool { self == .cfmoto5 || self == .cfmoto62 }
        var eylink: Bool { self == .zxmoto820r }
        var isTailing: Bool { self == .tailing || self == .tailingSeven || self == .declaredProtocol }
        var usesInstrumentWiFi: Bool { motorcycleProfile != nil || cfmoto || eylink || isTailing || isZXMoto || zeehoProfile != nil || ninebotMode != nil }
    }
    private let vehiclePresetStore = VehiclePresetStore()
    private let automaticVehiclePresetUpdate = UISwitch()
    private var vehiclePresetUpdateTask: Task<Void, Never>?
    private static let vehiclePresetAutoUpdateKey = "vehiclePresetAutomaticUpdate"
    private static let vehiclePresetCheckDatesKey = "vehiclePresetCheckDates"
    private var vehiclePresets: [VehiclePresetStore.Entry] = []
    private var vehiclePresetPicker: UIDocumentPickerViewController?
    private var importedVehicle: VehiclePreset? {
        let index = headUnitOutput.selectedSegmentIndex - HeadUnitOutput.menuOrder.count
        return vehiclePresets.indices.contains(index) ? vehiclePresets[index].preset : nil
    }

    private var outputMode: HeadUnitOutput {
        if let importedVehicle {
            switch importedVehicle.engine {
            case .ninebotFiveV1: return .ninebot
            case .ninebotSevenV1: return .ninebotSeven
            case .declaredJPEGV1: return .declaredProtocol
            }
        }
        let index = headUnitOutput.selectedSegmentIndex
        return HeadUnitOutput.menuOrder.indices.contains(index) ? HeadUnitOutput.menuOrder[index] : .browser
    }

    /// 车机自己出画面时，本机预览只是额外负担：离开 App 后暂停解码，也不再开画中画。
    private var pausesLocalPreviewWhenInactive: Bool { outputMode == .zeehoSEPlus || outputMode == .zeehoAE4i || outputMode == .zeehoAE5i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3 }
    /// NS125LA 实车上，关闭音频能力时 iPhone 没有请求视频流。
    private let carLinkHeadUnitAddressField = UITextField()
    private weak var carLinkPairingAlert: UIAlertController?
    private var manualCarLinkAddress: String {
        (carLinkHeadUnitAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var carLinkAddress: String {
        let manual = manualCarLinkAddress
        if !manual.isEmpty { return manual }
        let path = wifiPathMonitor.currentPath
        guard path.status == .satisfied, path.usesInterfaceType(.wifi) else { return "" }
        for endpoint in path.gateways {
            if case .hostPort(host: .ipv4(let address), port: _) = endpoint {
                let candidate = String(describing: address)
                if ReceiverConfiguration.validCarLinkAddress(candidate) { return candidate }
            }
        }
        return ""
    }
    private let carLinkStatus = StatusLabel()
    private func updateCarLinkStatus(_ message: String) {
        carLinkStatus.text = message
        carLinkCardStatus.text = message
    }
    private let carLifeAddressField = UITextField()
    private let carLifeStatus = StatusLabel()
    private func updateCarLifeStatus(_ message: String) {
        carLifeStatus.text = message
        carLifeCardStatus.text = message
    }
    // Scoped to the synchronous automatic browser restart, never stored as a
    // measured peer rate or retained for a manual/new-mode start.
    private var browserRetainedDeclaration: DisplayPlan?
    private var liveBrowserScreenKey: String?
    struct DisplayPlan: Equatable {
        var width: Int; var height: Int; var fps: Int; var codec: VideoCodec; var physicalWidthMM: Int
        var usesRequestedFullAreas = false
        var usesReportedRaster = false
        var rawFPS: Int? = nil
    }
    /// Local frames were dropped in the background; the display needs a new keyframe on return.
    private var skippedLocalVideo = false
    /// The session survives backgrounding through PiP or the silent keep-alive audio.
    private var canRunInBackground: Bool { keepAlive.isPlaying || pictureInPicture.canKeepSessionInBackground }
    private var backgroundContinuationRetry: DispatchWorkItem?
    private var activeAccessoryConfiguration: ReceiverConfiguration?
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private let systemCalls = CXCallObserver()
    private var callBackgroundTask = UIBackgroundTaskIdentifier.invalid
    private var requestedCallBackgroundTask = false
    private var callTransitionEndsAt: TimeInterval?
    #endif

    private var hasSystemCall: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return systemCalls.calls.contains { !$0.hasEnded }
        #else
        return false
        #endif
    }

    private var isCallTransitionProtected: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return hasSystemCall || callTransitionEndsAt != nil
        #else
        return false
        #endif
    }

    private func updateCallContinuity() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard running, sourceVideoReadyForAutomation else {
            cancelCallBackgroundTask()
            return
        }
        if !hasSystemCall {
            // The hang-up notification can precede the audio route handoff.
            guard requestedCallBackgroundTask, callTransitionEndsAt == nil else { return }
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            callTransitionEndsAt = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.callTransitionEndsAt == deadline else { return }
                self.cancelCallBackgroundTask()
                self.scheduleScreenAdaptation()
            }
            return
        }
        callTransitionEndsAt = nil
        guard !requestedCallBackgroundTask else { return }
        requestedCallBackgroundTask = true
        cancelScreenAdaptation()
        projectionRestart.clearPending()
        // Request once while an established projection is handing audio to a
        // system call. iOS owns the budget; never renew an expired assertion.
        callBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CarPlay call transition") { [weak self] in
            guard let self else { return }
            self.endCallBackgroundTask()
            self.log("CarPlay 通话过渡：iOS 后台执行时段已结束")
        }
        log(callBackgroundTask == .invalid
            ? "CarPlay 通话过渡：iOS 未分配后台执行时段"
            : "CarPlay 通话过渡：已申请一次后台执行时段，保留既有投屏")
        #endif
    }

    private func cancelCallBackgroundTask() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        requestedCallBackgroundTask = false
        callTransitionEndsAt = nil
        endCallBackgroundTask()
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private func endCallBackgroundTask() {
        let task = callBackgroundTask
        callBackgroundTask = .invalid
        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
    }
    #endif

    private func scheduleBackgroundContinuationRetry() {
        backgroundContinuationRetry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running,
                  UIApplication.shared.applicationState != .active else { return }
            if !self.keepAlive.isRunning, self.keepAlive.start() {
                self.log(CWL("通话/后台期间重新建立后台保持"))
            }
            if self.canRunInBackground {
                self.log(CWL("后台保持已就绪，CarPlay 会话继续运行"))
                self.scheduleScreenAdaptation()
            } else {
                // A phone call can temporarily own the AVAudioSession and stop
                // both PiP and silent playback. Do not turn that temporary state
                // into a global projection stop. Retry after the route settles.
                self.log(CWL("后台保持暂不可用，保留 CarPlay 会话并等待音频路由恢复"))
                self.scheduleBackgroundContinuationRetry()
            }
        }
        backgroundContinuationRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
    private let fullscreenButton = UIButton(type: .system)
    private let videoActions = UIStackView()
    private let passwordStatus = StatusLabel()
    private var videoHeight: NSLayoutConstraint!
    private var fullscreenContainer: UIView?
    private var fullscreenController: NativeVideoFullscreenController?
    private var fullscreenLifecycle = DerPlayFullscreenLifecycle()
    private var pendingRootFullscreenEntry: (id: UUID, deadline: TimeInterval)?
    private var fullscreenReturnMask: UIInterfaceOrientationMask?
    private var rootFullscreenMask: UIInterfaceOrientationMask?
    private weak var homeVideoScroll: UIScrollView?
    private var homeDashboardWidthConstraint: NSLayoutConstraint?
    private var homePreviewWidthConstraint: NSLayoutConstraint?
    private weak var homeContentStack: UIStackView?
    private weak var homeStatusView: UIView?
    private var homeMiddleGap: UIView?
    private var homeMiddleGapEquality: NSLayoutConstraint?
    private var homeStatusFullWidth: NSLayoutConstraint?
    private var homeSplitActive = false
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    private var fullscreenSurfaceConstraints: [NSLayoutConstraint] = []
    private var localFullCanvasActive = false
    private var localFullscreenGeometryActive = false
    private var lastFullscreenGeometryEvidence: String?
    private var fullscreenGeometryHistory = FullscreenSafeAreaGeometry.EvidenceHistory()
    private var sessionHasVehicleButton = false
    private weak var fullscreenExitButton: UIButton?
    private var fullscreenFadeTimer: Timer?
    override var prefersStatusBarHidden: Bool { fullscreenContainer != nil }
    override var prefersHomeIndicatorAutoHidden: Bool { fullscreenContainer != nil }
    private var displayedVideo = false
    private var homeOutputPicture: OutputPictureSnapshot?
    private var homeOutputTimer: Timer?
    private var homeOutputRun = UUID()
    private var homeOutputReadPending = false
    private var homeOutputReadID: UUID?
    private var homeOutputReadStarted: TimeInterval = 0
    private var identity: AccessoryIdentity?
    private weak var derPlayIdentityPicker: UIDocumentPickerViewController?
    private var derPlayIdentityImporting = false
    private var running = false {
        didSet {
            if running { runningSince = ProcessInfo.processInfo.systemUptime }
            else { runningSince = nil }
            resetHomeOutputObservation()
            refreshHomePlaybackMaterial()
        }
    }
    private var runningSince: TimeInterval?
    private var checkingForUpdates = false
    private var updateCheckTask: Task<Void, Never>?
    private var updateTimer: Timer?
    private var ae6MemoryTimer: Timer?
    private var ae6Pressure = AE6CachePressure()
    private weak var updateSheet: UIViewController?
    private var updateSheetAutomatic = false
    private static let projectURL = URL(string: "https://github.com/personroad/DerPlay")!
    private var lines: [String] = []
    private let logClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
    private var launchedTransportTest = false
    enum ProjectionCommand { case start, stop, automotiveTestStart, automotiveTestStop }
    private var automotiveConnectionState: AutomotiveEasyConnAdapter.ProjectionState = .disconnected
    private var sourceVideoReadyForAutomation = false
    var automotiveAutomationState: AutomotiveEasyConnAdapter.ProjectionState {
        guard isViewLoaded, outputMode == .automotiveEasyConn, running || automotiveTestActive else { return .disconnected }
        return automotiveConnectionState
    }
    var carPlayAutomationState: AutomotiveEasyConnAdapter.SourceState {
        guard isViewLoaded else { return .stopped }
        if running { return sourceVideoReadyForAutomation || displayedVideo ? .videoReceived : .starting }
        return waitingForNetwork ? .starting : .stopped
    }
    private var pendingProjectionCommand: ProjectionCommand?
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private var projectionActivity: (any Sendable)?
    private var projectionActivityTask: Task<Void, Never>?
    private var projectionLastPhase: String?
    private var projectionLastBattery: [String] = []
    private var projectionLastShowsBattery = false
    private var projectionLastBatteryAt: Date?
    private var projectionBatteryWork: DispatchWorkItem?
    #endif
    private var latestProjectionReading: ANTBMSReading?
    private var projectionPhase: String?
    private let handlebarBluetooth = HandlebarBluetoothControl()
    private let projectionActivityEnabledKey = "projectionActivityEnabled"
    private let projectionActivityDefaultEnabled = true
    private let projectionBatteryOutputKey = "projectionActivityBMSOutput"
    private let projectionBatteryFields: [ANTBMSCardConfiguration.Field] = [.charge, .voltage, .power]

    private var projectsBatteryToActivity: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: projectionBatteryOutputKey) as? Bool
            ?? projectionBatteryFields.contains { defaults.bool(forKey: "projectionActivityBMS." + $0.rawValue) }
    }

    func handleProjectionURL(_ url: URL) {
        guard url.scheme?.lowercased() == "derplay",
              url.path.isEmpty, url.query == nil, url.fragment == nil,
              url.user == nil, url.password == nil, url.port == nil else { return }
        switch url.host?.lowercased() {
        case "start": handleProjectionCommand(.start)
        case "stop": handleProjectionCommand(.stop)
        default: break
        }
    }

    func handleProjectionCommand(_ command: ProjectionCommand) {
        pendingProjectionCommand = command
        runPendingProjectionCommand()
    }

    private func runPendingProjectionCommand() {
        guard isViewLoaded, view.window != nil,
              view.window?.windowScene?.activationState == .foregroundActive,
              let command = pendingProjectionCommand else { return }
        pendingProjectionCommand = nil
        switch command {
        case .start:
            guard connectionRefreshRecovery == nil, !running, !waitingForNetwork, !physicalSafeArea.isCalibrating else { return }
            refreshRecoveryRequiresManualStart = false
            if presentedViewController != nil { dismiss(animated: false) }
            deviceAutoStart.suppressInstrument(nil)
            modeControl.selectedSegmentIndex = 1
            modeChanged()
            toggleReceiver()
            if !running, !waitingForNetwork, !physicalSafeArea.isCalibrating { endProjectionActivity() }
        case .stop:
            projectionRestart.clearPending()
            stop(reason: "shortcut")
        case .automotiveTestStart:
            guard connectionRefreshRecovery == nil, outputMode == .automotiveEasyConn, !automotiveTestActive,
                  !running, !waitingForNetwork, !physicalSafeArea.isCalibrating,
                  !wifiJoinPending, !wifiAddSavePending, easyConnDiscoveryToken == nil else { return }
            if presentedViewController != nil { dismiss(animated: false) }
            modeControl.selectedSegmentIndex = 1
            modeChanged()
            toggleVogeTestPattern()
            log("[快捷指令] 汽车亿连独立连接请求；状态=\(automotiveAutomationState.rawValue)")
        case .automotiveTestStop:
            guard automotiveTestActive else { return }
            stopVogeTestPattern()
            log("[快捷指令] 汽车亿连独立连接已取消")
        }
    }

    private func updateProjectionActivity(_ phase: String, force: Bool = false) {
        projectionPhase = phase
        refreshProjectionActivity(force: force)
    }

    private func refreshProjectionActivity(force: Bool = false) {
        guard UserDefaults.standard.object(forKey: projectionActivityEnabledKey) as? Bool ?? projectionActivityDefaultEnabled else { return }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard #available(iOS 16.2, *) else { return }
        let showsBattery = (outputMode.isDedicatedBMSMode || (outputMode == .browser && !videoOutputSwitch.isOn)) && projectsBatteryToActivity && antBMS.isReadingEnabled
        guard let phase = projectionPhase ?? (showsBattery ? "battery" : nil),
              let newPhase = ProjectionActivity.Phase(rawValue: phase) else {
            if projectionLastPhase != nil { endProjectionActivity(clearPhase: false) }
            return
        }
        if let previous = projectionLastPhase, (previous == "battery") != (phase == "battery") {
            endProjectionActivity(clearPhase: false)
        }
        let selected = projectionBatteryFields.filter { UserDefaults.standard.bool(forKey: "projectionActivityBMS." + $0.rawValue) }
        let fields = selected.isEmpty ? [ANTBMSCardConfiguration.Field.charge] : selected
        let battery = fields.compactMap { field -> String? in
            guard showsBattery, let reading = latestProjectionReading,
                  reading.available.contains(field.rawValue) else { return nil }
            return field.text(reading)
        }
        let now = Date()
        if !force, projectionLastPhase == phase, !battery.isEmpty, let last = projectionLastBatteryAt,
           now.timeIntervalSince(last) < 5 {
            if projectionBatteryWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.projectionBatteryWork = nil
                    self.refreshProjectionActivity()
                }
                projectionBatteryWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 5 - now.timeIntervalSince(last), execute: work)
            }
            return
        }
        if !force, projectionLastPhase == phase, battery.isEmpty, projectionLastBattery.isEmpty,
           projectionLastShowsBattery == showsBattery { return }
        projectionBatteryWork?.cancel()
        projectionBatteryWork = nil
        projectionLastBattery = battery
        projectionLastShowsBattery = showsBattery
        projectionLastBatteryAt = battery.isEmpty ? nil : now
        let state = ProjectionActivity.ContentState(phase: newPhase, battery: battery, showsBattery: showsBattery)
        let content = ActivityContent(state: state, staleDate: battery.isEmpty ? nil : now.addingTimeInterval(15))
        if let activity = projectionActivity as? Activity<ProjectionActivity> {
            projectionLastPhase = phase
            projectionActivityTask?.cancel()
            projectionActivityTask = Task {
                guard !Task.isCancelled else { return }
                await activity.update(content)
            }
        } else if UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled {
            let attributes = ProjectionActivity(output: headUnitOutput.selectedTitle, startedAt: .now)
            do {
                projectionActivity = try Activity.request(attributes: attributes, content: content)
                projectionLastPhase = phase
            } catch {
                log("DerPlay Live Activity: " + error.localizedDescription)
                projectionLastPhase = phase
            }
        }
        #endif
    }

    private func endProjectionActivity(clearPhase: Bool = true) {
        if clearPhase { projectionPhase = nil }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        projectionLastPhase = nil
        projectionLastBattery = []
        projectionLastShowsBattery = false
        projectionLastBatteryAt = nil
        projectionBatteryWork?.cancel()
        projectionBatteryWork = nil
        projectionActivityTask?.cancel()
        projectionActivityTask = nil
        if #available(iOS 16.2, *), let activity = projectionActivity as? Activity<ProjectionActivity> {
            projectionActivity = nil
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
        if clearPhase { refreshProjectionActivity() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if navigationController?.topViewController === self {
            navigationController?.setNavigationBarHidden(true, animated: false)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        logScreenCaptureDiagnostics("viewDidAppear")
        homePreviewHasAppeared = true
        if !running, !physicalSafeArea.isCalibrating { modeChanged() }
        refreshConnectionProfilePresentation()
        if usesLocalPhysicalSafeArea, let scene = viewIfLoaded?.window?.windowScene {
            physicalSafeArea.prepareLocalDisplayGeometry(for: scene)
            updateVideoAspect()
        }
        physicalSafeArea.scheduleLocalCalibrationResumeIfNeeded()
        runPendingProjectionCommand()
        startHomeBackdropObservation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.checkForUpdates(manual: false)
            self?.checkForVehiclePresetUpdates()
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
            // Screenshots: --open-settings [display|wifi|presets|vehicle|output|web|log|about|usage]
            launchedTransportTest = true
            revealSettings()
            let arguments = ProcessInfo.processInfo.arguments
            let pages: [String: () -> UIViewController] = [
                "display": { [unowned self] in self.connectionEditorPage() }, "wifi": wifiPage, "presets": presetsPage,
                "vehicle": vehiclePage, "output": headUnitPage,
                "tailing": { [unowned self] in
                    if self.modeControl.selectedSegmentIndex == 1 {
                        let editor = self.connectionEditorPage()
                        if let draft = self.detachedConnectionDraft {
                            self.editDetachedConnection(draft.token, reload: false) { snapshot in
                                let previous = self.draftOutputChoice(snapshot)
                                let mode = HeadUnitOutput.tailing.rawValue
                                try snapshot.selectMode(from: DerPlayConnectionSnapshot.modeScope(rawMode: previous.rawMode, browser: previous.browser, presetID: previous.presetID),
                                    to: DerPlayConnectionSnapshot.modeScope(rawMode: mode, browser: false, presetID: nil), rawMode: mode, browser: false, presetID: nil)
                            }
                        }
                        return editor
                    }
                    self.headUnitOutput.selectedSegmentIndex = HeadUnitOutput.tailing.menuIndex
                    self.refreshVideoOutputSummary(); return self.headUnitPage()
                },
                "web": headUnitPage, "log": logPage, "debug": debugModePage, "about": aboutPage,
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

    private static var runtimeBuildIdentity: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let raw = info["DerPlaySourceCommit"] as? String ?? ""
        let commit = raw.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil ? raw : "unavailable"
        return "\(version)Build\(build) · Git \(commit)"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "DerPlay"
        log("Build identity: \(Self.runtimeBuildIdentity)")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .clear
        view.isOpaque = false
        view.tintColor = DerPlayGlassPalette.accent
        homeContainer.frame = view.bounds
        homeContainer.autoresizingMask = []
        view.addSubview(homeContainer)
        homeContainer.addLayoutGuide(homeSafeAreaGuide)
        homeSafeAreaConstraints = [
            homeSafeAreaGuide.topAnchor.constraint(equalTo: homeContainer.topAnchor),
            homeSafeAreaGuide.leftAnchor.constraint(equalTo: homeContainer.leftAnchor),
            homeSafeAreaGuide.bottomAnchor.constraint(equalTo: homeContainer.bottomAnchor),
            homeSafeAreaGuide.rightAnchor.constraint(equalTo: homeContainer.rightAnchor)
        ]
        NSLayoutConstraint.activate(homeSafeAreaConstraints)
        syncHomeContainerGeometry()
        derPlayShell.installBackdrop(on: self, in: homeContainer)
        // R518: the title belongs to the home layout; settings has its own navigation.
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationItem.rightBarButtonItem = nil
        locationManager.delegate = self
        heading.font = .systemFont(ofSize: 32, weight: .bold)
        heading.numberOfLines = 0

        explanation.font = .preferredFont(forTextStyle: .body); explanation.textColor = .secondaryLabel; explanation.numberOfLines = 0
        [heading, explanation, statusLabel, connectionHelp, networkSummary].forEach { $0.adjustsFontForContentSizeCategory = true; $0.lineBreakMode = .byWordWrapping }
        statusLabel.font = .preferredFont(forTextStyle: .headline); statusLabel.numberOfLines = 0
        statusLabel.textColor = .systemBlue
        let savedName = UserDefaults.standard.string(forKey: "receiverName")
        // Earlier default names follow the rename; a name the user typed is kept.
        let legacyDefaults: Set<String> = ["DerPlay", "CarPlays"]
        nameField.text = savedName.map { legacyDefaults.contains($0) ? "DerPlay" : $0 } ?? "DerPlay"
        ipField.text = ReceiverConfiguration.localIPv4Addresses().first
        let selectedPreset = WiFiPresetStore.selected()
        ssidField.text = selectedPreset?.ssid ?? UserDefaults.standard.string(forKey: "wifiSSID")
        ssidField.addTarget(self, action: #selector(networkNameChanged), for: .editingChanged)
        ssidField.addTarget(self, action: #selector(loadWiFiPassword), for: .editingDidEnd)
        UserDefaults.standard.removeObject(forKey: "hotspotModeEnabled")
        channelField.text = String(Int(selectedPreset?.channel ?? WiFiPresetStore.legacyChannel()))
        openNetworkSwitch.isOn = selectedPreset?.isOpen ?? false
        channelField.keyboardType = .numberPad
        channelField.placeholder = CWL("默认 36，一般无需修改")
        bluetoothSetupSwitch.isOn = UserDefaults.standard.bool(forKey: "derplay.profile.bluetoothSetup")
        bluetoothSetupSwitch.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        modeControl.selectedSegmentIndex = UIDevice.current.userInterfaceIdiom == .phone ? 1 : 0
        modeControl.isHidden = UIDevice.current.userInterfaceIdiom == .phone
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 1)
        modeControl.setEnabled(UIDevice.current.userInterfaceIdiom == .phone, forSegmentAt: 2)
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        connectionHelp.font = .preferredFont(forTextStyle: .body)
        connectionHelp.textColor = .secondaryLabel; connectionHelp.numberOfLines = 0
        receiverPicker.configuration = .bordered(); receiverPicker.showsMenuAsPrimaryAction = true
        startupHint.font = .preferredFont(forTextStyle: .footnote)
        startupHint.textColor = .secondaryLabel
        startupHint.numberOfLines = 0
        startupHint.adjustsFontForContentSizeCategory = true
        startupHint.isHidden = true
        let dashboardHost = makeDerPlayConnectionPanel()
        derPlayShell.vehicleCard.isHidden = true
        // Three equal, flexible gaps create the home screen's vertical rhythm:
        // title-to-preview, preview-to-status, and status-to-fixed playback.
        // They expand together when space is available and collapse to a small
        // minimum before the scroll view becomes scrollable on compact screens.
        let topPreviewGap = UIView()
        let previewStatusGap = UIView()
        let statusPlaybackGap = UIView()
        let homeGaps = [topPreviewGap, previewStatusGap, statusPlaybackGap]
        for gap in homeGaps {
            gap.translatesAutoresizingMaskIntoConstraints = false
            gap.backgroundColor = .clear
            gap.isUserInteractionEnabled = false
            gap.setContentHuggingPriority(.defaultLow, for: .vertical)
            gap.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            gap.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.homeFlexibleGapMinimum).isActive = true
        }
        let contentStack = UIStackView(arrangedSubviews: [previewStatusGap, dashboardHost.view])
        contentStack.axis = .vertical
        contentStack.alignment = .center
        contentStack.distribution = .fill
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView(arrangedSubviews: [topPreviewGap, contentStack,
                                                   derPlayShell.vehicleCard, statusPlaybackGap])
        let middleEquality = topPreviewGap.heightAnchor.constraint(equalTo: previewStatusGap.heightAnchor)
        let statusFullWidth = dashboardHost.view.widthAnchor.constraint(equalTo: contentStack.widthAnchor)
        homeContentStack = contentStack
        homeStatusView = dashboardHost.view
        homeMiddleGap = previewStatusGap
        homeMiddleGapEquality = middleEquality
        homeStatusFullWidth = statusFullWidth
        NSLayoutConstraint.activate([
            middleEquality,
            topPreviewGap.heightAnchor.constraint(equalTo: statusPlaybackGap.heightAnchor),
            topPreviewGap.widthAnchor.constraint(equalTo: stack.widthAnchor),
            contentStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusPlaybackGap.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusFullWidth,
            derPlayShell.vehicleCard.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        dashboardHost.didMove(toParent: self)
        NotificationCenter.default.addObserver(self, selector: #selector(dashboardStatusChanged(_:)),
            name: StatusLabel.didChange, object: nil)
        configureSettingsControls()
        applySoftwareAppearance()
        refreshVideoOutputSummary()

        // Default native prominent glass, with the original accessibility/old OS fallback.
        startButton.configuration = .filled()
        refreshPlaybackGlassConfiguration()
        startButton.tintAdjustmentMode = .normal
        setPlaybackActionTitle(CWL("启动本机 CarPlay"))
        startButton.addTarget(self, action: #selector(connectionPlaybackTapped), for: .touchUpInside)
        startButton.configuration?.cornerStyle = .capsule
        startButton.configuration?.baseForegroundColor = .white
        startButton.configuration?.baseBackgroundColor = DerPlayGlassPalette.startGreen
        startButton.backgroundColor = .clear
        startButton.configuration?.title = nil
        // The visible symbol is drawn by ConnectionControlLayer so it can
        // morph smoothly into the 44pt in-panel playback control.
        startButton.configuration?.image = nil
        startButton.configuration?.imagePadding = 0
        startButton.configuration?.contentInsets = .zero
        refreshHomePlaybackMaterial()
        startButton.translatesAutoresizingMaskIntoConstraints = false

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
        let httpCaption = caption(CWL("兼容模式（HTTP）"))
        browserCard.addArrangedSubview(httpCaption)
        browserCard.addArrangedSubview(urlRow)
        browserHTTPRow = urlRow
        browserHTTPCaption = httpCaption
        browserCard.addArrangedSubview(secureBrowserDisclosure)
        browserCard.addArrangedSubview(secureBrowserRow)
        browserCard.addArrangedSubview(browserViewersLabel)
        configureOutputCard(browserCard)
        configureConnectionCard(carLifeCard, title: CWL("CarLife 连接"), symbol: "car.rear.fill", color: .systemGreen,
            instructions: CWL("让车机和 iPhone 连同一个 Wi-Fi。打开车机上的 CarLife，再启动本机 CarPlay。"),
            status: carLifeCardStatus)
        let carLifeSettings = UIButton(type: .system)
        carLifeSettings.configuration = .tinted()
        carLifeSettings.configuration?.title = CWL("连接设置")
        carLifeSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        carLifeCard.addArrangedSubview(carLifeSettings)
        configureConnectionCard(carLinkCard, title: "CarLink", symbol: "car.rear.fill", color: .systemIndigo,
            instructions: CWL("加入车机可访问的 Wi-Fi，打开车机上的 ICCOA CarLink，再启动 CarPlay。"), status: carLinkCardStatus)
        let carLinkSettings = UIButton(type: .system)
        carLinkSettings.configuration = .tinted()
        carLinkSettings.configuration?.title = CWL("连接设置")
        carLinkSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        carLinkCard.addArrangedSubview(carLinkSettings)

        configureConnectionCard(zeehoCard, title: "极核车机连接", symbol: "scooter", color: .systemBlue,
            instructions: CWL("先在 DerPlay 点“启动本机 CarPlay”。若车机没出画，保持 DerPlay 运行，再去极核 APP 打开车机投屏导航。车机出画后立刻切回或划掉极核 APP。"), status: zeehoCardStatus)
        let zeehoSettings = UIButton(type: .system)
        zeehoSettings.configuration = .tinted()
        zeehoSettings.configuration?.title = CWL("连接设置")
        zeehoSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        zeehoCard.addArrangedSubview(zeehoSettings)

        configureConnectionCard(cfmotoCard, title: "春风车机连接", symbol: "scooter", color: .systemBlue,
            instructions: "让 iPhone 加入春风车机 Wi-Fi，打开车机投屏后启动 CarPlay。春风使用独立 PXC 会话（TCP 10920/10921/10922 + 10930 通知），由车机回连后再逐帧拉画面。", status: cfmotoCardStatus)
        let cfmotoSettings = UIButton(type: .system)
        cfmotoSettings.configuration = .tinted()
        cfmotoSettings.configuration?.title = CWL("连接设置")
        cfmotoSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        cfmotoCard.addArrangedSubview(cfmotoSettings)
        motorcycleCardInstructions = configureConnectionCard(motorcycleCard, title: CWL("摩托车车机连接"), symbol: "scooter", color: .systemTeal,
            instructions: CWL("加入车机 Wi-Fi 后启动 CarPlay。车型说明和连接参数可在连接设置中查看。"), status: motorcycleCardStatus)
        let motorcycleSettings = UIButton(type: .system)
        motorcycleSettings.configuration = .tinted(); motorcycleSettings.configuration?.title = CWL("连接设置")
        motorcycleSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        motorcycleCard.addArrangedSubview(motorcycleSettings)
        vogeTestPatternButton.configuration = .tinted()
        vogeTestPatternButton.configuration?.title = CWL("发送测试图案")
        vogeTestPatternButton.isHidden = true
        vogeTestPatternButton.addTarget(self, action: #selector(toggleVogeTestPattern), for: .touchUpInside)
        motorcycleCard.addArrangedSubview(vogeTestPatternButton)

        configureConnectionCard(eylinkCard, title: "ZXMOTO 车机连接", symbol: "scooter", color: .systemBlue,
            instructions: "让 iPhone 加入 ZXMOTO 车机 Wi-Fi（热点名一般是 iteAP 或 ZXMOTO-…），在车机上打开投屏导航，再启动 CarPlay。820R 走 EYLink：镜像走 TCP 11111（BSD socket 直连，失败会打印 errno），控制 TCP 11113。", status: eylinkCardStatus)
        let eylinkSettings = UIButton(type: .system)
        eylinkSettings.configuration = .tinted()
        eylinkSettings.configuration?.title = CWL("连接设置")
        eylinkSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        eylinkCard.addArrangedSubview(eylinkSettings)

        ninebotCardInstructions = configureConnectionCard(ninebotCard, title: CWL("九号车机连接"), symbol: "scooter", color: .systemBlue,
            instructions: ninebotInstructions, status: ninebotCardStatus)
        ninebotVehicleStatus.font = .preferredFont(forTextStyle: .footnote)
        ninebotVehicleStatus.adjustsFontForContentSizeCategory = true
        ninebotVehicleStatus.textColor = .secondaryLabel
        ninebotVehicleStatus.numberOfLines = 0
        ninebotCard.addArrangedSubview(ninebotVehicleStatus)
        let ninebotSettings = UIButton(type: .system)
        ninebotSettings.configuration = .tinted()
        ninebotSettings.configuration?.title = CWL("连接设置")
        ninebotSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        ninebotCard.addArrangedSubview(ninebotSettings)
        ninebotVehicleButton.configuration = .tinted()
        ninebotVehicleButton.configuration?.title = CWL("车辆配对")
        ninebotVehicleButton.addAction(UIAction { [weak self] _ in self?.revealSettings(vehicle: true) }, for: .touchUpInside)
        ninebotCard.addArrangedSubview(ninebotVehicleButton)
        ninebotQuickRePairButton.configuration = .tinted()
        ninebotQuickRePairButton.configuration?.title = CWL("一键重新配对（按 P 键）")
        ninebotQuickRePairButton.addAction(UIAction { [weak self] _ in
            guard let self, self.supportsNinebotVehicle, !self.running, !self.waitingForNetwork,
                  let connection = self.ninebotVehicle else { return }
            if connection.isPairing { connection.cancelPairing() }
            else { connection.rePairSelectedVehicle() }
        }, for: .touchUpInside)
        ninebotCard.addArrangedSubview(ninebotQuickRePairButton)
        ninebotVehicleButton.isHidden = true
        ninebotQuickRePairButton.isHidden = true
        ninebotVehicleStatus.isHidden = true
        tailingCardHelp = configureConnectionCard(tailingCard, title: CWL("台铃 4.3 寸连接"), symbol: "scooter", color: .systemOrange,
            instructions: CWL("iPhone 加入车机的 Wi-Fi，打开车机投屏，再启动本机 CarPlay。画面在车机上显示，操作在 iPhone 上完成。"),
            status: tailingCardStatus, cardTitle: tailingCardTitle)
        let tailingSettings = UIButton(type: .system)
        tailingSettings.configuration = .tinted()
        tailingSettings.configuration?.title = CWL("连接设置")
        tailingSettings.addAction(UIAction { [weak self] _ in self?.revealSettings(output: true) }, for: .touchUpInside)
        tailingCard.addArrangedSubview(tailingSettings)


        inlineVideoContainer.isHidden = true
        inlineVideoContainer.clipsToBounds = true
        inlineVideoContainer.backgroundColor = .black
        // Match the home-only corner and shadow using the original
        // viewport. Do not add a bezel or shrink CarPlay to fit a backing.
        inlineVideoContainer.layer.cornerRadius = 0
        inlineVideoContainer.layer.cornerCurve = .circular
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        restoreInlineVideoSurface()
        let previewRow = derPlayShell.inlineVideoShadow
        videoHeight = previewRow.heightAnchor.constraint(equalTo: previewRow.widthAnchor, multiplier: displayAspectHeight)
        videoHeight.priority = UILayoutPriority(999)
        videoHeight.isActive = true
        derPlayShell.installHomePreview(in: inlineVideoContainer, cornerRadius: 22)
        contentStack.insertArrangedSubview(previewRow, at: 0)
        let homeColumnWidth = stack.widthAnchor.constraint(equalToConstant: min(max(0, view.bounds.width - 32), 720))
        let previewWidth = previewRow.widthAnchor.constraint(equalToConstant: homeColumnWidth.constant)
        previewWidth.priority = UILayoutPriority(999)
        previewWidth.isActive = true
        homePreviewWidthConstraint = previewWidth
        previewRow.onGeometryChanged = { [weak self] in self?.scheduleHomePreviewRecheck() }
        videoActions.addArrangedSubview(fullscreenButton)
        videoActions.addArrangedSubview(pictureInPictureButton)
        videoActions.axis = .horizontal; videoActions.distribution = .fillEqually; videoActions.spacing = 10
        fullscreenButton.configuration = .borderedProminent()
        fullscreenButton.setTitle(CWL("全屏显示"), for: .normal)
        fullscreenButton.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right"), for: .normal)
        fullscreenButton.addTarget(self, action: #selector(showFullscreen), for: .touchUpInside)
        pictureInPictureButton.configuration = .bordered()
        pictureInPictureButton.setTitle(CWL("画中画"), for: .normal)
        pictureInPictureButton.setImage(UIImage(systemName: "pip.enter"), for: .normal)
        pictureInPictureButton.addTarget(self, action: #selector(startPictureInPicture), for: .touchUpInside)
        videoActions.isHidden = true
        fullscreenButton.isHidden = false; pictureInPictureButton.isHidden = false
        videoActions.tag = 8801
        Self.barControls.forEach { controlBar.addArrangedSubview(makeControlButton($0)) }
        controlBar.axis = .horizontal; controlBar.distribution = .fillEqually; controlBar.spacing = 8
        controlBar.isHidden = true
        let titleLabel = derPlayShell.makeHomeTitle()
        elasticHomeTitleLabel = titleLabel
        let derPlayTitle = UIView()
        derPlayTitle.translatesAutoresizingMaskIntoConstraints = false
        derPlayTitle.clipsToBounds = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        derPlayTitle.addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: derPlayTitle.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: derPlayTitle.centerYAnchor),
            titleLabel.widthAnchor.constraint(equalTo: derPlayTitle.widthAnchor),
            titleLabel.heightAnchor.constraint(equalToConstant: 40)
        ])
        homeContainer.addSubview(derPlayTitle)
        logView.isEditable = false; logView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logView.backgroundColor = .clear; logView.isOpaque = false; logView.layer.cornerRadius = 12
        logView.heightAnchor.constraint(equalToConstant: 220).isActive = true
        transportProbeButton.addTarget(self, action: #selector(testSameDeviceTransport), for: .touchUpInside)
        stack.axis = .vertical; stack.alignment = .center; stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .interactive
        scroll.delaysContentTouches = false
        // R518: the persistent host is a sibling of the scroll, not a scroll child.
        scroll.delegate = self
        homeContainer.insertSubview(derPlayShell.homePreviewShadowSurface, belowSubview: derPlayTitle)
        homeContainer.addSubview(scroll); scroll.addSubview(stack)
        playbackHomeSlot.translatesAutoresizingMaskIntoConstraints = false
        let settingsHost = derPlayShell.makeHomeSettingsButton(on: self, isConnection: false,
            action: { [weak self] in self?.openHomeSettings(connectionOnly: false) })
        let connectionHost = derPlayShell.makeHomeSettingsButton(on: self, isConnection: true,
            action: { [weak self] in self?.openConnectionLayer() })
        let connectionButton = connectionHost.view!
        let settingsButton = settingsHost.view!
        let leftControlGap = UIView()
        let rightControlGap = UIView()
        leftControlGap.isUserInteractionEnabled = false
        rightControlGap.isUserInteractionEnabled = false
        let playbackRow = UIStackView(arrangedSubviews: [settingsButton, leftControlGap, playbackHomeSlot, rightControlGap, connectionButton])
        homePlaybackRow = playbackRow
        playbackRow.axis = .horizontal
        playbackRow.alignment = .center
        playbackRow.distribution = .fill
        playbackRow.spacing = 0
        // One lock-screen-style player card surrounds the three controls. Keep
        // playbackHomeSlot as the sole geometry source for the primary action.
        playbackRow.isLayoutMarginsRelativeArrangement = true
        playbackRow.insetsLayoutMarginsFromSafeArea = false
        playbackRow.directionalLayoutMargins = Self.homeControlMetrics(compact: false).margins
        playbackRow.translatesAutoresizingMaskIntoConstraints = false
        let controlCard = DerPlayHomeControlCard(frame: .zero)
        homeControlCard = controlCard
        controlCard.translatesAutoresizingMaskIntoConstraints = true
        homeContainer.addSubview(controlCard)
        homeContainer.addSubview(playbackRow)
        // The control card mirrors the lock-screen player hierarchy: current
        // mode title, connection progress line, then three primary controls.
        homeControlModeLabel.translatesAutoresizingMaskIntoConstraints = false
        homeControlModeLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        homeControlModeLabel.textColor = .white
        homeControlModeLabel.textAlignment = .center
        homeControlModeLabel.numberOfLines = 1
        homeControlModeLabel.adjustsFontSizeToFitWidth = true
        homeControlModeLabel.minimumScaleFactor = 0.65
        homeControlModeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        homeControlModeLabel.lineBreakMode = .byTruncatingTail
        homeControlModeLabel.accessibilityIdentifier = "derplay.home.controlMode"
        homeControlModeLabel.isUserInteractionEnabled = false
        homeControlModeLabel.isAccessibilityElement = false
        homeControlOutputLabel.font = .systemFont(ofSize: 15, weight: .regular)
        homeControlOutputLabel.textColor = UIColor.white.withAlphaComponent(0.68)
        homeControlOutputLabel.textAlignment = .center
        homeControlOutputLabel.numberOfLines = 1
        homeControlOutputLabel.adjustsFontSizeToFitWidth = true
        homeControlOutputLabel.minimumScaleFactor = 0.65
        homeControlOutputLabel.lineBreakMode = .byTruncatingTail
        homeControlOutputLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        homeControlOutputLabel.isUserInteractionEnabled = false
        homeControlOutputLabel.isAccessibilityElement = false
        homeControlOutputLabel.accessibilityIdentifier = "derplay.home.controlOutput"
        let modeInfo = UIStackView(arrangedSubviews: [homeControlModeLabel, homeControlOutputLabel])
        modeInfo.axis = .vertical
        modeInfo.alignment = .fill
        modeInfo.spacing = 2
        modeInfo.translatesAutoresizingMaskIntoConstraints = false
        homeControlProgressView.accessibilityIdentifier = "derplay.home.connectionProgress"
        homeControlModeTapButton.translatesAutoresizingMaskIntoConstraints = false
        homeControlModeTapButton.configuration = nil
        homeControlModeTapButton.backgroundColor = .clear
        homeControlModeTapButton.tintColor = .clear
        homeControlModeTapButton.accessibilityIdentifier = "derplay.home.profiles"
        homeControlModeTapButton.accessibilityHint = CWL("编辑当前连接")
        homeControlModeTapButton.addAction(UIAction { [weak self] _ in self?.openHomeSettings(connectionOnly: true) }, for: .touchUpInside)
        homeContainer.addSubview(modeInfo)
        homeContainer.addSubview(homeControlProgressView)
        homeContainer.addSubview(homeControlModeTapButton)
        let modeHalf = UILayoutGuide()
        homeContainer.addLayoutGuide(modeHalf)
        NSLayoutConstraint.activate([
            modeHalf.topAnchor.constraint(equalTo: playbackRow.topAnchor),
            modeHalf.bottomAnchor.constraint(equalTo: homeControlProgressView.centerYAnchor),
            modeHalf.leadingAnchor.constraint(equalTo: playbackRow.leadingAnchor),
            modeHalf.trailingAnchor.constraint(equalTo: playbackRow.trailingAnchor),
            modeInfo.centerYAnchor.constraint(equalTo: modeHalf.centerYAnchor),
            modeInfo.leadingAnchor.constraint(equalTo: playbackRow.leadingAnchor, constant: 18),
            modeInfo.trailingAnchor.constraint(equalTo: playbackRow.trailingAnchor, constant: -18),
            homeControlModeLabel.heightAnchor.constraint(equalToConstant: 22),
            homeControlOutputLabel.heightAnchor.constraint(equalToConstant: 19),
            homeControlProgressView.centerYAnchor.constraint(equalTo: playbackRow.centerYAnchor),
            homeControlProgressView.leadingAnchor.constraint(equalTo: playbackRow.leadingAnchor, constant: 22),
            homeControlProgressView.trailingAnchor.constraint(equalTo: playbackRow.trailingAnchor, constant: -22),
            homeControlProgressView.heightAnchor.constraint(equalToConstant: 6),
            homeControlProgressView.bottomAnchor.constraint(lessThanOrEqualTo: playbackHomeSlot.topAnchor, constant: -7),
            homeControlModeTapButton.centerYAnchor.constraint(equalTo: modeInfo.centerYAnchor),
            homeControlModeTapButton.leadingAnchor.constraint(equalTo: modeInfo.leadingAnchor),
            homeControlModeTapButton.trailingAnchor.constraint(equalTo: modeInfo.trailingAnchor),
            homeControlModeTapButton.heightAnchor.constraint(equalToConstant: 44),
            leftControlGap.heightAnchor.constraint(equalToConstant: 1),
            rightControlGap.heightAnchor.constraint(equalToConstant: 1),
            leftControlGap.widthAnchor.constraint(greaterThanOrEqualToConstant: 12),
            rightControlGap.widthAnchor.constraint(equalTo: leftControlGap.widthAnchor),
            // The existing card's frame is driven by the shared layer, anchored to playbackRow.
        ])
        connectionHost.didMove(toParent: self)
        settingsHost.didMove(toParent: self)
        homeVideoScroll = scroll
        homeDashboardWidthConstraint = homeColumnWidth
        let playbackHeight = playbackHomeSlot.heightAnchor.constraint(equalToConstant: Self.homeControlMetrics(compact: false).buttonHeight)
        homePlaybackHeight = playbackHeight
        let playbackWidth = playbackHomeSlot.widthAnchor.constraint(equalToConstant: 150)
        playbackWidth.priority = UILayoutPriority(751)
        let controlCardWidth = playbackRow.widthAnchor.constraint(equalToConstant: 376)
        controlCardWidth.priority = .defaultHigh
        // The portrait title gets breathing room; short landscape viewports
        // may reclaim that spacing before compressing the scroll viewport.
        let titleTop = derPlayTitle.topAnchor.constraint(equalTo: homeSafeAreaGuide.topAnchor, constant: 24)
        titleTop.priority = .defaultHigh
        let titleHeight = derPlayTitle.heightAnchor.constraint(equalToConstant: 40)
        let cardBottom = playbackRow.bottomAnchor.constraint(equalTo: homeSafeAreaGuide.bottomAnchor, constant: -48)
        // In exceptionally short windows the safe-area boundary and usable
        // controls take priority over the preferred lower margin.
        cardBottom.priority = UILayoutPriority(998)
        elasticHomeTitleTop = titleTop
        elasticHomeTitleHeight = titleHeight
        elasticHomeCardBottom = cardBottom
        let scrollMinimum = scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)
        scrollMinimum.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            titleTop,
            derPlayTitle.topAnchor.constraint(greaterThanOrEqualTo: homeSafeAreaGuide.topAnchor, constant: 4),
            scrollMinimum,
            derPlayTitle.leadingAnchor.constraint(equalTo: homeSafeAreaGuide.leadingAnchor, constant: 16),
            derPlayTitle.trailingAnchor.constraint(equalTo: homeSafeAreaGuide.trailingAnchor, constant: -16),
            titleHeight,
            scroll.topAnchor.constraint(equalTo: derPlayTitle.bottomAnchor),
            scroll.bottomAnchor.constraint(equalTo: playbackRow.topAnchor),
            cardBottom,
            playbackRow.bottomAnchor.constraint(lessThanOrEqualTo: homeSafeAreaGuide.bottomAnchor, constant: -2),
            playbackRow.centerXAnchor.constraint(equalTo: homeSafeAreaGuide.centerXAnchor),
            playbackRow.widthAnchor.constraint(lessThanOrEqualTo: homeSafeAreaGuide.widthAnchor, constant: -32),
            playbackHomeSlot.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            playbackHomeSlot.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
            controlCardWidth,
            playbackWidth,
            playbackHeight,
            connectionButton.widthAnchor.constraint(equalToConstant: 52),
            connectionButton.heightAnchor.constraint(equalToConstant: 52),
            settingsButton.widthAnchor.constraint(equalToConstant: 52),
            settingsButton.heightAnchor.constraint(equalToConstant: 52),
            scroll.leadingAnchor.constraint(equalTo: homeSafeAreaGuide.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: homeSafeAreaGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor),
            scroll.contentLayoutGuide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.centerXAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerXAnchor),
            homeColumnWidth
        ])
        // R518 persistent L2: one playback button, one panel, same upstream session.
        // Video remains above the scroll but below the expandable card and fixed controls.
        homeContainer.insertSubview(derPlayShell.persistentVideoHost, belowSubview: controlCard)
        let connectionLayer = derPlayShell.installConnectionLayer(in: homeContainer, button: startButton, homeSlot: playbackHomeSlot,
            homeCard: controlCard, homeRow: playbackRow, progressLine: homeControlProgressView,
            homeInfo: modeInfo, homeInfoTap: homeControlModeTapButton)
        connectionControlLayer = connectionLayer
        connectionLayer.isHomeLayoutAnimating = { [weak self] in self?.derPlayShell.isAnimatingHomePreview == true }
        connectionLayer.onClosed = { [weak self] in self?.finishConnectionLayer() }
        connectionLayer.canDrag = { [weak self] in
            guard let self, !self.physicalSafeArea.isCalibrating, self.presentedViewController == nil, self.fullscreenContainer == nil,
                  self.pendingRootFullscreenEntry == nil, self.inlineGeometryTransitionID == nil else { return false }
            guard let navigation = self.settingsNavigation else { return true }
            return navigation.parent === self && navigation.presentedViewController == nil && navigation.transitionCoordinator == nil
        }
        refreshHomePlaybackMaterial()
        NotificationCenter.default.addObserver(self, selector: #selector(playbackTransparencyChanged), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(connectionProfilePreferencesChanged), name: UserDefaults.didChangeNotification, object: nil)
        receiver.onLog = { [weak self] in self?.log($0) }; bluetooth.onLog = { [weak self] in self?.log($0) }
        receiver.onStartupMilestone = { [weak self] in self?.sameDevice.noteStartupMilestone($0) }
        receiver.onControlVerified = { [weak self] in self?.sameDevice.didVerifyControl() }
        receiver.onControlRetired = { [weak self] in
            guard let self else { return }
            self.sameDevice.didRetireControl()
            self.checkAccessoryRecovery(reason: "已验证的 RTSP 控制连接关闭")
        }
        receiver.onSourceVideoClosed = { [weak self] in
            self?.checkAccessoryRecovery(reason: "CarPlay 源视频 TCP 通道关闭")
        }
        receiver.onFirstBrowserVideo = { [weak self] in
            guard let self, self.running, self.outputMode == .browser, self.projectionRestart.receiveBrowserVideo() else { return }
            self.log(CWL("浏览器回连后已恢复 CarPlay 视频源"))
            self.scheduleScreenAdaptation()
        }
        receiver.onFirstInstrumentVideo = { [weak self] in
            guard let self, self.running, let instrument = self.instrumentSourceRecovery else { return }
            self.instrumentSourceRecovery = nil
            self.instrumentRecoveryDeferred = false
            if instrument == .ninebot {
                self.log(CWL("九号回连后已恢复 CarPlay 视频源"))
            } else {
                self.log("\(instrument.displayName)回连后已恢复 CarPlay 视频源")
            }
        }
        receiver.onStaleInstrumentSource = { [weak self] instrument in
            guard let self, self.running, self.instrumentSourceRecovery == nil else { return }
            switch instrument {
            case .ninebot:
                guard self.outputMode.ninebotMode != nil else { return }
            case .zeeho62:
                guard self.outputMode == .zeeho else { return }
            case .cfmoto:
                guard self.outputMode.cfmoto || self.outputMode == .cfmoto800MTX else { return }
            }
            let reason = instrument == .ninebot
                ? CWL("九号车机已回连，正在恢复 CarPlay 视频源")
                : "\(instrument.displayName)车机已回连，正在恢复 CarPlay 视频源"
            if UIApplication.shared.applicationState == .active || self.keepAlive.isRunning {
                self.instrumentSourceRecovery = instrument
                self.restartCarPlay(reason: reason, preservingBackgroundAudio: self.keepAlive.isRunning, recoveringInstrument: instrument)
            } else if instrument == .ninebot {
                self.requestRestart(reason: reason)
            } else {
                self.instrumentSourceRecovery = instrument
                self.instrumentRecoveryDeferred = true
                self.log("\(instrument.displayName)回连后等待 App 回到前台恢复画面")
            }
        }
        receiver.onVideo = { [weak self] data, codec, nalRanges in
            guard let self, self.running else { return }
            // Nothing local is visible in the background without PiP: save the decoding work.
            // The browser output is fed before this callback and keeps running.
            if (self.pausesLocalPreviewWhenInactive && UIApplication.shared.applicationState != .active)
                || (UIApplication.shared.applicationState == .background && !self.pictureInPicture.canKeepSessionInBackground) {
                self.skippedLocalVideo = true; return
            }
            let previousPresentation = self.videoSurface.reportedVideoPresentationSize
            let previousRaster = self.videoSurface.reportedVideoRaster
            do {
                let queuedPicture = try self.videoSurface.enqueue(accessUnit: data, codec: codec, nalRanges: nalRanges)

                let geometryChanged = previousPresentation != self.videoSurface.reportedVideoPresentationSize ||
                    previousRaster != self.videoSurface.reportedVideoRaster
                if geometryChanged { self.videoSurface.releaseAllTouches() }
                if !self.displayedVideo, queuedPicture {
                    self.displayedVideo = true; self.statusLabel.text = CWL("正在显示 CarPlay")
                    self.clearStartupHint()
                    self.networkStartupTask?.cancel()
                    self.networkStartupTask = nil
                    self.pictureInPictureButton.isHidden = self.pausesLocalPreviewWhenInactive
                    self.log(CWL("视频已送入本机显示层"))
                    self.updateVideoAspect { [weak self] in
                        guard let self else { return }
                        // Never reveal a full raster while its operation-area crop is pending.
                        let cropReady = self.sessionPreviewCrop == nil ||
                            (self.eligibleInlineOperation != nil && self.appliedInlineOperation == self.eligibleInlineOperation)
                        self.derPlayShell.setLivePreviewVisible(cropReady)
                        self.inlineVideoContainer.isHidden = !cropReady
                        self.videoActions.isHidden = false; self.controlBar.isHidden = false
                    }
                    if UIDevice.current.userInterfaceIdiom == .pad { self.showFullscreen() }
                    self.updatePictureInPicturePolicy()
                }
                if geometryChanged {
                    self.log("DerPlay video format evidence: raster=\(String(describing: self.videoSurface.reportedVideoRaster)), presentation=\(String(describing: self.videoSurface.reportedVideoPresentationSize)); peer View/Safe Area unverified")
                    self.updateVideoAspect(); self.updateFullscreenSurfaceGeometry()
                }
                self.capturePhysicalSafeArea()
                self.pictureInPicture.sourceMayBeReady()
            } catch {
                self.statusLabel.text = CWL("视频显示异常")
                self.log(CWL("视频显示失败：{1}", [String(describing: error.localizedDescription)]))
            }
        }
        handlebarBluetooth.onLog = { [weak self] message in self?.log(message) }
        handlebarBluetooth.onControl = { [weak self] control in
            guard let self, self.permitsLegacyHandlebar, self.running, self.modeControl.selectedSegmentIndex == 1, self.outputMode != .zeehoAE6 else { return }
            self.log(CWL("蓝牙车把按键") + " → " + control.title)
            if control == .siri { self.handlebarBluetooth.siriRequested() }
            self.receiver.press(control)
        }
        antBMS.onLiveReading = { [weak self] reading in
            guard let self else { return }
            self.latestProjectionReading = reading
            self.refreshProjectionActivity()
        }
        antBMS.onLog = { [weak self] in self?.log($0) }
        videoSurface.onLog = { [weak self] in self?.log($0) }
        log("[MirrorDiag] H264Surface initialized; displayLayer=\(videoSurface.hasDisplayLayer)")
        videoSurface.onKeyframeNeeded = { [weak self] reason in
            guard let self else { return }
            if self.pausesLocalPreviewWhenInactive, UIApplication.shared.applicationState != .active { return }
            // In the background without PiP nothing is drawn locally; asking for keyframes then
            // would only bloat the browser stream with repeated IDRs.
            guard UIApplication.shared.applicationState != .background || self.pictureInPicture.canKeepSessionInBackground else { return }
            self.receiver.requestKeyFrame(reason: reason)
        }
        videoSurface.onTouches = { [weak self] points in
            self?.receiver.touches(source: "local", points)
            self?.refreshFullscreenExitButton()
        }
        receiver.onZeehoState = { [weak self] message in
            guard let self, self.running, self.outputMode.zeehoProfile != nil else { return }
            self.updateZeehoStatus(message)
        }
        receiver.onMotorcycleState = { [weak self] message in
            guard let self, self.running, self.outputMode.motorcycleProfile != nil else { return }
            self.updateMotorcycleStatus(message)
        }
        receiver.onCfmotoState = { [weak self] message in
            guard let self, self.running, self.outputMode.cfmoto else { return }
            self.updateCfmotoStatus(message)
        }
        receiver.onEylinkState = { [weak self] message in
            guard let self, self.running, self.outputMode.eylink else { return }
            self.updateEylinkStatus(message)
        }
        receiver.onNinebotState = { [weak self] message in
            guard let self, self.running, self.outputMode.ninebotMode != nil else { return }
            self.updateNinebotStatus(message)
        }
        receiver.onTailingState = { [weak self] message in
            guard let self, self.running, self.outputMode.isTailing else { return }
            self.updateTailingStatus(message)
        }
        receiver.onZxMotoState = { [weak self] message in
            guard let self, self.running, self.outputMode.isZXMoto else { return }
            self.updateZxMotoStatus(message)
        }
        receiver.onCarLinkState = { [weak self] message in
            guard let self, self.running, self.outputMode == .carLinkDirect else { return }
            self.updateCarLinkStatus(message)
        }
        receiver.onCarLinkPairing = { [weak self] request, id in self?.presentCarLinkPairing(request, id: id) }
        receiver.onCarLinkPairingEnded = { [weak self] in self?.carLinkPairingAlert?.dismiss(animated: true) }
        receiver.onCarLifeState = { [weak self] message in
            guard let self, self.running, self.outputMode == .carLife else { return }
            self.updateCarLifeStatus(message)
        }
        receiver.onBrowserDisplay = { [weak self] display, viewerID in self?.browserReportedDisplay(display, viewerID: viewerID) }
        receiver.onStaleBrowserSource = { [weak self] in
            guard let self, self.running, self.outputMode == .browser, !self.isCallTransitionProtected else { return }
            let reason = CWL("浏览器已重连，CarPlay 视频源停止更新")
            if self.projectionRestart.beginBackgroundRecovery(eligible: UIApplication.shared.applicationState == .background &&
                self.keepAlive.isRunning && self.browserAddress != nil) {
                self.restartCarPlay(reason: reason, preservingBackgroundAudio: true)
            } else {
                self.requestRestart(reason: reason)
            }
        }
        receiver.onBrowserStruggling = { [weak self] peer, reason in self?.browserStruggling(peer: peer, reason: reason) }
        receiver.onCarUIRequested = { [weak self] in
            guard let self else { return }
            self.log(CWL("在 CarPlay 中点按了 DerPlay 车辆按钮"))
            let action = CarPlayVehicleButtonPolicy.fullscreenAction(
                running: self.running, displayedVideo: self.displayedVideo,
                vehicleButtonEnabled: self.sessionHasVehicleButton,
                appActive: UIApplication.shared.applicationState == .active,
                isFullscreen: self.fullscreenContainer != nil,
                transitionInProgress: self.pendingRootFullscreenEntry != nil || self.inlineGeometryTransitionID != nil ||
                    self.fullscreenLifecycle.isTransitioning || self.fullscreenController?.geometryTransitioning == true || self.fullscreenLifecycle.geometryID != nil)
            switch action {
            case .enter: self.showFullscreen()
            case .exit: self.exitFullscreen(animated: true)
            case .ignore: break
            }
        }
        receiver.onVideoOutputState = { [weak self] message in
            self?.portStatus.text = message
            self?.browserViewersLabel.text = message
            self?.scheduleDashboardRefresh()
        }
        pictureInPicture.onLog = { [weak self] in self?.log($0) }
        pictureInPicture.onFailure = { [weak self] in
            guard let self, self.running else { return }
            self.log("PiP failure 回调：appState=\(UIApplication.shared.applicationState.rawValue)，保活=\(self.keepAlive.isRunning)")
            if UIApplication.shared.applicationState == .background {
                // A phone call can stop PiP while iOS temporarily owns the
                // audio route. The projection/control session is still live
                // and BackgroundKeepAlive may be suspended by the interruption
                // gate, so this callback must not tear down CarPlay.
                self.suspendHiddenLocalPreview()
                self.log("后台画中画暂时不可用，保留 CarPlay 会话等待音频中断恢复")
            } else {
                self.statusLabel.text = CWL("画中画未开启，可点「画中画」重试")
            }
        }
        pictureInPicture.onStopped = { [weak self] in
            guard let self, self.running else { return }
            self.log("PiP stopped 回调：appState=\(UIApplication.shared.applicationState.rawValue)，保活=\(self.keepAlive.isRunning)")
            if UIApplication.shared.applicationState == .background {
                // PiP is an auxiliary display. Its interruption or dismissal
                // must not be treated as a CarPlay transport failure during a
                // Bluetooth/HFP call or another AVAudioSession interruption.
                self.suspendHiddenLocalPreview()
                self.log("后台画中画已停止，保留 CarPlay 会话")
            } else {
                self.resumeLocalVideo()
            }
        }
        keepAlive.onLog = { [weak self] in self?.log($0) }
        pictureInPicture.onRestore = { [weak self] in
            self?.hideFullscreen()
        }
        receiver.onFailure = { [weak self] in
            guard let self, self.running else { return }
            self.stop(reason: "receiver-failure")
        }
        receiver.onInstrumentRecoveryExpired = { [weak self] instrument in
            guard let self, self.running,
                  (instrument == .cfmoto && self.outputMode.cfmoto) ||
                  (instrument == .zeeho62 && self.outputMode == .zeeho) else { return }
            self.stop(reason: "instrument-recovery-expired", allowInstrumentAutoRestart: true)
        }
        bluetooth.onFailure = { [weak self] message in
            guard let self, self.running else { return }
            self.log("蓝牙接收器失败：\(message)")
            self.stop(reason: "bluetooth-receiver-failure")
            self.statusLabel.text = message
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
        sameDevice.onArtwork = { [weak self] data in
            guard let self, self.nativeArtworkWireData != data else { return }
            self.nativeArtworkWireData = data
            if let data {
                self.artworkClearGeneration = UUID()
                guard let image = Self.decodeCarPlayArtwork(data), let normalized = image.pngData() else {
                    // A malformed replacement is not an instruction to clear the
                    // previous valid cover. Keep it until a real clear/stop.
                    self.log("iAP2 artwork image decode failed; retaining prior cover")
                    return
                }
                guard self.nativeArtworkData != normalized else { return }
                self.nativeArtworkData = normalized
                self.nativeArtworkImage = image
                self.refreshHomeBackdrop()
            } else if self.running || self.waitingForNetwork {
                // Incremental metadata can briefly clear artwork between tracks.
                // Allow a replacement to arrive without flashing default red.
                let generation = UUID()
                self.artworkClearGeneration = generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, self.artworkClearGeneration == generation,
                          self.nativeArtworkWireData == nil else { return }
                    self.clearNativeHomeArtwork()
                }
            } else {
                self.clearNativeHomeArtwork()
            }
        }
        sameDevice.onStage = { [weak self] message in
            guard let self, self.running, !self.displayedVideo, !self.sourceVideoReadyForAutomation else { return }
            if self.modeControl.selectedSegmentIndex == 2 {
                self.statusLabel.text = CWL("正在连接 iPad…")
            } else {
                self.statusLabel.text = CWL("正在连接 CarPlay…")
                self.scheduleStartupHint()
            }
        }
        sameDevice.onLog = { [weak self] in self?.log($0) }
        sameDevice.onFinished = { [weak self] message in
            guard let self, self.running else { return }
            if self.sourceVideoReadyForAutomation {
                self.log("本机 iAP2 控制会话暂时结束：保留当前 CarPlay，检查源视频（\(message)）")
                self.checkAccessoryRecovery(reason: "本机 iAP2 控制会话关闭")
                return
            }
            if self.outputMode == .carLife, self.modeControl.selectedSegmentIndex == 1,
               !self.carLifeSourceRecoveryAttempted, !self.isCallTransitionProtected,
               UIApplication.shared.applicationState == .active {
                self.carLifeSourceRecoveryAttempted = true
                self.restartCarPlay(reason: "CarLife 原生首帧启动失败，一次恢复：\(message)", preservingBackgroundAudio: self.keepAlive.isRunning)
                return
            }
            self.stop(reason: "accessory-startup-failure")
            self.statusLabel.text = message
        }
        wifiPathMonitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.refreshNetworkAddresses() }
        }
        wifiPathMonitor.start(queue: DispatchQueue(label: "DerPlay.wifiPath"))
        loadIdentity()
        loadWiFiPassword()
        modeChanged()
        refreshConnectionProfilePresentation()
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
        NotificationCenter.default.addObserver(self, selector: #selector(audioRouteChanged(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenCaptureStateChanged(_:)),
            name: UIScreen.capturedDidChangeNotification, object: nil)
        #if os(iOS) && !targetEnvironment(macCatalyst)
        systemCalls.setDelegate(self, queue: .main)
        #endif
        logScreenCaptureDiagnostics("viewDidLoad")
        updateTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.logInstrumentFootprint()
            self?.checkForUpdates(manual: false)
            self?.checkForVehiclePresetUpdates()
        }
    }
    deinit {
        NotificationCenter.default.removeObserver(self)
        ninebotAutoStartProbe?.cancel()
        instrumentAutoStartTimer?.invalidate()
        updateTimer?.invalidate()
        ae6MemoryTimer?.invalidate()
        fullscreenFadeTimer?.invalidate()
        homeOutputTimer?.invalidate()
        homeBackdropTimer?.invalidate()
        wifiPathMonitor.cancel()
        networkStartupTask?.cancel()
        updateCheckTask?.cancel()
        vehiclePresetUpdateTask?.cancel()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        projectionActivityTask?.cancel()
        projectionBatteryWork?.cancel()
        let task = callBackgroundTask
        if task != .invalid { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(task) } }
        #endif
        startupHintTask?.cancel()
        screenAdaptation?.cancel()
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
    @objc private func displaySettingChanged() {
        guard !running else { return }
        saveDisplaySettings()
        updateVideoAspect()
        reloadVisibleSettings()
    }
    private let displaySettings = DisplaySettingsStore()
    private func saveDisplaySettings() {
        displaySettings.save(resolutionIndex: resolutionControl.selectedSegmentIndex,
            aspectRatioTitle: aspectRatioControl.selectedTitle, sizeModeIndex: sizeModeControl.selectedSegmentIndex,
            frameRateIndex: frameRateControl.selectedSegmentIndex, codecIndex: codecControl.selectedSegmentIndex,
            browserPerformance: selectedPerformance.rawValue, autoRestart: autoRestartSwitch.isOn,
            showTouches: showTouchesSwitch.isOn, carButton: true)
    }
    private var selectedPerformance: BrowserPerformance { BrowserPerformance.allCases[max(0, performanceControl.selectedSegmentIndex)] }
    private var followsCarScreen: Bool { sizeModeControl.selectedSegmentIndex == 0 }
    /// Use only the live browser report; historical screen selection has been retired.
    private var targetScreen: CarScreen? {
        guard outputMode == .browser, !isLocalCarPlayOnly else { return nil }
        return reportedScreen
    }

    /// Size, frame rate and codec for the next session from the settings, the known head-unit
    /// screen and any lighter level chosen by CWL("自动重启").
    private func zeehoSourceSize(for profile: TailingDisplayProfile) -> InstrumentFrameSize {
        if outputMode == .qjSaisai450 { return .init(width: 800, height: 400) }
        return profile == .zeehoSEPlus ? selectedZeehoCanvas.size : profile.preferredSize
    }

    // Separate experimental preference, never changes the inherited display setting.
    private var genericEasyConnAutomaticFPS: Bool { easyConnFPSControl.selectedSegmentIndex == 2 }
    private var genericEasyConnFPSLimit: Int { easyConnFPSControl.selectedSegmentIndex == 0 ? 30 : 60 }

    @objc private func easyConnFPSChanged() {
        guard connectionSettingsEditable else { return }
        UserDefaults.standard.set(genericEasyConnAutomaticFPS ? 0 : genericEasyConnFPSLimit, forKey: "derplay.genericEasyConn.maxFPS")
        updateVideoAspect()
        reloadVisibleSettings()
    }

    private var genericEasyConnCanvas: EasyConnGenericCanvas { genericEasyConnCanvas(for: outputMode) }
    private func genericEasyConnCanvas(for outputMode: HeadUnitOutput) -> EasyConnGenericCanvas {
        let key = "derplay.genericEasyConn.canvas.\(outputMode.rawValue)"
        guard UserDefaults.standard.object(forKey: key) != nil,
              let stored = EasyConnGenericCanvas(rawValue: UserDefaults.standard.integer(forKey: key)) else {
            return .autoMatch
        }
        return stored
    }

    // Old fixed rasters remain readable so existing favourites retain their exact geometry.
    // The first explicit shared picture edit retires only the active mode's legacy override.
    private var legacyGenericEasyConnRaster: (width: Int, height: Int)? { legacyGenericEasyConnRaster(for: outputMode) }
    private func legacyGenericEasyConnRaster(for outputMode: HeadUnitOutput) -> (width: Int, height: Int)? {
        guard let profile = outputMode.motorcycleProfile, profile.usesGenericEasyConnMedia else { return nil }
        if profile.isAutomotiveEasyConn {
            return automotiveCanvas == .autoMatch ? nil : automotiveCanvas.dimensions
        }
        let canvas = genericEasyConnCanvas(for: outputMode)
        return canvas == .autoMatch ? nil : canvas.dimensions
    }
    private func retireLegacyGenericEasyConnRaster() { retireLegacyGenericEasyConnRaster(for: outputMode) }
    // Only the two existing shared-media routes may retire a legacy raster.
    // Use the same descriptor for the live compatibility path and the draft.
    private func sharedRasterPreference(for mode: HeadUnitOutput) -> DerPlayConnectionSnapshot.LegacyRasterPreference? {
        guard let profile = mode.motorcycleProfile, profile.usesGenericEasyConnMedia else { return nil }
        return profile.isAutomotiveEasyConn
            ? .init(key: AutomotiveEasyConnAdapter.canvasKey, automaticValue: AutomotiveEasyConnAdapter.Canvas.autoMatch.rawValue)
            : .init(key: "derplay.genericEasyConn.canvas.\(mode.rawValue)", automaticValue: EasyConnGenericCanvas.autoMatch.rawValue)
    }
    private func retireLegacyGenericEasyConnRaster(for outputMode: HeadUnitOutput) {
        guard let preference = sharedRasterPreference(for: outputMode) else { return }
        UserDefaults.standard.set(preference.automaticValue, forKey: preference.key)
    }
    @objc private func sharedRasterSettingChanged() {
        guard !running, !waitingForNetwork else { return }
        retireLegacyGenericEasyConnRaster()
        displaySettingChanged()
    }

    private func legacyEasyConnCanvasMenu(for mode: HeadUnitOutput) -> ChoiceMenu {
        let menu = ChoiceMenu(items: EasyConnGenericCanvas.allCases.map(\.title))
        menu.selectedSegmentIndex = genericEasyConnCanvas(for: mode).rawValue
        menu.isEnabled = connectionSettingsEditable
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, self.connectionSettingsEditable, self.outputMode == mode,
                  let canvas = EasyConnGenericCanvas(rawValue: menu.selectedSegmentIndex) else { return }
            UserDefaults.standard.set(canvas.rawValue, forKey: "derplay.genericEasyConn.canvas.\(mode.rawValue)")
            self.updateVideoAspect()
            self.reloadVisibleSettings()
        }, for: .valueChanged)
        return pendingChoice(menu, key: "genericCanvas.\(mode.rawValue)", commitOverride: { value in
            guard let canvas = EasyConnGenericCanvas(rawValue: value) else { return }
            UserDefaults.standard.set(canvas.rawValue, forKey: "derplay.genericEasyConn.canvas.\(mode.rawValue)")
        })
    }

    private var automotiveCanvas: AutomotiveEasyConnAdapter.Canvas {
        guard let saved = UserDefaults.standard.object(forKey: AutomotiveEasyConnAdapter.canvasKey) as? Int else { return .autoMatch }
        return AutomotiveEasyConnAdapter.Canvas(rawValue: saved) ?? .autoMatch
    }
    private var automotiveAutomaticFPS: Bool {
        UserDefaults.standard.integer(forKey: AutomotiveEasyConnAdapter.fpsKey) == 0
    }
    private var automotiveFPS: Int {
        automotiveAutomaticFPS ? 60 : AutomotiveEasyConnAdapter(maxFPS: UserDefaults.standard.integer(forKey: AutomotiveEasyConnAdapter.fpsKey)).maxFPS
    }
    @discardableResult
    private func applyAutomotiveProfile(_ record: AutomotiveEasyConnAdapter.SentProfile) -> Bool {
        guard connectionSettingsEditable, !wifiJoinPending, outputMode == .automotiveEasyConn, record.restorePreferences() else { return false }
        motorcycleAddressField.text = record.address
        saveMotorcycleAddress()
        updateVideoAspect(); refreshVideoOutputSummary(); reloadVisibleSettings()
        return true
    }
    private func restoreAutomotiveProfile(_ record: AutomotiveEasyConnAdapter.SentProfile) {
        guard connectionSettingsEditable, !wifiJoinPending, outputMode == .automotiveEasyConn, record.isValid else { return }
        let confirmation = UIAlertController(title: "使用发送记录？", message: "\(record.address) · \(record.detail)\n请确认当前车辆及协议。记录只证明曾发送视频，不代表车机已出画。", preferredStyle: .alert)
        confirmation.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        confirmation.addAction(UIAlertAction(title: "使用配置", style: .default) { [weak self] _ in
            guard let self, self.applyAutomotiveProfile(record) else { return }
            self.updateMotorcycleStatus("已选择发送记录；请连接对应车机 Wi-Fi 后启动。")
        })
        (settingsNavigation?.topViewController ?? self).present(confirmation, animated: true)
    }
    private func fetchAutomotiveNetwork(_ completion: @escaping (AutomotiveEasyConnAdapter.NetworkKey?) -> Void) {
        NEHotspotNetwork.fetchCurrent { network in
            let key = network.flatMap { AutomotiveEasyConnAdapter.NetworkKey(ssid: $0.ssid, bssid: $0.bssid) }
            DispatchQueue.main.async { completion(key) }
        }
    }
    private func bindAutomotiveProfile(_ record: AutomotiveEasyConnAdapter.SentProfile) {
        guard connectionSettingsEditable, !wifiJoinPending, outputMode == .automotiveEasyConn else { return }
        fetchAutomotiveNetwork { [weak self] network in
            guard let self, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
            guard let network else {
                self.updateMotorcycleStatus("无法读取当前 Wi-Fi：需 Wi-Fi 信息签名能力及系统授权。")
                let alert = UIAlertController(title: "无法读取当前 Wi-Fi", message: "请先加入车机网络，并检查 Wi-Fi 信息签名能力及系统授权。", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .default))
                (self.settingsNavigation?.topViewController ?? self).present(alert, animated: true); return
            }
            let alert = UIAlertController(title: "绑定当前车机 Wi-Fi？", message: "\(network.ssid) · \(record.detail)\n此操作明确授权今后在相同 SSID 和 BSSID 的网络中使用本记录的协议及参数；网络匹配不是车辆身份认证。", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
            alert.addAction(UIAlertAction(title: "绑定", style: .default) { [weak self] _ in
                self?.fetchAutomotiveNetwork { [weak self] current in
                    guard let self, self.connectionSettingsEditable, !self.wifiJoinPending, self.outputMode == .automotiveEasyConn, current == network else { return }
                    if AutomotiveEasyConnAdapter.SentProfiles.bind(network, to: record) {
                        self.deviceAutoStart.invalidate()
                        self.updateMotorcycleStatus("已绑定当前车机 Wi-Fi。")
                        self.reloadVisibleSettings()
                    }
                }
            })
            (self.settingsNavigation?.topViewController ?? self).present(alert, animated: true)
        }
    }
    private func matchAutomotiveNetwork() {
        guard connectionSettingsEditable, !wifiJoinPending, outputMode == .automotiveEasyConn else { return }
        fetchAutomotiveNetwork { [weak self] network in
            guard let self, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
            if let network, let record = AutomotiveEasyConnAdapter.SentProfiles.match(network) { self.restoreAutomotiveProfile(record) }
            else {
                let alert = UIAlertController(title: "没有可匹配的车机配置", message: "请在汽车发送记录中绑定当前 Wi-Fi，或检查 Wi-Fi 信息读取权限。未知车机仍需手动选择协议。", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .default)); (self.settingsNavigation?.topViewController ?? self).present(alert, animated: true)
            }
        }
    }
    private func automotiveAutoStartMenu() -> ChoiceMenu {
        let menu = ChoiceMenu(items: ["关闭", "仅已绑定车机（前台）"])
        menu.selectedSegmentIndex = automotiveAutoStartEnabled ? 1 : 0
        menu.isEnabled = connectionSettingsEditable
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
            UserDefaults.standard.set(menu.selectedSegmentIndex == 1, forKey: AutomotiveEasyConnAdapter.autoStartKey)
            self.deviceAutoStart.invalidate()
            self.deviceAutoStart.clearAutomotiveSuppression()
            self.ensureInstrumentAutoStartTimer()
        }, for: .valueChanged)
        return menu
    }
    private func automotiveSentProfilesPage() -> SettingsPageController {
        page("汽车发送记录") { [weak self] in
            guard let self else { return [] }
            let records = AutomotiveEasyConnAdapter.SentProfiles.load()
            return [SettingsSection(footer: "仅在 H.264 关键帧成功写入车机 TCP 后保存。IP 不是车机身份。仅用户绑定的精确 Wi-Fi 网络可自动复用配置；无出画验收含义。", records.isEmpty ? [.guide("暂无发送记录", icon: ("clock", .systemGray), "完成首次视频发送后自动记录。")]: records.flatMap { record in
                [SettingsRow.action(record.address, icon: ("car", .systemBlue), detail: { record.detail + " · 已绑定 \(AutomotiveEasyConnAdapter.SentProfiles.bindingCount(record)) 个网络" }) { [weak self] in self?.restoreAutomotiveProfile(record) }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true },
                 SettingsRow.action("绑定当前车机 Wi-Fi", icon: ConnectionItemIcon.wifi) { [weak self] in self?.bindAutomotiveProfile(record) }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true },
                 SettingsRow.action("解除此记录的网络绑定") { [weak self] in
                     guard let self, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
                     AutomotiveEasyConnAdapter.SentProfiles.unbind(record); self.deviceAutoStart.invalidate(); self.reloadVisibleSettings()
                 }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true },
                 SettingsRow.action("删除此记录", destructive: true) { [weak self] in
                     guard let self, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
                     AutomotiveEasyConnAdapter.SentProfiles.remove(record)
                     self.deviceAutoStart.invalidate(); self.reloadVisibleSettings()
                 }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true }]
            })]
        }
    }
    private func automotiveFPSMenu() -> ChoiceMenu {
        let menu = ChoiceMenu(items: ["30 FPS", "60 FPS", "自动匹配帧率"])
        menu.selectedSegmentIndex = automotiveAutomaticFPS ? 2 : (automotiveFPS == 60 ? 1 : 0)
        menu.isEnabled = connectionSettingsEditable
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, self.connectionSettingsEditable, self.outputMode == .automotiveEasyConn else { return }
            UserDefaults.standard.set(menu.selectedSegmentIndex == 2 ? 0 : (menu.selectedSegmentIndex == 1 ? 60 : 30), forKey: AutomotiveEasyConnAdapter.fpsKey)
            self.updateVideoAspect()
            self.reloadVisibleSettings()
        }, for: .valueChanged)
        return pendingChoice(menu, key: "automotiveCanvas.false", commitOverride: { value in
            UserDefaults.standard.set(value == 2 ? 0 : (value == 1 ? 60 : 30), forKey: AutomotiveEasyConnAdapter.fpsKey)
        })
    }

    // CarLife reports its requested raster after the source has started on
    // some peers. Historical evidence is only a provisional startup hint for
    // an explicitly identified network/peer, never a substitute for a report.
    private var carLifeCanvasPreferenceKey: String? {
        guard outputMode == .carLife else { return nil }
        let network = (ssidField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let peer = (carLifeAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !network.isEmpty, !peer.isEmpty else { return nil }
        return "derplay.carLife.requestedCanvas.\(network.utf8.count).\(network).\(peer)"
    }

    @discardableResult
    private func acceptCarLifeRequest(_ requested: ProjectionVideoFormat) -> Bool {
        // A malformed or unsupported report must not evict a working canvas.
        guard ProjectionConfigurationPolicy.automaticPeerRaster(width: requested.width, height: requested.height) != nil else { return false }
        carLifeCurrentRequest = requested
        if let key = carLifeCanvasPreferenceKey {
            UserDefaults.standard.set([requested.width, requested.height], forKey: key)
            // Explicit zero is unrestricted; missing is unknown. Both retire stale caps.
            if requested.fps >= 0 { UserDefaults.standard.set(requested.fps, forKey: key + ".fps") }
            else { UserDefaults.standard.removeObject(forKey: key + ".fps") }
        }
        return true
    }

    // H.264 is the native baseline; positive evidence selects it without inventing
    // a protocol field. Unknown/negative evidence is not a positive capability.
    private static func nativeCodecDecision(h264: Bool?, hevc: Bool?, manual: Int,
                                            baselineOnly: Bool) -> (codec: VideoCodec, reason: String) {
        if !baselineOnly {
            if manual == 1 { return (.h264, "manual H264") }
            if manual == 2 { return (.h265, "manual HEVC") }
            if hevc == true { return (.h265, "reported HEVC") }
        }
        if h264 == true { return (.h264, "reported H264") }
        return (.h264, "baseline compatibility; H264 not confirmed")
    }

    private func genericNativeCodecDecision() -> (codec: VideoCodec, reason: String) {
        Self.nativeCodecDecision(h264: reportedH264,
            hevc: isLocalCarPlayOnly ? reportedH265 : reportedScreen?.supportsH265,
            manual: codecControl.selectedSegmentIndex, baselineOnly: outputMode != .browser)
    }

    private func planDisplay(for screen: CarScreen?) -> DisplayPlan {
        if let importedVehicle, importedVehicle.engine.usesDeclaredProtocol {
            let canvas = importedVehicle.declaredSourceCanvas
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            // CarPlay requires at least 30 FPS; the instrument sender paces output separately.
            return DisplayPlan(width: canvas.width, height: canvas.height, fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        if let eylink = eylinkProfile {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            return DisplayPlan(width: eylink.encodeWidth, height: eylink.encodeHeight,
                               fps: eylink.fps, codec: .h264, physicalWidthMM: icon)
        }
        if outputMode.isZXMoto {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            return DisplayPlan(width: 800, height: 400, fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        let genericEasyConn = outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true
        if let profile = outputMode.motorcycleProfile, !genericEasyConn {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            if profile.isGenericEasyConn {
                // Named legacy/auto compatibility configurations keep their old raster and 30 FPS.
                let size = genericEasyConnCanvas.resolvedDimensions(ssid: ssidField.text)
                return DisplayPlan(width: size.width, height: size.height, fps: 30, codec: .h264, physicalWidthMM: icon)
            }
            let learned = profile.motoplaySourceCanvas(ssid: ssidField.text ?? "")
            return DisplayPlan(width: learned?.width ?? profile.width, height: learned?.height ?? profile.height, fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        if let cfmoto = cfmotoProfile {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            // 按偶数对齐：H.264 4:2:0 不接受 515 这样的奇数高度。
            return DisplayPlan(width: cfmoto.encodeWidth, height: cfmoto.encodeHeight,
                               fps: cfmoto.sourceFPS, codec: .h264, physicalWidthMM: icon)
        }
        if let profile = outputMode.zeehoProfile {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            let size = zeehoSourceSize(for: profile)
            return DisplayPlan(width: size.width, height: size.height, fps: selectedZeehoFrameRate.sourceFPS,
                               codec: .h264, physicalWidthMM: icon)
        }
        if let mode = outputMode.ninebotMode {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            let dimensions: (Int, Int)
            switch mode {
            case .fiveInch: dimensions = (NinebotOutput.width, NinebotOutput.height)
            case .sevenInch: dimensions = (NinebotOutput.sevenInchFormat.width, NinebotOutput.sevenInchFormat.height)
            case .fourThreeInch: dimensions = (NinebotOutput.fourThreeFormat.width * 2, NinebotOutput.fourThreeFormat.height * 2)
            }
            // CarPlay advertises at least 30 FPS. NinebotOutput limits the instrument independently.
            return DisplayPlan(width: dimensions.0, height: dimensions.1, fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        if outputMode == .tailingSeven {
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            return DisplayPlan(width: TailingSevenOutput.width, height: TailingSevenOutput.height,
                               fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        if outputMode == .tailing {
            // CarPlay requires at least 320 per side; render 2× the instrument then downsample.
            let icon = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
            return DisplayPlan(width: 960, height: 544, fps: 30, codec: .h264, physicalWidthMM: icon)
        }
        let cap = selectedResolution()
        let portrait = outputMode == .carLife && followsCarScreen && carLifeCanvasDirection != .report
            ? carLifeCanvasDirection == .portrait
            : UIDevice.current.userInterfaceIdiom == .pad && orientationControl.selectedSegmentIndex == 1
        var width = portrait ? cap.height : cap.width, height = portrait ? cap.width : cap.height
        var capArea = cap.width * cap.height
        if lightLevel >= 2 { capArea = min(capArea, 1280 * 720) }
        // The preset/fallback budget is not the automatic reported raster limit.
        if outputMode != .browser && outputMode != .carLife && !genericEasyConn { capArea = min(capArea, 1920 * 1080) }
        var usesRequestedFullAreas = false
        var usesReportedRaster = false
        var reportedRaster: (width: Int, height: Int)?
        if followsCarScreen, lightLevel < 2, outputMode == .browser, !isLocalCarPlayOnly,
           !usesLocalPhoneAutoGeometry, let screen,
           let raster = ProjectionConfigurationPolicy.alignedReportedRaster(width: screen.width, height: screen.height) {
            reportedRaster = ProjectionConfigurationPolicy.tieredRaster(width: raster.width, height: raster.height,
                tier: selectedResolutionTier) ?? raster
            usesReportedRaster = true
        }
        if followsCarScreen, lightLevel < 2, outputMode == .carLife {
            let learned = carLifeCanvasPreferenceKey.flatMap { UserDefaults.standard.array(forKey: $0) as? [Int] }
            let current = carLifeCurrentRequest
            let candidate = current.map { [$0.width, $0.height] } ?? learned
            if let candidate, candidate.count == 2,
               let raster = ProjectionConfigurationPolicy.carLifePeerRaster(width: candidate[0], height: candidate[1], direction: carLifeCanvasDirection) {
                reportedRaster = ProjectionConfigurationPolicy.tieredRaster(width: raster.width, height: raster.height,
                    tier: selectedResolutionTier) ?? raster
                usesRequestedFullAreas = true
            }
        }
        if genericEasyConn, followsCarScreen, legacyGenericEasyConnRaster == nil {
            let current = easyConnCurrentRequest.map { (width: $0.width, height: $0.height) }
            let learned = EasyConnGenericCanvasMemory.learned(ssid: ssidField.text, rawRequest: true)
            if let peer = current ?? learned,
               let capture = EasyConnGenericCanvasMemory.captureRaster(requestedWidth: peer.width, requestedHeight: peer.height),
               let raster = ProjectionConfigurationPolicy.tieredRaster(width: capture.width, height: capture.height, tier: selectedResolutionTier) {
                reportedRaster = raster
                usesRequestedFullAreas = true
            }
        }
        if let raster = reportedRaster {
            // Do not apply a manual pixel budget or the landscape 1080 ceiling
            // to a known compatible automatic report.
            (width, height) = (raster.width, raster.height)
        } else {
            // No usable report, manual selection, or existing lighter restart:
            // retain the established preset geometry and compatibility budget.
            if followsCarScreen, outputMode == .browser, !isLocalCarPlayOnly,
               !usesLocalPhoneAutoGeometry, let screen,
               ProjectionConfigurationPolicy.supportsRequestedRaster(width: screen.width, height: screen.height),
               screen.width >= 2, screen.height >= 2 {
                width = screen.width; height = screen.height
            }
            var scale = min(1, (Double(capArea) / Double(width * height)).squareRoot(), 3840 / Double(max(width, height)))
            if outputMode != .browser && outputMode != .carLife && !genericEasyConn {
                scale = min(scale, 1920 / Double(width), 1080 / Double(height))
            }
            width = max(320, Int(Double(width) * scale) / 2 * 2); height = max(320, Int(Double(height) * scale) / 2 * 2)
            if width * height > capArea {
                if width >= height { width = min(width, (capArea / height) & ~1) }
                else { height = min(height, (capArea / width) & ~1) }
            }
        }
        if !followsCarScreen, let ratio = selectedAspectRatio {
            (width, height) = ReceiverConfiguration.fixedDisplaySize(area: capArea, ratio: ratio,
                maxWidth: outputMode == .browser || outputMode == .carLife || genericEasyConn ? 3840 : 1920,
                maxHeight: outputMode == .browser || outputMode == .carLife || genericEasyConn ? 3840 : 1080)
        }
        if genericEasyConn, let legacy = legacyGenericEasyConnRaster {
            (width, height) = (legacy.width, legacy.height)
            usesRequestedFullAreas = false
        }
        // R518 automatic local geometry: canvas ratio comes from the screen,
        // even before an inset measurement. Original ratio fitter, local only.
        if usesLocalPhoneAutoGeometry, lightLevel < 2,
           let bounds = viewIfLoaded?.window?.windowScene?.screen.nativeBounds,
           let nativeWidth = Int(exactly: max(bounds.width, bounds.height)),
           let nativeHeight = Int(exactly: min(bounds.width, bounds.height)),
           let raster = ProjectionConfigurationPolicy.alignedReportedRaster(width: nativeWidth, height: nativeHeight) {
            // Local CarPlay has no remote head-unit report. Its own physical
            // screen raster is the standard-tier baseline; low/high move one
            // rung while preserving the native screen aspect ratio.
            let selected = ProjectionConfigurationPolicy.tieredRaster(
                width: raster.width, height: raster.height, tier: selectedResolutionTier) ?? raster
            (width, height) = (selected.width, selected.height)
        } else if usesLocalPhoneAutoGeometry,
           let ratio = physicalSafeArea.canvasRatio(scene: viewIfLoaded?.window?.windowScene,
               localOnly: true, viewAreaIsFull: true) {
            // R518 original ratio fitter, within the chosen Build25 ceiling.
            let bounds = DisplayGeometry.Size(width: min(cap.width, lightLevel >= 2 ? 1280 : 3840),
                                              height: min(cap.height, lightLevel >= 2 ? 720 : 2160))
            if let fit = DisplayGeometry.fitPreservingRatio(ratioWidth: ratio.width, ratioHeight: ratio.height,
                    landscapeBounds: [bounds]), FullscreenSafeAreaGeometry.matchesCanvasAspect(
                    CGSize(width: ratio.width, height: ratio.height), width: fit.size.width, height: fit.size.height) {
                (width, height) = (fit.size.width, fit.size.height)
            }
        }
        var fps: Int
        var rawFPS: Int?
        switch frameRateControl.selectedSegmentIndex {
        case 1: fps = 30
        case 2: fps = 60
        default:
            if isLocalCarPlayOnly {
                rawFPS = viewIfLoaded?.window?.windowScene?.screen.maximumFramesPerSecond
                fps = ProjectionConfigurationPolicy.preferredReportedFPS(rawFPS)
            } else if outputMode == .browser || outputMode == .carLife {
                if outputMode == .browser { rawFPS = screen?.refreshHz }
                if outputMode == .carLife {
                    if let current = carLifeCurrentRequest { rawFPS = current.fps > 0 ? current.fps : nil }
                    else if let key = carLifeCanvasPreferenceKey { rawFPS = UserDefaults.standard.integer(forKey: key + ".fps") }
                }
                fps = ProjectionConfigurationPolicy.preferredReportedFPS(rawFPS)
            } else {
                fps = 30
            }
        }
        if lightLevel >= 1 { fps = min(fps, 30) }
        if outputMode != .browser && outputMode != .carLife && !genericEasyConn { fps = min(fps, 30) }
        if genericEasyConn {
            let automotive = outputMode.motorcycleProfile?.isAutomotiveEasyConn == true
            let limit = automotive ? automotiveCanvas.sourceFPS(preferred: automotiveFPS) : genericEasyConnFPSLimit
            let automatic = automotive ? automotiveAutomaticFPS : genericEasyConnAutomaticFPS
            rawFPS = (automatic || reportedRaster != nil) && (!automotive || automotiveCanvas != .experimental4032)
                ? (easyConnCurrentRequest != nil ? easyConnCurrentRequest.flatMap { $0.fps > 0 ? $0.fps : nil }
                   : EasyConnGenericCanvasMemory.requestedFPS(ssid: ssidField.text)) : nil
            fps = min(limit, ProjectionConfigurationPolicy.preferredReportedFPS(rawFPS, fallback: limit))
        }
        let hasReportedFPS = rawFPS.map { $0 > 0 } ?? false
        let codec = genericNativeCodecDecision().codec
        let iconWidth = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
        return DisplayPlan(width: width, height: height, fps: fps, codec: codec, physicalWidthMM: iconWidth, usesRequestedFullAreas: usesRequestedFullAreas, usesReportedRaster: usesReportedRaster, rawFPS: hasReportedFPS ? rawFPS : nil)
    }
    private func refreshScreenMenu() { reloadVisibleSettings() }
    private var selectedAspectRatio: ReceiverConfiguration.AspectRatio? {
        ReceiverConfiguration.aspectRatios.first { $0.title == aspectRatioControl.selectedTitle }
    }
    private var selectedResolutionTier: ProjectionConfigurationPolicy.ResolutionTier {
        ProjectionConfigurationPolicy.ResolutionTier(rawValue: resolutionControl.selectedSegmentIndex) ?? .standard
    }
    private func selectedResolution() -> (width: Int, height: Int) {
        ProjectionConfigurationPolicy.fallbackRaster(tier: selectedResolutionTier)
    }
    private func reloadVisibleSettings() {
        refreshHomeOutputLabel()
        (settingsNavigation?.topViewController as? SettingsPageController)?.reload()
        refreshConnectionEditorHeader()
    }
    private func updateVideoAspect(mutation: (() -> Void)? = nil) {
        refreshHomeOutputLabel()
        antBMS.recordingVehicleName = outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
        guard videoHeight != nil else { return }
        guard let ratio = homePreviewSourceAspect else { mutation?(); return }
        guard fullscreenContainer == nil, inlineGeometryTransitionID == nil else { mutation?(); return }
        let presentation = homePreviewPresentation(ratio: ratio)
        let cropChanged = appliedInlineOperation != eligibleInlineOperation
        let widthChanged = homePreviewWidthConstraint.map { abs($0.constant - presentation.rowWidth) > 0.5 } ?? false
        let changed = appliedHomeElasticLayout != presentation || inlinePreviewRotated != presentation.rotated || abs(videoHeight.multiplier - presentation.rowAspect) > 0.0001
            || widthChanged || homeSplitActive != presentation.split || cropChanged
        guard changed || mutation != nil else { layoutPersistentVideoCard(); return }
        let commit = { [weak self] in
            guard let self else { return }
            mutation?()
            if changed { self.applyHomePreviewPresentation(presentation) }
        }
        // Avoid interpolating from a full raster into a Safe Area crop.
        derPlayShell.performHomeLayoutMutation(on: self, animated: homeDashboardCanAnimateContent && !cropChanged,
            layout: { [weak self] in
                guard let self else { return }
                self.layoutPersistentVideoCard()
                if self.derPlayShell.isAnimatingHomePreview {
                    self.connectionControlLayer?.reconcileHomeLayoutAnimation()
                } else {
                    self.connectionControlLayer?.reconcileSettledLayout()
                }
            },
            interaction: { [weak self] in
                self?.refreshInlineInteraction()
                self?.scheduleHomePreviewRecheck()
            }, commit)
    }

    // Single constraint commit shared by normal content changes and UIKit's
    // root rotation. No independent content animator during system rotation.
    private func applyHomePreviewPresentation(_ presentation: DerPlayHomeElasticLayout) {
        guard videoHeight != nil else { return }
        if appliedHomeElasticLayout != presentation {
            appliedHomeElasticLayout = presentation
            elasticHomeTitleTop?.constant = presentation.titleTop
            elasticHomeTitleHeight?.constant = presentation.titleHeight
            elasticHomeCardBottom?.constant = -presentation.cardBottom
            let scale = presentation.titleSize / 32
            // Transform the fixed-size label rather than swapping fonts mid-
            // animation. UIKit interpolates this with the other constraints.
            elasticHomeTitleLabel?.minimumScaleFactor = min(1, 20 / max(20, presentation.titleSize))
            elasticHomeTitleLabel?.transform = CGAffineTransform(scaleX: scale, y: scale)
            derPlayShell.setDashboardLayoutHeight(presentation.information)
            LocalDiagnosticLog.append(String(format: "Home elastic v288 title=%.0fpt top=%.0fpt info=%.0fpt rows=%d cardBottom=%.0fpt preview=%.1fx%.1fpt split=%@", Double(presentation.titleSize), Double(presentation.titleTop), Double(presentation.informationHeight), presentation.information.rows, Double(presentation.cardBottom), Double(presentation.rowWidth), Double(presentation.rowWidth * presentation.rowAspect), presentation.split ? "yes" : "no"))
        }
        let aspectChanged = inlinePreviewRotated != presentation.rotated || abs(videoHeight.multiplier - presentation.rowAspect) > 0.0001
        let widthChanged = homePreviewWidthConstraint.map { abs($0.constant - presentation.rowWidth) > 0.5 } ?? false
        guard aspectChanged || widthChanged || homeSplitActive != presentation.split || appliedInlineOperation != eligibleInlineOperation else { return }
        videoSurface.releaseAllTouches()
        if aspectChanged {
            videoHeight.isActive = false
            let row = derPlayShell.inlineVideoShadow
            videoHeight = row.heightAnchor.constraint(equalTo: row.widthAnchor, multiplier: presentation.rowAspect)
            videoHeight.priority = UILayoutPriority(999)
            videoHeight.isActive = true
            inlinePreviewRotated = presentation.rotated
        }
        if widthChanged { homePreviewWidthConstraint?.constant = presentation.rowWidth }
        if homeSplitActive != presentation.split {
            setHomeSplitPresentation(presentation.split)
        }
        if videoSurface.superview === inlineVideoContainer { restoreInlineVideoSurface() }
    }

    private func setHomeSplitPresentation(_ split: Bool) {
        guard let group = homeContentStack, let dashboard = homeStatusView,
              let gap = homeMiddleGap else { return }
        let preview = derPlayShell.inlineVideoShadow
        homeSplitActive = split
        homeMiddleGapEquality?.isActive = false
        homeStatusFullWidth?.isActive = false
        // Keep the existing views/hosting controller and persistent video surface.
        // Reorder only their layout anchors, never the upstream session.
        for child in group.arrangedSubviews { group.removeArrangedSubview(child) }
        if split {
            gap.removeFromSuperview()
            group.axis = .horizontal
            group.spacing = 12
            group.addArrangedSubview(dashboard)
            group.addArrangedSubview(preview)
        } else {
            group.axis = .vertical
            group.spacing = 0
            group.addArrangedSubview(preview)
            group.addArrangedSubview(gap)
            group.addArrangedSubview(dashboard)
            homeMiddleGapEquality?.isActive = true
            homeStatusFullWidth?.isActive = true
        }
        derPlayShell.setHomeSplitPresentation(split)
    }

    private func syncHomeContainerGeometry() {
        guard !homeGeometryFrozen else { return }
        if homeContainer.frame != view.bounds { homeContainer.frame = view.bounds }
        let insets = view.safeAreaInsets
        // Compact landscape keeps the header and touch targets, but returns
        // surplus vertical padding to the preview/status scroll viewport.
        let compactControls = view.bounds.height - insets.top - insets.bottom < 300
        let metrics = Self.homeControlMetrics(compact: compactControls)
        let controlMargins = metrics.margins
        if homePlaybackHeight?.constant != metrics.buttonHeight { homePlaybackHeight?.constant = metrics.buttonHeight }
        if let row = homePlaybackRow, row.directionalLayoutMargins != controlMargins {
            row.directionalLayoutMargins = controlMargins
        }
        let constants = [insets.top, insets.left, -insets.bottom, -insets.right]
        for (constraint, constant) in zip(homeSafeAreaConstraints, constants) {
            if constraint.constant != constant { constraint.constant = constant }
        }
    }

    private func reconcileHomeRootLayout() {
        guard !homeGeometryFrozen else { return }
        syncHomeContainerGeometry()
        updateHomeDashboardColumnWidth(viewportWidth: homeContainer.bounds.width)
        view.layoutIfNeeded()
        if videoHeight != nil, let ratio = homePreviewSourceAspect { applyHomePreviewPresentation(homePreviewPresentation(ratio: ratio)) }
        view.layoutIfNeeded()
        layoutPersistentVideoCard()
        connectionControlLayer?.reconcileRootTransitionLayout()
    }

    // Preview-only Safe Area applies to every mode, independently of local
    // reserved-strip composition. Match the raster before using pixel offsets.
    private var eligibleInlineOperation: DerPlayGeometryAdapter.PreviewCrop? {
        guard running, displayedVideo, let operation = sessionPreviewCrop,
              operation.matches(raster: videoSurface.reportedVideoRaster,
                                presentation: videoSurface.reportedVideoPresentationSize) else { return nil }
        return operation
    }

    // Waiting-card estimate only. Never used to select the actual crop or HID.
    private func plannedHomePreviewOperation(for plan: DisplayPlan) -> DerPlayGeometryAdapter.StartupOperation? {
        let settings = DisplayViewArea.loadSettings(output: outputMode.rawValue, instrument: motoplaySettingsKey)
        return DerPlayGeometryAdapter.startupOperation(area: settings.area, override: settings.protocolOverride,
            width: plan.width, height: plan.height, localOnly: usesLocalPhysicalSafeArea)
    }

    private var homePreviewSourceAspect: CGFloat? {
        if running, let operation = sessionPreviewCrop { return operation.previewAspect }
        let plan = running ? (liveDisplay ?? planDisplay(for: targetScreen)) : planDisplay(for: targetScreen)
        if !displayedVideo {
            let predicted = running ? startupOperation : plannedHomePreviewOperation(for: plan)
            if let predicted { return predicted.previewAspect }
        }
        let actual = running && displayedVideo ? videoSurface.reportedVideoPresentationSize : nil
        let ratio = actual.map { $0.height / $0.width } ?? CGFloat(plan.height) / CGFloat(plan.width)
        return ratio.isFinite && ratio > 0 ? ratio : nil
    }

    private func homePreviewPresentation(ratio: CGFloat) -> DerPlayHomeElasticLayout {
        let width = homeDashboardWidthConstraint?.constant ?? 0
        let insets = view.safeAreaInsets
        let safeHeight = max(0, view.bounds.height - insets.top - insets.bottom)
        let safeWidth = max(0, view.bounds.width - insets.left - insets.right)
        let vehicleHeight: CGFloat
        if derPlayShell.vehicleCard.isHidden {
            vehicleHeight = 0
        } else {
            let fitting = derPlayShell.vehicleCard.systemLayoutSizeFitting(
                CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            vehicleHeight = fitting
        }
        let metrics = Self.homeControlMetrics(compact: safeHeight < 300)
        let cardHeight = metrics.buttonHeight + metrics.margins.top + metrics.margins.bottom
        // Whole readable rows, with a separate 44pt minimum for actions.
        let lineHeight = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection).lineHeight
        let informationRowHeight = max(28, ceil(lineHeight) + 8)
        return DerPlayHomeElasticLayout.resolve(aspect: ratio, columnWidth: width,
            safeWidth: safeWidth, safeHeight: safeHeight, cardHeight: cardHeight,
            informationRowHeight: informationRowHeight,
            maximumInformationRows: derPlayShell.dashboardMaximumRows,
            informationActions: derPlayShell.dashboardActionCount, vehicleHeight: vehicleHeight)
    }

    private var homeDashboardCanAnimateContent: Bool {
        homePreviewHasAppeared && viewIfLoaded?.window != nil
            && UIApplication.shared.applicationState == .active && presentedViewController == nil
            && !UIAccessibility.isReduceMotionEnabled && !physicalSafeArea.isCalibrating
            && fullscreenContainer == nil && inlineGeometryTransitionID == nil && pendingRootFullscreenEntry == nil
    }

    private func finishHomeLayoutForSystemTransition() {
        derPlayShell.finishDashboardHeightAnimation()
        derPlayShell.finishHomeLayoutForSystemTransition(on: self,
            layout: { [weak self] in self?.layoutPersistentVideoCard() },
            interaction: { [weak self] in self?.refreshInlineInteraction() })
    }

    private func scheduleHomePreviewRecheck() {
        guard !homePreviewRecheckPending, videoHeight != nil, fullscreenContainer == nil,
              inlineGeometryTransitionID == nil, !derPlayShell.isAnimatingHomePreview,
              let ratio = homePreviewSourceAspect else { return }
        let next = homePreviewPresentation(ratio: ratio)
        let widthChanged = homePreviewWidthConstraint.map { abs($0.constant - next.rowWidth) > 0.5 } ?? false
        guard appliedHomeElasticLayout != next || next.rotated != inlinePreviewRotated || abs(videoHeight.multiplier - next.rowAspect) > 0.0001
              || widthChanged || homeSplitActive != next.split || appliedInlineOperation != eligibleInlineOperation else { return }
        homePreviewRecheckPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.homePreviewRecheckPending = false
            guard self.fullscreenContainer == nil, self.inlineGeometryTransitionID == nil,
                  !self.derPlayShell.isAnimatingHomePreview else { return }
            self.updateVideoAspect()
        }
    }

    // R518 layoutPersistentVideoCard: root-coordinate sibling, exact scroll clip,
    // bounds/center rather than frame. Fullscreen retains Build25 surface ownership.
    private func layoutPersistentVideoCard() {
        let host = derPlayShell.persistentVideoHost
        let row = derPlayShell.inlineVideoShadow
        guard isViewLoaded, !homeGeometryFrozen, host.superview === homeContainer, let scroll = homeVideoScroll else { return }
        host.frame = homeContainer.bounds
        var target = row.convert(row.bounds, to: host)
        // A transient row aspect must never crop the actual picture.
        if let ratio = homePreviewSourceAspect, target.width > 0, target.height > 0 {
            let aspect = inlinePreviewRotated ? 1 / ratio : ratio
            let width = min(target.width, target.height / aspect)
            let height = width * aspect
            target = CGRect(x: target.midX - width / 2, y: target.midY - height / 2, width: width, height: height)
        }
        let viewport = scroll.convert(scroll.bounds, to: host).intersection(host.bounds)
        // Do not expose the full wallpaper while a non-full Safe Area's
        // source geometry is unverified. Keep the existing waiting card until
        // a matching frame arrives; fullscreen/PiP keep their own ownership.
        if fullscreenContainer == nil, running, displayedVideo,
           videoSurface.superview === inlineVideoContainer {
            let waitingForSafeArea = sessionPreviewCrop != nil && (eligibleInlineOperation == nil || appliedInlineOperation != eligibleInlineOperation)
            if inlineVideoContainer.isHidden != waitingForSafeArea {
                inlineVideoContainer.isHidden = waitingForSafeArea
                derPlayShell.setLivePreviewVisible(!waitingForSafeArea)
            }
        }
        host.setPreviewViewport(inlineVideoContainer.isHidden || viewport.isNull ? .zero : viewport)
        guard target.width.isFinite, target.height.isFinite, target.midX.isFinite, target.midY.isFinite,
              target.width >= 0, target.height >= 0 else { return }
        // Home-only geometry. The receiver, shared renderer and outgoing video
        // never use this radius. Keep original Aspect Fit and Safe Area placement.
        let radius = derPlayShell.updatePreviewCornerRadius(cardSize: target.size)
        // Root-coordinate shadow is separate from both the scroll clip and video mask.
        // Suppress it while the card itself is partially scrolled out of view.
        let shadowTarget = inlineVideoContainer.isHidden ? row.convert(row.bounds, to: homeContainer) : host.convert(target, to: homeContainer)
        let shadowViewport = scroll.convert(scroll.bounds, to: homeContainer)
        derPlayShell.updateHomePreviewShadow(target: shadowTarget, viewport: shadowViewport)
        if running && displayedVideo, let sourceSize = videoSurface.reportedVideoRaster,
           target.width > 0, target.height > 0 {
            let diagnostic = String(format: "Preview corner v252: source=%.0fx%.0f view=%.1fx%.1f homeClip=%.2f pt; source corner pixels unverified", Double(sourceSize.width), Double(sourceSize.height), Double(target.width), Double(target.height), Double(radius))
            if diagnostic != lastHomeCornerDiagnostic {
                lastHomeCornerDiagnostic = diagnostic
                log(diagnostic)
            }
        } else { lastHomeCornerDiagnostic = nil }
        if inlineVideoContainer.layer.cornerRadius != radius {
            inlineVideoContainer.layer.cornerRadius = radius
        }
        if inlineVideoContainer.bounds.size != target.size {
            inlineVideoContainer.bounds = CGRect(origin: .zero, size: target.size)
        }
        if inlineVideoContainer.center != CGPoint(x: target.midX, y: target.midY) {
            inlineVideoContainer.center = CGPoint(x: target.midX, y: target.midY)
        }
        if videoSurface.superview === inlineVideoContainer,
           let operation = appliedInlineOperation {
            let offset = operation.previewPlacement(rotated: inlinePreviewRotated)
                .centerOffset(cardSize: inlineVideoContainer.bounds.size)
            if inlineCropCenterX?.constant != offset.x || inlineCropCenterY?.constant != offset.y {
                videoSurface.releaseAllTouches()
                inlineCropCenterX?.constant = offset.x
                inlineCropCenterY?.constant = offset.y
            }
        }
        inlineVideoContainer.layoutIfNeeded()
        inlinePreviewVisibleRect = host.visibleRect(of: inlineVideoContainer)
        if videoSurface.superview === inlineVideoContainer {

            videoSurface.setPreviewInteractionViewport(inlinePreviewVisibleRect.map {
                host.convert($0, to: inlineVideoContainer).intersection(inlineVideoContainer.bounds)
            } ?? .zero)
        }
        refreshInlineInteraction()
    }

    private func refreshInlineInteraction() {
        guard fullscreenContainer == nil, videoSurface.superview === inlineVideoContainer else { return }
        let enabled = running && displayedVideo && !inlineVideoContainer.isHidden
            && inlineGeometryTransitionID == nil && pendingRootFullscreenEntry == nil && !derPlayShell.isAnimatingHomePreview
            && appliedInlineOperation == eligibleInlineOperation
            && inlinePreviewVisibleRect != nil && videoSurface.window != nil
            && videoSurface.bounds.width > 0 && videoSurface.bounds.height > 0
        if !enabled && videoSurface.isUserInteractionEnabled { videoSurface.releaseAllTouches() }
        videoSurface.isUserInteractionEnabled = enabled
        inlineVideoContainer.isUserInteractionEnabled = enabled
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === homeVideoScroll, fullscreenContainer == nil else { return }
        layoutPersistentVideoCard()
    }

    private func makeControlButton(_ control: CarPlayControl) -> UIButton {
        var configuration = UIButton.Configuration.tinted()
        configuration.image = UIImage(systemName: control.symbol)
        configuration.cornerStyle = .capsule
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            DerPlayHaptics.lightImpact()
            if control == .siri, self?.permitsLegacyHandlebar == true { self?.handlebarBluetooth.siriRequested() }
            self?.receiver.press(control)
        })
        button.accessibilityLabel = control.title
        button.showsLargeContentViewer = true; button.largeContentTitle = control.title
        return button
    }
    /// The keys worth a button on a touch screen; knob up/down/select stay on keyboards.
    private static let barControls: [CarPlayControl] = [.home, .back, .siri, .previous, .playPause, .next, .hookSwitch]
    @objc private func videoOutputSettingChanged() {
        guard !running else { return }
        refreshVideoOutputSummary()
        (settingsNavigation?.topViewController as? SettingsPageController)?.refreshDetails()
    }
    @objc private func saveBrowserPorts() {
        guard !running, let browserPort else { return }
        let defaults = UserDefaults.standard
        guard browserPortError == nil else { return }
        defaults.set(Int(browserPort), forKey: "videoOutputPort")
        if secureVideoOutputPortField.text?.isEmpty == false, let secureBrowserPort {
            defaults.set(Int(secureBrowserPort), forKey: "secureVideoOutputPort")
        } else {
            defaults.removeObject(forKey: "secureVideoOutputPort")
        }
    }
    @objc private func videoOutputToggled() {
        guard !running else { return }
        UserDefaults.standard.set(videoOutputSwitch.isOn, forKey: "videoOutputEnabled")
        refreshNetworkSummary()
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    private var browserAddress: String? {
        return ReceiverConfiguration.wifiIPv4Address()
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
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
    }

    @discardableResult
    private func configureConnectionCard(_ card: UIStackView, title: String, symbol: String, color: UIColor,
                                         instructions: String, status: UILabel, cardTitle: UILabel? = nil) -> UILabel {
        configureOutputCard(card)
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = color
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let titleLabel = cardTitle ?? UILabel()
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
        let unavailable = CWL("未连接 Wi-Fi")
        browserURLLabel.text = browserURL ?? (browserPort == nil ? CWL("HTTP 端口无效") : unavailable)
        browserCopyButton.isEnabled = browserURL != nil
        secureBrowserURLLabel.text = secureBrowserURL ?? (browserPortError == nil ? unavailable : CWL("请检查 HTTPS 端口"))
        secureBrowserCopyButton.isEnabled = secureBrowserURL != nil
        scheduleDashboardRefresh()
    }

    private func refreshVideoOutputSummary() {
        let modeTitle = modeControl.selectedSegmentIndex == 2 ? CWL("连接到 iPad")
            : modeControl.selectedSegmentIndex == 0 ? CWL("CarPlay 接收屏")
            : outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
        derPlayShell.updateOutputTitle(modeTitle)
        let profile = (try? connectionProfiles.load())?.active
        displayedConnectionName = profile.flatMap { profileModeTitle(for: $0.snapshot) == modeTitle ? $0.name : nil }
        derPlayShell.updateConnectionProfileTitle(displayedConnectionName ?? modeTitle)
        if homeControlModeLabel.text != modeTitle { homeControlModeLabel.text = modeTitle }
        refreshHomeControlProgress()
        sizeModeControl.setTitle(usesLocalPhysicalSafeArea && DisplayViewArea.load(output: outputMode.rawValue, instrument: motoplaySettingsKey).isFull ? CWL("自动适配") : CWL("跟随车机"), forSegmentAt: 0)
        scheduleDashboardRefresh()
        browserMapSwitch.isEnabled = !running
        videoOutputSwitch.isEnabled = !running && outputMode == .browser
        videoOutputPortField.isEnabled = !running && outputMode == .browser && videoOutputSwitch.isOn
        secureVideoOutputPortField.isEnabled = videoOutputPortField.isEnabled
        secureVideoOutputPortField.placeholder = String(defaultSecurePort)
        portStatus.text = browserPortError ?? (running ? CWL("刷新 CarPlay 后修改生效。") : CWL("启动 CarPlay 后即可打开上方地址。"))
        let showsLocalOutput = modeControl.selectedSegmentIndex != 2
        zeehoCard.isHidden = !showsLocalOutput || outputMode.zeehoProfile == nil
        if !running {
            let address = usesAutomaticZeehoAddress ? "自动查找车机 IP" : "车机 IP：\(activeZeehoAddressField.text ?? "192.168.0.1")"
            updateZeehoStatus("等待启动 CarPlay · \(address)")
        }
        ninebotCard.isHidden = !showsLocalOutput || outputMode.ninebotMode == nil
        refreshNinebotVehicleAutoWake()
        if !running { updateNinebotStatus("等待启动 CarPlay · 车机 IP：\(importedVehicle?.address ?? activeNinebotAddressField.text ?? "")") }
        if outputMode == .voge250RR {
            motorcycleCardInstructions?.text = MotorcycleProfile.voge250RR.instructions
        } else {
            motorcycleCardInstructions?.text = CWL("加入车机 Wi-Fi 后启动 CarPlay。车型说明和连接参数可在连接设置中查看。")
        }
        motorcycleCard.isHidden = !showsLocalOutput || outputMode.motorcycleProfile == nil
        vogeTestPatternButton.isHidden = (outputMode != .voge250RR && outputMode != .automotiveEasyConn) || modeControl.selectedSegmentIndex != 1
        cfmotoCard.isHidden = !showsLocalOutput || !outputMode.cfmoto
        if !running {
            updateCfmotoStatus("等待启动 CarPlay · 车机 IP：\(cfmotoAddressField.text?.isEmpty == false ? cfmotoAddressField.text! : "自动取网关")")
        }
        eylinkCard.isHidden = !showsLocalOutput || !outputMode.eylink
        if !running {
            updateEylinkStatus("等待启动 CarPlay · 车机 IP：\(eylinkAddressField.text?.isEmpty == false ? eylinkAddressField.text! : "192.168.43.1")")
        }
        tailingCard.isHidden = !showsLocalOutput || !outputMode.isTailing
        if outputMode == .declaredProtocol {
            tailingCardTitle.text = importedVehicle?.displayName
            tailingCardHelp?.text = CWL("加入车机 Wi-Fi 后启动 CarPlay。")
            if !running { updateTailingStatus(CWL("等待启动 CarPlay")) }
        } else if outputMode == .tailingSeven {
            tailingCardTitle.text = outputMode.title
            tailingCardHelp?.text = CWL("iPhone 加入车机 Wi-Fi，启动 CarPlay，再从车机手动进入投屏页面。")
            if !running { updateTailingStatus(CWL("等待启动 CarPlay")) }
        } else {
            tailingCardTitle.text = CWL("台铃 4.3 寸连接")
            tailingCardHelp?.text = CWL("iPhone 加入车机的 Wi-Fi，打开车机投屏，再启动本机 CarPlay。画面在车机上显示，操作在 iPhone 上完成。")
            if !running { updateTailingStatus(CWL("等待启动 CarPlay · 车机 IP：{1}", [tailingAddressField.text ?? "192.168.1.1"])) }
        }
        carLinkCard.isHidden = !showsLocalOutput || outputMode != .carLinkDirect
        carLifeCard.isHidden = !showsLocalOutput || outputMode != .carLife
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
        guard pictureInPictureSwitch.isOn, running, displayedVideo else { return }
        if !pictureInPicture.start() { statusLabel.text = CWL("暂时无法开启画中画") }
    }
    private var displayAspectHeight: CGFloat {
        let plan = planDisplay(for: targetScreen)
        return plannedHomePreviewOperation(for: plan)?.previewAspect ?? CGFloat(plan.height) / CGFloat(plan.width)
    }
    // Capture from the same finalized configuration given to receiver.start;
    // do not re-read settings or infer margins from wallpaper pixels.
    private func captureSessionPreviewCrop(_ config: ReceiverConfiguration) {
        // The declared Safe Area is the operation region even when iOS draws
        // wallpaper outside it. Reuse the finalized measurement, not UIKit's
        // current preview insets. Explicit protocol overrides retain precedence.
        let measured: DisplayViewArea.Rect? = config.localProtocolSafeArea.flatMap { local in
            guard local.isValid(canvasWidth: config.width, canvasHeight: config.height) else { return nil }
            return .init(x: local.x, y: local.y, width: local.width, height: local.height)
        }
        sessionPreviewCrop = DerPlayGeometryAdapter.safeAreaPreview(area: config.viewArea,
            override: config.protocolAreaOverride, local: measured, width: config.width, height: config.height)
        if let crop = sessionPreviewCrop {
            let rect = crop.operation
            log("DerPlay inline Safe Area: \(rect.x),\(rect.y) \(rect.width)x\(rect.height) / \(crop.width)x\(crop.height)")
        }
    }

    private static func localDecodeFormats() -> ArraySlice<AudioFormatID>? {
        var size: UInt32 = 0
        guard AudioFormatGetPropertyInfo(kAudioFormatProperty_DecodeFormatIDs, 0, nil, &size) == noErr,
              size > 0, Int(size) % MemoryLayout<AudioFormatID>.stride == 0 else { return nil }
        var formats = [AudioFormatID](repeating: 0, count: Int(size) / MemoryLayout<AudioFormatID>.stride)
        let status = formats.withUnsafeMutableBytes { bytes in
            AudioFormatGetProperty(kAudioFormatProperty_DecodeFormatIDs, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr, Int(size) <= formats.count * MemoryLayout<AudioFormatID>.stride,
              Int(size) % MemoryLayout<AudioFormatID>.stride == 0 else { return nil }
        return formats.prefix(Int(size) / MemoryLayout<AudioFormatID>.stride)
    }

    private func configureDisplay(_ config: inout ReceiverConfiguration, retainingBrowserDeclaration: DisplayPlan? = nil) {
        let screen = targetScreen
        liveBrowserScreenKey = screen?.key
        // Fixed wire format from existing browser/CarLife/generic EasyConn implementations.
        reportedPCMTransport = genericAudioEvidenceMode != nil ? .signed16LittleEndian : nil
        if isLocalCarPlayOnly {
            // Hardware support is device evidence, not proof of every stream profile.
            let h264 = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
            let audioSession = AVAudioSession.sharedInstance()
            let rate = audioSession.sampleRate
            let channels = audioSession.outputNumberOfChannels
            let maximumChannels = audioSession.maximumOutputNumberOfChannels
            reportedLocalAudioRate = rate > 0 ? rate : nil
            reportedLocalAudioChannels = channels > 0 ? channels : nil
            reportedLocalAudioMaxChannels = maximumChannels > 0 ? maximumChannels : nil
            let decodeFormats = Self.localDecodeFormats()
            reportedLocalAAC = decodeFormats?.contains(kAudioFormatMPEG4AAC)
            reportedLocalPCM = decodeFormats?.contains(kAudioFormatLinearPCM)
            log("Local AAC decode format: \(reportedLocalAAC.map { String($0) } ?? "unknown")")
            reportedH264 = h264
            let hevc = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
            reportedH265 = hevc
            log("Local VideoToolbox hardware decode: H264=\(h264), HEVC=\(hevc)")
        }
        var plan = planDisplay(for: screen)
        let retainedBrowserRate = outputMode == .browser && !isLocalCarPlayOnly &&
            frameRateControl.selectedSegmentIndex == 0 && (screen?.refreshHz ?? 0) <= 0
            ? (retainingBrowserDeclaration ?? browserRetainedDeclaration) : nil
        if let previous = retainedBrowserRate {
            plan.fps = previous.fps; plan.rawFPS = previous.rawFPS
            log("Browser refresh unknown: retaining previous native declaration \(previous.fps) FPS for this restart; not a new peer report")
        }
        config.dockPosition = DerPlayDockPosition.saved(output: outputMode.rawValue)
        config.width = plan.width; config.height = plan.height
        config.usesRequestedFullAreas = plan.usesRequestedFullAreas
        config.usesReportedRaster = plan.usesReportedRaster
        // Only an exact selected report bypasses the manual preset step. The
        // same plan.fps reaches the engine, /info and downstream CarLife output.
        config.rawFPS = plan.rawFPS == plan.fps && ProjectionConfigurationPolicy.supportsRawFPS(plan.fps) ? plan.rawFPS : nil
        config.maxFPS = plan.fps; config.videoCodec = plan.codec
        // H.264 is the baseline declaration (no hevcInfo), not an extra /info field.
        // Distinguish positive endpoint evidence from the existing compatibility choice.
        if outputMode == .browser || outputMode == .carLife || outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true {
            let evidence = reportedH264.map { $0 ? "reported" : "not detected" } ?? "unknown"
            log("Native video declaration: \(plan.codec == .h264 ? "H.264" : "H.265"); endpoint H.264 evidence=\(evidence); selection=\(genericNativeCodecDecision().reason)")
        }
        if retainedBrowserRate == nil, let reportedFPS = plan.rawFPS {
            log("Native video FPS selection: reported=\(reportedFPS), declared=\(plan.fps), exact=\(config.rawFPS != nil)")
        }
        config.widthPhysicalMM = plan.physicalWidthMM
        log("Native display width plan: output=\(outputMode.rawValue) policy=system-native-default plannedMM=\(plan.physicalWidthMM) raster=\(plan.width)x\(plan.height); peer layout unverified")
        if plan.usesRequestedFullAreas {
            // Full View/Safe Area follows the compatible source raster, not the raw peer size.
            config.viewArea = .full
            config.protocolAreaOverride = nil
            config.localProtocolSafeArea = nil
        } else {
            let regionSettings = DisplayViewArea.loadSettings(output: outputMode.rawValue, instrument: motoplaySettingsKey)
            config.viewArea = regionSettings.area
            config.protocolAreaOverride = regionSettings.protocolOverride
            if let override = config.protocolAreaOverride {
                if override.isApplicable(to: config.viewArea, width: config.width, height: config.height) {
                    log("DerPlay configured protocol area: Safe Area=\(String(describing: override.safeArea)), drawOutside=\(String(describing: override.drawOutside)); declaration only")
                } else {
                    log("DerPlay configured protocol area inactive: raster changed; reopen region settings")
                    config.protocolAreaOverride = nil
                }
            }
            // Manual protocol geometry is not evidence of physical screen measurement.
            config.localProtocolSafeArea = config.protocolAreaOverride?.safeArea != nil ? nil :
                physicalSafeArea.declaration(scene: viewIfLoaded?.window?.windowScene,
                    localOnly: usesLocalPhoneAutoGeometry, viewAreaIsFull: config.viewArea.isFull,
                    width: config.width, height: config.height)
        }
        if let safe = config.localProtocolSafeArea {
            log("DerPlay measured Safe Area: \(safe.x),\(safe.y) \(safe.width)x\(safe.height) / \(config.width)x\(config.height)")
        }
        config.browserPerformance = selectedPerformance
        config.showTouches = showTouchesSwitch.isOn
        // Experiment: ask CarPlay to style multitone silver OEM artwork as a mask.
        // Custom photos and complete-image fallbacks remain prerendered.
        let mask = defaultVehicleAppearanceArtwork()
        config.oemIconPNG = customVehicleIcon ?? mask ?? defaultVehicleIcon()
        config.oemIconPrerendered = customVehicleIcon != nil || mask == nil
        log("CarPlay OEM icon: \(config.oemIconPNG == nil ? "none" : config.oemIconPrerendered ? "prerendered" : "mask"), size=\(ProjectionDisplayCompatibility.vehicleButtonSize(config.oemIconPNG) ?? 0)")
        let vehicleLabel = String((nameField.text ?? "").prefix(12))
        config.oemIconLabel = vehicleLabel.isEmpty ? "DerPlay" : vehicleLabel
        let source = outputMode != .browser ? headUnitOutput.selectedTitle
            : followsCarScreen ? (screen.map { CWL("车机屏幕 {1}", [String(describing: $0.title)]) } ?? CWL("尚无车机屏幕，用固定分辨率")) : CWL("固定尺寸")
        log(CWL("画面计划：{1}×{2} @ {3} FPS {4}（{5}{6}）", [String(describing: plan.width), String(describing: plan.height), String(describing: plan.fps), String(describing: plan.codec.displayName), String(describing: source), String(describing: lightLevel > 0 ? CWL("，减轻档 {1}", [String(describing: lightLevel)]) : "")]))
        config.externalMapEnabled = browserMapSwitch.isOn && (outputMode != .browser || config.videoOutputPort != nil)
        config.browserAudio = outputMode == .browser
        let browserAudioReport = config.browserAudio && primaryViewer != nil ? reportedBrowserDisplay : nil
        config.browserMusicSampleRate = browserAudioReport?.nativeMusicRate
        config.browserMusicChannels = browserAudioReport?.audioCurrentChannels
        config.browserMaximumChannels = browserAudioReport?.audioMaxChannels
        config.browserAAC48 = browserAudioReport?.supportsAAC
        if let profile = outputMode.zeehoProfile {
            config.zeehoHandlebarInput = outputMode == .zeehoAE6
            config.zeehoProfile = profile
            config.zeehoQianjiang = outputMode == .qjSaisai450
            config.zeehoFrameRate = selectedZeehoFrameRate
            config.zeehoVideoMode = selectedZeehoVideoMode
            config.zeehoBitrate = (outputMode == .zeehoAE4i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3) ? selectedZeehoAE4iBitrate : .auto
            config.zeehoEncodeProfile = (outputMode == .zeehoAE4i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3) ? selectedZeehoAE4iEncodeProfile : .baseline
            config.zeehoAutomaticAddress = usesAutomaticZeehoAddress
            config.zeehoAddress = outputMode == .zeehoAE5i ? "" : (activeZeehoAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let profile = outputMode.motorcycleProfile {
            config.motorcycleProfile = profile
            if profile == .easyConnGeneric {
                config.genericEasyConnMaxFPS = genericEasyConnFPSLimit
                config.genericEasyConnAutomaticFPS = genericEasyConnAutomaticFPS
            }
            if profile.isAutomotiveEasyConn {
                config.genericEasyConnMaxFPS = automotiveCanvas.sourceFPS(preferred: automotiveFPS)
                config.genericEasyConnAutomaticFPS = automotiveAutomaticFPS && automotiveCanvas != .experimental4032
            }
            if profile.usesGenericEasyConnMedia {
                let autoMatch = followsCarScreen && legacyGenericEasyConnRaster == nil
                config.easyConnCanvasPreflightEnabled = modeControl.selectedSegmentIndex == 1 && autoMatch
                config.easyConnResolutionTier = selectedResolutionTier
            }
            if profile.usesEryaPorts {
                config.eryaVideoPort = UInt16(eryaVideoPortField.text ?? "") ?? 0
                config.eryaControlPort = UInt16(eryaControlPortField.text ?? "") ?? 0
            }
            config.motorcycleAddress = (motorcycleAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.motorcycleBluetoothID = UserDefaults.standard.string(forKey: motorcycleBluetoothKey).flatMap(UUID.init(uuidString:))
        }
        if let profile = cfmotoProfile {
            config.cfmotoAddress = (cfmotoAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.cfmotoProfile = profile
        }
        if let profile = eylinkProfile {
            config.eylinkAddress = (eylinkAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.eylinkProfile = profile
        }
        if let mode = outputMode.ninebotMode {
            config.ninebotAddress = importedVehicle?.address ?? (activeNinebotAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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
            config.tailingPhoneInfo = TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
                versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                model: UIDevice.current.model, systemVersion: UIDevice.current.systemVersion,
                width: Int(screen.bounds.width * screen.scale), height: Int(screen.bounds.height * screen.scale), rotation: rotation)
        }
        if let importedVehicle, importedVehicle.engine.usesDeclaredProtocol {
            config.declaredProtocolOutput = importedVehicle
        } else if outputMode == .tailingSeven {
            let target = (tailingSevenAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.tailingSevenAddress = target.isEmpty ? PxcConnection.gateway(for: config.address) ?? "192.168.10.1" : target
        }
        if outputMode == .tailing {
            config.tailingAddress = (tailingAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        }
        if outputMode.isZXMoto {
            let address = (zxmotoAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            config.zxmotoAddress = address.isEmpty ? outputMode.zxmotoPresetAddress : address
            config.zxmotoPort = UInt16(zxmotoPortField.text ?? "") ?? 11111
        }
        if outputMode == .carLinkDirect { config.carLinkHeadUnitAddress = carLinkAddress }
        config.carLifeEnabled = outputMode == .carLife
        config.carLifeAutomaticRaster = config.carLifeEnabled && followsCarScreen && lightLevel < 2
        config.carLifeAutomaticFPS = config.carLifeEnabled && frameRateControl.selectedSegmentIndex == 0 && lightLevel < 1
        config.carLifePreflightEnabled = config.carLifeEnabled && modeControl.selectedSegmentIndex == 1 &&
            (config.carLifeAutomaticRaster || config.carLifeAutomaticFPS)
        config.nativeInputPreflightEnabled = modeControl.selectedSegmentIndex == 1 && config.audioEnabled &&
            (config.carLifeEnabled || config.usesGenericEasyConnAudio)
        config.carLifeCanvasDirection = carLifeCanvasDirection
        config.carLifeResolutionTier = selectedResolutionTier
        let carLifeAddress = (carLifeAddressField.text ?? "").trimmingCharacters(in: .whitespaces)
        config.carLifeAddress = !config.carLifeEnabled || carLifeAddress.isEmpty ? nil : carLifeAddress
    }
    @objc private func carLifeDirectionChanged() {
        guard !running, !waitingForNetwork else { return }
        UserDefaults.standard.set(carLifeCanvasDirection.rawValue, forKey: "derplay.carLife.canvasDirection")
        updateVideoAspect()
        reloadVisibleSettings()
    }
    @objc private func orientationChanged() {
        guard !running else { return }
        UserDefaults.standard.set(orientationControl.selectedSegmentIndex == 1, forKey: "portraitDisplay")
        updateVideoAspect()
        reloadVisibleSettings()
    }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        if physicalSafeArea.isCalibrating { return .all }
        if let mask = rootFullscreenMask { return mask }
        if let controller = fullscreenController { return controller.orientationMask }
        return .all
    }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        if fullscreenContainer == nil {
            let id = UUID()
            inlineGeometryTransitionID = id
            connectionControlLayer?.setLayoutReconciliationSuspended(true)
            derPlayShell.setDashboardRootTransitionActive(true)
            if !homeGeometryFrozen {
                // Finish any pre-existing home animation at the outgoing size.
                finishHomeLayoutForSystemTransition()
                if let scroll = homeVideoScroll {
                    homeScrollWasEnabled = scroll.isScrollEnabled
                    scroll.setContentOffset(scroll.contentOffset, animated: false)
                    scroll.isScrollEnabled = false
                }
                layoutPersistentVideoCard()
                homeGeometryFrozen = true
                homeContainer.isUserInteractionEnabled = false
            }
            refreshInlineInteraction()
            let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
                guard let self, self.inlineGeometryTransitionID == id else { return }
                // UIKit owns rotation. Keep the outgoing home bounds, safe-area
                // constants, scroll clip and live video geometry fixed.
                self.homeContainer.center = CGPoint(x: self.view.bounds.minX + size.width / 2,
                                                    y: self.view.bounds.minY + size.height / 2)
            }, completion: { [weak self] context in
                self?.finishHomeRootTransition(id, cancelled: context.isCancelled)
            })
            if !registered { finishHomeRootTransition(id, cancelled: false) }
        } else {
            finishHomeLayoutForSystemTransition()
        }
        if physicalSafeArea.isCalibrating {
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.physicalSafeArea.scheduleLocalCalibrationResumeIfNeeded()
            }
        }
        guard fullscreenController == nil, fullscreenContainer != nil else { return }
        let id = fullscreenLifecycle.beginGeometry()
        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        let registered = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self, self.fullscreenLifecycle.finishGeometry(id) else { return }
            self.videoSurface.isUserInteractionEnabled = self.running && self.displayedVideo && !self.fullscreenLifecycle.stopPending
            self.scheduleSettledPhysicalSafeAreaCapture()
        }
        if !registered, fullscreenLifecycle.finishGeometry(id) {
            videoSurface.isUserInteractionEnabled = running && displayedVideo && !fullscreenLifecycle.stopPending
            scheduleSettledPhysicalSafeAreaCapture()
        }
    }

    private func finishHomeRootTransition(_ id: UUID, cancelled: Bool) {
        guard inlineGeometryTransitionID == id else { return }
        // Keep content animations and input suspended until the complete home
        // geometry (including its sibling video and playback button) is settled.
        UIView.performWithoutAnimation {
            homeGeometryFrozen = false
            reconcileHomeRootLayout()
            derPlayShell.setDashboardRootTransitionActive(false)
            reconcileHomeRootLayout()
        }
        inlineGeometryTransitionID = nil
        homeVideoScroll?.isScrollEnabled = homeScrollWasEnabled
        homeContainer.isUserInteractionEnabled = true
        if let entry = pendingRootFullscreenEntry {
            DispatchQueue.main.async { [weak self] in
                self?.finishPendingRootFullscreenEntry(entry.id,
                    cancelled: cancelled || ProcessInfo.processInfo.systemUptime >= entry.deadline)
            }
        } else {
            connectionControlLayer?.setLayoutReconciliationSuspended(false)
            refreshInlineInteraction()
            if fullscreenContainer == nil, fullscreenReturnMask != nil, rootFullscreenMask == nil {
                restoreRootFullscreenOrientation()
            }
        }
    }

    private var usesLocalPhysicalSafeArea: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return UIDevice.current.userInterfaceIdiom == .phone && modeControl.selectedSegmentIndex == 1 &&
            outputMode == .browser && !videoOutputSwitch.isOn
        #endif
    }

    private var usesLocalPhoneAutoGeometry: Bool {
        usesLocalPhysicalSafeArea && followsCarScreen && DisplayViewArea.load(output: outputMode.rawValue, instrument: motoplaySettingsKey).isFull
    }

    // R518 beginLocalCalibrationIfNeeded at the explicit local start boundary,
    // before configureDisplay and receiver.start. External outputs and fixed
    // or custom-area configurations keep their Build25 display path.
    private func beginLocalCalibrationIfNeeded() -> Bool {
        guard usesLocalPhoneAutoGeometry, !running, !waitingForNetwork, !projectionRestart.isAutomatic,
              fullscreenContainer == nil, settingsNavigation?.presentedViewController == nil,
              settingsNavigation == nil || settingsNavigation?.parent === self,
              connectionControlLayer?.acceptsPlaybackTap != false else { return false }
        let plan = planDisplay(for: targetScreen)
        return physicalSafeArea.beginLocalCalibrationIfNeeded(from: self, width: plan.width, height: plan.height,
            log: { [weak self] in self?.log($0) }) { [weak self] in
            guard let self, !self.running, !self.waitingForNetwork,
                  self.usesLocalPhoneAutoGeometry, self.identity != nil else { return }
            self.toggleReceiver()
            self.reloadVisibleSettings()
        }
    }

    private var localFullCanvasRasterMatches: Bool {
        guard localFullCanvasActive, let liveDisplay,
              FullscreenSafeAreaGeometry.matchesProtocolRaster(videoSurface.reportedVideoRaster,
                width: liveDisplay.width, height: liveDisplay.height) else { return false }
        return FullscreenSafeAreaGeometry.matchesCanvasAspect(videoSurface.reportedVideoPresentationSize,
            width: liveDisplay.width, height: liveDisplay.height)
    }

    private func fullscreenDestinationIsStable(in container: UIView) -> Bool {
        guard fullscreenLifecycle.isGeometryStable,
              fullscreenController?.geometryTransitioning != true,
              let window = container.window, let scene = window.windowScene,
              scene.activationState == .foregroundActive,
              FullscreenSafeAreaGeometry.matchesFullWindowDestination(container.bounds,
                  window: window.bounds, scene: scene.coordinateSpace.bounds) else { return false }
        let mask = fullscreenController?.orientationMask ?? rootFullscreenMask
        guard let mask, let current = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation),
              mask.contains(current) else { return false }
        return true
    }

    // R518 fullscreenVideoInsets: exact raster and presentation, settled full-window destination,
    // otherwise use original physical obstruction fallback (not a synthetic safe area).
    private func fullscreenVideoInsets(in container: UIView) -> UIEdgeInsets {
        guard localFullscreenGeometryActive else { return .zero }
        let viewportIsStable = fullscreenDestinationIsStable(in: container)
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

    private func updateFullscreenSurfaceGeometry() {
        guard running, displayedVideo, let container = fullscreenContainer, videoSurface.superview === container,
              fullscreenSurfaceConstraints.count == 4,
              fullscreenSurfaceConstraints.allSatisfy(\.isActive) else { return }
        guard container.bounds.width.isFinite, container.bounds.height.isFinite,
              container.bounds.width > 0, container.bounds.height > 0 else { return }
        let insets = fullscreenVideoInsets(in: container)
        let surface = container.bounds.inset(by: insets)
        let plannedSurface = surface
        let constants = [plannedSurface.minX - container.bounds.minX, plannedSurface.maxX - container.bounds.maxX,
                         plannedSurface.minY - container.bounds.minY, plannedSurface.maxY - container.bounds.maxY]
        // R518 releases old gestures before the constraint/touch coordinate space changes.
        let changed = zip(fullscreenSurfaceConstraints, constants).contains { abs($0.0.constant - $0.1) > 0.01 }
        if changed {
            videoSurface.releaseAllTouches()
            for (constraint, value) in zip(fullscreenSurfaceConstraints, constants) { constraint.constant = value }
            container.setNeedsLayout()
        }
        if localFullscreenGeometryActive, let liveDisplay, container.window != nil {
            let evidence = FullscreenSafeAreaGeometry.evidenceLine(width: liveDisplay.width, height: liveDisplay.height,
                raster: videoSurface.reportedVideoRaster, presentation: videoSurface.reportedVideoPresentationSize,
                viewport: container.bounds, stable: fullscreenDestinationIsStable(in: container),
                protocolEligible: localFullCanvasActive,
                measuredInsets: .init(top: container.safeAreaInsets.top, left: container.safeAreaInsets.left, bottom: container.safeAreaInsets.bottom, right: container.safeAreaInsets.right),
                appliedInsets: .init(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right), multiRegion: false)
                + " " + FullscreenSafeAreaGeometry.bottomGapEvidence(viewport: container.bounds, surface: plannedSurface, presentation: videoSurface.reportedVideoPresentationSize)
                + " " + FullscreenSafeAreaGeometry.observedBottomEvidence(viewport: container.bounds, planned: plannedSurface, observed: videoSurface.frame, stable: fullscreenDestinationIsStable(in: container) && videoSurface.transform.isIdentity)
            if evidence != lastFullscreenGeometryEvidence {
                if !fullscreenGeometryHistory.hasActiveSession {
                    fullscreenGeometryHistory.beginSession(configuration: "local fullscreen \(liveDisplay.width)x\(liveDisplay.height)")
                }
                lastFullscreenGeometryEvidence = evidence
                fullscreenGeometryHistory.append(evidence)
                log(evidence)
            }
        }
    }

    private func capturePhysicalSafeArea() {
        guard usesLocalPhysicalSafeArea, running, displayedVideo, let container = fullscreenContainer,
              videoSurface.superview === container, !fullscreenLifecycle.isTransitioning,
              fullscreenLifecycle.geometryID == nil, fullscreenController?.geometryTransitioning != true else { return }
        let owner: UIViewController = fullscreenController.map { $0 as UIViewController } ?? self
        if physicalSafeArea.capture(owner: owner, container: container) {
            log("DerPlay measured local fullscreen safe area; available for next compatible start")
        }
    }

    // UIKit may report its final layout before the transition IDs are cleared.
    // Recheck once on the next main-loop turn; the original capture guards still apply.
    private func scheduleSettledPhysicalSafeAreaCapture() {
        guard usesLocalPhysicalSafeArea, let container = fullscreenContainer else { return }
        DispatchQueue.main.async { [weak self, weak container] in
            guard let self, let container, self.fullscreenContainer === container else { return }
            self.updateFullscreenSurfaceGeometry()
            self.capturePhysicalSafeArea()
        }
    }

    @objc private func showFullscreen() {
        guard running, displayedVideo, fullscreenContainer == nil, presentedViewController == nil,
              navigationController?.presentedViewController == nil, view.window != nil,
              videoSurface.superview === inlineVideoContainer, videoSurface.window != nil,
              inlineGeometryTransitionID == nil, pendingRootFullscreenEntry == nil, transitionCoordinator == nil,
              navigationController?.transitionCoordinator == nil else { return }
        if connectionControlLayer?.isExpandedOrMoving == true {
            pendingFullscreenAfterConnectionClose = true
            return
        }
        finishHomeLayoutForSystemTransition()
        layoutPersistentVideoCard()
        connectionControlLayer?.setLayoutReconciliationSuspended(true)
        videoSurface.releaseAllTouches()
        view.endEditing(true)
        view.layoutIfNeeded()
        let plan = liveDisplay ?? planDisplay(for: targetScreen)
        let mask = DerPlayFullscreenCoordinator.targetMask(isPad: UIDevice.current.userInterfaceIdiom == .pad,
            padPortrait: orientationControl.selectedSegmentIndex == 1,
            videoPortrait: DerPlayVideoInteractionPolicy.videoIsPortrait(presentation: videoSurface.reportedVideoPresentationSize,
                declaredWidth: plan.width, declaredHeight: plan.height))
        if #available(iOS 18.0, macCatalyst 18.0, *),
           !UIAccessibility.isReduceMotionEnabled, !inlinePreviewRotated,
           inlinePreviewVisibleRect == inlineVideoContainer.convert(inlineVideoContainer.bounds, to: derPlayShell.persistentVideoHost),
           DerPlayFullscreenCoordinator.canUseNativeZoom(view: view, inlineVideoContainer: inlineVideoContainer, mask: mask) {
            presentNativeFullscreen(mask: mask, zoom: true)
            return
        }
        #if !targetEnvironment(macCatalyst)
        if let scene = view.window?.windowScene,
           UIDevice.current.userInterfaceIdiom == .phone || UIDevice.current.userInterfaceIdiom == .pad {
            fullscreenReturnMask = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation)
            // UIKit coordinates the destination presentation and orientation.
            // Keep the outgoing home visible until the coordinated handoff.
            presentNativeFullscreen(mask: mask, zoom: false)
            return
        }
        #endif
        mountRootFullscreen()
    }

    private func finishPendingRootFullscreenEntry(_ entry: UUID, cancelled: Bool) {
        guard pendingRootFullscreenEntry?.id == entry, inlineGeometryTransitionID == nil else { return }
        // Layout callbacks can describe an unrelated size change. Wait for
        // the requested interface orientation (or the explicit failure path).
        if !cancelled, let mask = rootFullscreenMask {
            guard let scene = viewIfLoaded?.window?.windowScene,
                  let current = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation),
                  mask.contains(current) else { return }
        }
        pendingRootFullscreenEntry = nil
        guard running, displayedVideo, fullscreenContainer == nil, viewIfLoaded?.window != nil,
              presentedViewController == nil, navigationController?.presentedViewController == nil,
              UIApplication.shared.applicationState == .active else {
            rootFullscreenMask = nil
            restoreRootFullscreenOrientation()
            connectionControlLayer?.setLayoutReconciliationSuspended(false)
            refreshInlineInteraction()
            return
        }
        if let mask = rootFullscreenMask,
           let scene = view.window?.windowScene,
           let current = DerPlayFullscreenCoordinator.exactMask(for: scene.interfaceOrientation),
           !mask.contains(current) {
            // Orientation refused or not settled: preserve existing fallback.
            log("DerPlay fullscreen orientation fallback: cancelled=\(cancelled)")
            rootFullscreenMask = nil
            setNeedsUpdateOfSupportedInterfaceOrientations()
            navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        UIView.performWithoutAnimation { reconcileHomeRootLayout() }
        mountRootFullscreen()
    }

    private func restoreRootFullscreenOrientation() {
        let returnMask = fullscreenReturnMask
        fullscreenReturnMask = nil
        rootFullscreenMask = nil
        guard let returnMask else { return }
        DerPlayFullscreenCoordinator.requestOrientation(returnMask, on: self) { [weak self] error in
            guard let self, self.fullscreenContainer == nil, self.pendingRootFullscreenEntry == nil else { return }
            self.log("DerPlay restore orientation: \(error.localizedDescription)")
        }
    }

    private func mountRootFullscreen() {
        guard running, displayedVideo, fullscreenContainer == nil else { return }
        UIView.performWithoutAnimation {
            NSLayoutConstraint.deactivate(inlineVideoConstraints)
            videoSurface.setPreviewInteractionViewport(nil)

            videoSurface.transform = .identity
            videoSurface.removeFromSuperview()
            let container = UIView(); container.backgroundColor = .black; container.translatesAutoresizingMaskIntoConstraints = false
            fullscreenContainer = container; view.addSubview(container); container.addSubview(videoSurface)
            log("Fullscreen v252: root container radius=\(container.layer.cornerRadius) shared surface radius=\(videoSurface.layer.cornerRadius); home clip not inherited")
            videoSurface.isUserInteractionEnabled = true
            videoSurface.translatesAutoresizingMaskIntoConstraints = false
            fullscreenConstraints = [container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                container.trailingAnchor.constraint(equalTo: view.trailingAnchor), container.topAnchor.constraint(equalTo: view.topAnchor),
                container.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
            fullscreenSurfaceConstraints = [videoSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                videoSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor), videoSurface.topAnchor.constraint(equalTo: container.topAnchor),
                videoSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor)]
            fullscreenConstraints += fullscreenSurfaceConstraints
            NSLayoutConstraint.activate(fullscreenConstraints)
            if !sessionHasVehicleButton { addFullscreenExitButton(to: container) }
            navigationController?.setNavigationBarHidden(true, animated: false)
            setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
            view.layoutIfNeeded()
            updateFullscreenSurfaceGeometry()
            container.layoutIfNeeded()
        }
    }

    private func presentNativeFullscreen(mask: UIInterfaceOrientationMask, zoom: Bool) {
        let controller = NativeVideoFullscreenController(orientationMask: mask)
        let entryID = fullscreenLifecycle.beginEntry()
        fullscreenController = controller
        let container = controller.view!
        container.backgroundColor = .black
        fullscreenContainer = container
        videoSurface.isUserInteractionEnabled = false
        if zoom, #available(iOS 18.0, macCatalyst 18.0, *) {
            DerPlayFullscreenCoordinator.configureZoom(controller) { [weak self] in
                guard let self, self.running, self.displayedVideo,
                      !self.inlineVideoContainer.isHidden, !self.inlineVideoContainer.bounds.isEmpty else { return nil }
                return self.inlineVideoContainer
            }
        }
        controller.entryWillAppear = { [weak self, weak controller] coordinator in
            guard let self, let controller, self.fullscreenLifecycle.entryID == entryID,
                  self.fullscreenController === controller, let coordinator,
                  coordinator.viewController(forKey: .to) === controller else { return }
            coordinator.animate(alongsideTransition: { [weak self, weak controller] context in
                guard let self, let controller, self.fullscreenLifecycle.entryID == entryID,
                      self.fullscreenController === controller, context.viewController(forKey: .to) === controller else { return }
                self.installNativeFullscreenSurface(in: controller.view)
                self.view.layoutIfNeeded()
            }, completion: { [weak self, weak controller] context in
                guard context.isCancelled, let self, let controller, self.fullscreenLifecycle.entryID == entryID,
                      self.fullscreenController === controller else { return }
                self.finishNativeFullscreen(controller)
            })
        }
        controller.layoutChanged = { [weak self] in self?.updateFullscreenSurfaceGeometry(); self?.capturePhysicalSafeArea() }
        controller.geometryTransitionChanged = { [weak self, weak controller] in
            guard let self, let controller, self.fullscreenController === controller else { return }
            if controller.geometryTransitioning { self.videoSurface.releaseAllTouches() }
            self.videoSurface.isUserInteractionEnabled = self.running && self.displayedVideo && !self.fullscreenLifecycle.stopPending
                && !controller.geometryTransitioning && !self.fullscreenLifecycle.isTransitioning
            self.updateFullscreenSurfaceGeometry()
            if !controller.geometryTransitioning { self.scheduleSettledPhysicalSafeAreaCapture() }
        }
        controller.systemDismissalWillBegin = { [weak self, weak controller] _ in
            guard let self, let controller, self.fullscreenController === controller,
                  !self.fullscreenLifecycle.isTransitioning else { return }
            self.dismissNativeFullscreen(controller, animated: true, systemInitiated: true)
        }
        present(controller, animated: true) { [weak self, weak controller] in
            guard let self, let controller, self.fullscreenController === controller, self.fullscreenLifecycle.entryID == entryID else { return }
            controller.entryWillAppear = nil
            if self.videoSurface.superview !== container { self.installNativeFullscreenSurface(in: container) }
            _ = self.fullscreenLifecycle.finishEntry(entryID)
            if self.fullscreenLifecycle.stopPending || !self.running || !self.displayedVideo {
                self.hideFullscreen()
            } else {
                self.videoSurface.isUserInteractionEnabled = !controller.geometryTransitioning
                self.updateFullscreenSurfaceGeometry()
                self.scheduleSettledPhysicalSafeAreaCapture()
            }
        }
    }

    private func installNativeFullscreenSurface(in container: UIView) {
        NSLayoutConstraint.deactivate(inlineVideoConstraints)
        NSLayoutConstraint.deactivate(fullscreenConstraints)
        fullscreenConstraints = []
        fullscreenSurfaceConstraints = []
        videoSurface.setPreviewInteractionViewport(nil)

        videoSurface.transform = .identity
        videoSurface.removeFromSuperview()
        container.addSubview(videoSurface)
        log("Fullscreen v252: native container radius=\(container.layer.cornerRadius) shared surface radius=\(videoSurface.layer.cornerRadius); home clip not inherited")
        videoSurface.translatesAutoresizingMaskIntoConstraints = false
        fullscreenSurfaceConstraints = [videoSurface.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            videoSurface.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            videoSurface.topAnchor.constraint(equalTo: container.topAnchor),
            videoSurface.bottomAnchor.constraint(equalTo: container.bottomAnchor)]
        fullscreenConstraints = fullscreenSurfaceConstraints
        NSLayoutConstraint.activate(fullscreenConstraints)
        updateFullscreenSurfaceGeometry()
        if !sessionHasVehicleButton {
            fullscreenExitButton?.removeFromSuperview()
            addFullscreenExitButton(to: container)
        }
        container.layoutIfNeeded()
    }

    private func dismissNativeFullscreen(_ controller: NativeVideoFullscreenController, animated: Bool, systemInitiated: Bool = false) {
        guard let exitID = fullscreenLifecycle.beginExit() else { return }
        updateFullscreenSurfaceGeometry()

        videoSurface.releaseAllTouches()
        videoSurface.isUserInteractionEnabled = false
        view.layoutIfNeeded()
        controller.systemDismissalDidSettle = { [weak self, weak controller] cancelled in
            guard let self, let controller, self.fullscreenController === controller, self.fullscreenLifecycle.exitID == exitID else { return }
            if cancelled {
                self.cancelNativeDismissal(controller, exitID: exitID)
            } else {
                self.finishNativeFullscreen(controller)
            }
        }
        if let returnMask = fullscreenReturnMask {
            rootFullscreenMask = returnMask
            setNeedsUpdateOfSupportedInterfaceOrientations()
            navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        if !systemInitiated {
            controller.dismiss(animated: animated) { [weak self, weak controller] in
                guard let self, let controller, self.fullscreenLifecycle.exitID == exitID,
                      self.fullscreenController === controller else { return }
                guard controller.presentingViewController == nil,
                      controller.viewIfLoaded?.window == nil else { return }
                self.finishNativeFullscreen(controller)
            }
        }
        guard animated, let coordinator = controller.transitionCoordinator,
              coordinator.viewController(forKey: .from) === controller else { return }
        coordinator.animate(alongsideTransition: { [weak self, weak controller] context in
            guard let self, let controller, self.fullscreenController === controller, self.fullscreenLifecycle.exitID == exitID,
                  context.viewController(forKey: .from) === controller,
                  self.running, self.displayedVideo, !self.fullscreenLifecycle.stopPending else { return }
            NSLayoutConstraint.deactivate(self.fullscreenConstraints)
            self.fullscreenConstraints = []
            self.fullscreenSurfaceConstraints = []
            self.restoreInlineVideoSurface()
            self.view.layoutIfNeeded()
        }, completion: { [weak self, weak controller] context in
            guard context.isCancelled, let self, let controller else { return }
            self.cancelNativeDismissal(controller, exitID: exitID)
        })
    }

    private func cancelNativeDismissal(_ controller: NativeVideoFullscreenController, exitID: UUID) {
        guard fullscreenLifecycle.exitID == exitID, fullscreenController === controller else { return }
        controller.systemDismissalDidSettle = nil
        rootFullscreenMask = nil
        if videoSurface.superview !== controller.view { installNativeFullscreenSurface(in: controller.view) }
        _ = fullscreenLifecycle.cancelExit(exitID)
        updateFullscreenSurfaceGeometry()
        videoSurface.isUserInteractionEnabled = running && displayedVideo && !fullscreenLifecycle.stopPending && !controller.geometryTransitioning
        if fullscreenLifecycle.stopPending || !running || !displayedVideo {
            DispatchQueue.main.async { [weak self, weak controller] in
                guard let self, let controller, self.fullscreenController === controller else { return }
                self.hideFullscreen()
            }
        }
    }

    private func finishNativeFullscreen(_ controller: NativeVideoFullscreenController) {
        guard fullscreenController === controller else { return }

        controller.entryWillAppear = nil
        controller.systemDismissalWillBegin = nil
        controller.systemDismissalDidSettle = nil
        controller.geometryTransitionChanged = nil
        controller.layoutChanged = nil
        fullscreenFadeTimer?.invalidate()
        fullscreenFadeTimer = nil
        fullscreenExitButton = nil
        NSLayoutConstraint.deactivate(fullscreenConstraints)
        fullscreenConstraints = []
        fullscreenSurfaceConstraints = []
        if videoSurface.superview !== inlineVideoContainer { restoreInlineVideoSurface() }
        fullscreenContainer = nil
        fullscreenController = nil
        fullscreenLifecycle.resetNative()
        restoreRootFullscreenOrientation()
        videoSurface.isUserInteractionEnabled = true
        setNeedsUpdateOfSupportedInterfaceOrientations()
        navigationController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
        UIView.performWithoutAnimation { reconcileHomeRootLayout() }
        updateVideoAspect()
        refreshInlineInteraction()
        connectionControlLayer?.setLayoutReconciliationSuspended(false)
        pictureInPicture.sourceMayBeReady()
    }

    private func addFullscreenExitButton(to container: UIView) {
        // A cancelled native dismissal can reinstall the exit button.
        fullscreenFadeTimer?.invalidate()
        fullscreenFadeTimer = nil
        let exit = UIButton(type: .system)
        let icon = UIImage(systemName: "arrow.down.right.and.arrow.up.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        exit.setImage(icon, for: .normal)
        exit.tintColor = .white
        exit.backgroundColor = .clear
        exit.layer.cornerRadius = 22
        exit.layer.borderWidth = 1
        exit.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        exit.layer.shadowColor = UIColor.black.cgColor
        exit.layer.shadowOpacity = 0.8
        exit.layer.shadowRadius = 2
        exit.layer.shadowOffset = .zero
        exit.accessibilityLabel = CWL("退出全屏")
        exit.addAction(UIAction { [weak self] _ in self?.exitFullscreen(animated: true) }, for: .touchUpInside)
        exit.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(exit)
        fullscreenExitButton = exit

        let constraints = [
            exit.widthAnchor.constraint(equalToConstant: 44), exit.heightAnchor.constraint(equalToConstant: 44),
            exit.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 8),
            exit.leadingAnchor.constraint(equalTo: container.safeAreaLayoutGuide.leadingAnchor, constant: 8)]
        NSLayoutConstraint.activate(constraints)
        fullscreenConstraints += constraints
        refreshFullscreenExitButton()
    }
    private func refreshFullscreenExitButton() {
        guard let exit = fullscreenExitButton else { return }
        if exit.alpha < 1 {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                exit.alpha = 1
            }
        }
        if let fullscreenFadeTimer {
            fullscreenFadeTimer.fireDate = Date(timeIntervalSinceNow: 5)
            return
        }
        let timer = Timer(timeInterval: 5, repeats: false) { [weak self, weak exit] timer in
            guard let self, self.fullscreenFadeTimer === timer else { return }
            self.fullscreenFadeTimer = nil
            guard let exit, self.fullscreenExitButton === exit else { return }
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                exit.alpha = 0.3
            }
        }
        fullscreenFadeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func hideFullscreen() { exitFullscreen(animated: false) }

    private func exitFullscreen(animated: Bool) {
        guard let container = fullscreenContainer else { return }

        if fullscreenLifecycle.deferStopIfTransitioning() {
            return
        }
        if let controller = fullscreenController {
            dismissNativeFullscreen(controller, animated: animated)
            return
        }

        videoSurface.releaseAllTouches()
        rootFullscreenMask = nil
        fullscreenLifecycle.resetGeometry()
        videoSurface.isUserInteractionEnabled = true
        fullscreenFadeTimer?.invalidate()
        fullscreenFadeTimer = nil
        fullscreenExitButton = nil
        UIView.performWithoutAnimation {
            NSLayoutConstraint.deactivate(fullscreenConstraints)
            fullscreenConstraints = []
            fullscreenSurfaceConstraints = []
            videoSurface.removeFromSuperview()
            container.removeFromSuperview()
            fullscreenContainer = nil
            restoreInlineVideoSurface()
            navigationController?.setNavigationBarHidden(true, animated: false)
            setNeedsUpdateOfSupportedInterfaceOrientations()
            setNeedsStatusBarAppearanceUpdate()
            setNeedsUpdateOfHomeIndicatorAutoHidden()
            reconcileHomeRootLayout()
        }
        restoreRootFullscreenOrientation()
        refreshInlineInteraction()
        connectionControlLayer?.setLayoutReconciliationSuspended(false)
        pictureInPicture.sourceMayBeReady()
    }

    private func restoreInlineVideoSurface() {


        videoSurface.releaseAllTouches()
        NSLayoutConstraint.deactivate(inlineVideoConstraints)
        inlineCropCenterX = nil; inlineCropCenterY = nil
        videoSurface.transform = .identity
        if videoSurface.superview !== inlineVideoContainer { inlineVideoContainer.addSubview(videoSurface) }
        appliedInlineOperation = eligibleInlineOperation
        if let operation = appliedInlineOperation {
            // R518 full-raster crop. UIKit inverse-converts touches through the
            // same surface transform; no secondary HID coordinate transform.
            let placement = operation.previewPlacement(rotated: inlinePreviewRotated)
            let offset = placement.centerOffset(cardSize: inlineVideoContainer.bounds.size)
            let cx = videoSurface.centerXAnchor.constraint(equalTo: inlineVideoContainer.centerXAnchor, constant: offset.x)
            let cy = videoSurface.centerYAnchor.constraint(equalTo: inlineVideoContainer.centerYAnchor, constant: offset.y)
            inlineCropCenterX = cx; inlineCropCenterY = cy
            inlineVideoConstraints = [cx, cy,
                videoSurface.widthAnchor.constraint(equalTo: inlinePreviewRotated ? inlineVideoContainer.heightAnchor : inlineVideoContainer.widthAnchor, multiplier: placement.widthMultiplier),
                videoSurface.heightAnchor.constraint(equalTo: inlinePreviewRotated ? inlineVideoContainer.widthAnchor : inlineVideoContainer.heightAnchor, multiplier: placement.heightMultiplier)]
            if inlinePreviewRotated { videoSurface.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        } else if inlinePreviewRotated {
            // R518 quarter turn of the same surface; UIKit inverse-converts touch coordinates.
            inlineVideoConstraints = [
                videoSurface.centerXAnchor.constraint(equalTo: inlineVideoContainer.centerXAnchor),
                videoSurface.centerYAnchor.constraint(equalTo: inlineVideoContainer.centerYAnchor),
                videoSurface.widthAnchor.constraint(equalTo: inlineVideoContainer.heightAnchor),
                videoSurface.heightAnchor.constraint(equalTo: inlineVideoContainer.widthAnchor)
            ]
            videoSurface.transform = CGAffineTransform(rotationAngle: .pi / 2)
        } else {
            inlineVideoConstraints = [
                videoSurface.leadingAnchor.constraint(equalTo: inlineVideoContainer.leadingAnchor),
                videoSurface.trailingAnchor.constraint(equalTo: inlineVideoContainer.trailingAnchor),
                videoSurface.topAnchor.constraint(equalTo: inlineVideoContainer.topAnchor),
                videoSurface.bottomAnchor.constraint(equalTo: inlineVideoContainer.bottomAnchor)
            ]
        }
        NSLayoutConstraint.activate(inlineVideoConstraints)
        layoutPersistentVideoCard()
    }

    @objc private func networkNameChanged() {
        passwordLoadedForSSID = nil
        passwordField.text = ""; openNetworkSwitch.isOn = false; passwordStatus.text = ""
        // No table rebuild while the user is typing an SSID or composing Chinese text.
        refreshNetworkSummary()
    }
    @objc private func loadWiFiPassword() {
        let ssid = ssidField.text ?? ""
        // Merely revisiting the name field must not overwrite an edited password with Keychain.
        guard passwordLoadedForSSID != ssid else { return }
        passwordLoadedForSSID = ssid
        do {
            if let saved = try WiFiCredentials.password(for: ssid) {
                passwordField.text = saved; openNetworkSwitch.isOn = saved.isEmpty
                passwordStatus.text = WiFiCredentials.isTemporary(for: ssid)
                    ? WiFiCredentials.temporaryNotice : CWL("已读取保存的 Wi-Fi 配置")
            }
        } catch {
            if (error as NSError).domain == NSOSStatusErrorDomain,
               (error as NSError).code == Int(errSecMissingEntitlement) {
                passwordStatus.text = CWL("当前签名无法读取钥匙串（-34018）。请手动输入 Wi-Fi 密码，密码仅在本次 App 运行期间保留。")
            } else { passwordStatus.text = CWL("无法读取已保存的密码，请重新输入。") }
        }
    }
    private func refreshNetworkSummary() {
        let name = ssidField.text ?? ""
        connectionHelp.isHidden = false
        if needsNetworkDetails, !name.isEmpty {
            networkSummary.text = CWL("CarPlay Wi-Fi 预设：{1}", [String(describing: name)])
        } else if needsNetworkDetails {
            networkSummary.text = CWL("请在设置中添加或选择 Wi-Fi 预设。")
        } else {
            networkSummary.text = CWL("让两台设备连接同一个 Wi-Fi。")
        }
    }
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
        guard !wifiAddSavePending, !wifiJoinPending, canDetectWiFiName, !running, !waitingForNetwork, !fetchingNetwork, needsNetworkDetails,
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
                guard !self.running, !self.ssidField.isFirstResponder, !self.passwordField.isFirstResponder,
                      self.ssidField.text == previousSSID, self.activeWiFiForm == form, !self.waitingForNetwork, !self.wifiAddSavePending, !self.wifiJoinPending else { return }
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
    private func requestConfiguredWiFiJoin(completion: @escaping (String, Bool) -> Void) {
        guard !running, !waitingForNetwork, !wifiJoinPending, !wifiAddSavePending,
              UIApplication.shared.applicationState == .active else { return }
        let ssid = ssidField.text ?? ""
        let password = passwordField.text ?? ""
        let open = openNetworkSwitch.isOn
        guard !ssid.isEmpty, ssid.utf8.count <= 32,
              open || (8...63).contains(password.utf8.count) else {
            passwordStatus.text = CWL("请填写有效的 Wi-Fi 名称和密码。")
            reloadVisibleSettings(); return
        }
        #if targetEnvironment(macCatalyst)
        completion(ssid, false)
        #else
        let configuration = open ? NEHotspotConfiguration(ssid: ssid) :
            NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        configuration.joinOnce = true
        wifiJoinPending = true
        NEHotspotConfigurationManager.shared.apply(configuration) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.wifiJoinPending = false
                guard !self.running, !self.waitingForNetwork, self.ssidField.text == ssid else { return }
                let failure = error as NSError?
                let accepted = failure == nil || (failure?.domain == NEHotspotConfigurationErrorDomain &&
                    failure?.code == NEHotspotConfigurationError.alreadyAssociated.rawValue)
                completion(ssid, accepted)
                self.reloadVisibleSettings()
            }
        }
        #endif
    }
    private func joinConfiguredWiFi() {
        guard let form = activeWiFiForm else { return }
        requestConfiguredWiFiJoin { [weak self] _, accepted in
            guard let self, self.activeWiFiForm == form else { return }
            self.passwordStatus.text = accepted
                ? CWL("系统已处理连接请求，请确认 Wi-Fi 后手动启动。")
                : CWL("无法加入 Wi-Fi，请在系统设置中手动连接。")
        }
    }
    private func confirmAutomotiveWiFiJoin() {
        guard connectionSettingsEditable, outputMode == .automotiveEasyConn, !wifiJoinPending else { return }
        let ssid = ssidField.text ?? ""
        guard !ssid.isEmpty, ssid.utf8.count <= 32,
              openNetworkSwitch.isOn || (8...63).contains((passwordField.text ?? "").utf8.count) else {
            updateInstrumentQRStatus("请先扫码或在 Wi-Fi 设置中填写车机热点名称及密码。")
            return
        }
        let confirmation = UIAlertController(title: "加入车机 Wi-Fi？", message: "\(ssid)\n系统会要求确认网络切换。加入成功仍需通过实际车机握手确认；不会自动启动 CarPlay。", preferredStyle: .alert)
        confirmation.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        confirmation.addAction(UIAlertAction(title: "请求加入", style: .default) { [weak self] _ in
            guard let self, self.outputMode == .automotiveEasyConn, self.ssidField.text == ssid else { return }
            self.requestConfiguredWiFiJoin { [weak self] _, accepted in
                guard let self, self.outputMode == .automotiveEasyConn else { return }
                self.updateInstrumentQRStatus(accepted ? "系统已接受 Wi-Fi 请求，请确认已加入对应车机热点后启动。" : "系统未接受 Wi-Fi 请求；请检查签名权限或在系统设置中手动加入。")
            }
        })
        (settingsNavigation?.topViewController ?? self).present(confirmation, animated: true)
    }
    private func deleteWiFiPreset(_ ssid: String, completion: ((Bool) -> Void)? = nil) {
        guard !ssid.isEmpty, !running, !waitingForNetwork, !wifiJoinPending, !wifiAddSavePending else { completion?(false); return }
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
    private func saveSettings(_ config: ReceiverConfiguration) -> Bool {
        let saveWiFi = needsNetworkDetails
        do { if saveWiFi { try WiFiCredentials.save(config.password, for: config.ssid) } }
        catch { statusLabel.text = CWL("无法安全保存 Wi-Fi 密码，请重试。"); return false }
        if saveWiFi {
            passwordStatus.text = WiFiCredentials.savedMessage(for: config.ssid)
            UserDefaults.standard.set(config.ssid, forKey: "wifiSSID")
            UserDefaults.standard.set(Int(config.wifiChannel), forKey: "wifiChannel")
            WiFiPresetStore.upsert(ssid: config.ssid, channel: config.wifiChannel, isOpen: openNetworkSwitch.isOn)
            refreshWiFiPresetMenu()
        }
        saveDisplaySettings()
        UserDefaults.standard.set(videoOutputSwitch.isOn, forKey: "videoOutputEnabled")
        saveHeadUnitOutput()
        if config.videoOutputPort != nil { saveBrowserPorts() }
        if modeControl.selectedSegmentIndex != 2 { UserDefaults.standard.set(config.name, forKey: "receiverName") }
        return true
    }
    @objc private func testSameDeviceTransport() {
        guard connectionSettingsEditable else {
            statusLabel.text = CWL("请先停止 CarPlay，再测试本机传输。")
            saveTransportProbeResult("blocked: connection or identity editing in progress")
            return
        }
        transportProbeButton.isEnabled = false
        transportProbe.stop()
        do {
            let identifier = "DerPlay-Transport-Probe-\(UUID().uuidString)"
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
                log(CWL("MFi 身份验证通过并已保存到本机 Keychain"))
                saveIdentityImportResult(CWL("success: MFi 身份已验证并保存到 Keychain"))
            } else if let keychainIdentity = try? AccessoryIdentityStore.load() {
                identity = keychainIdentity
                log(CWL("已从 Keychain 载入 MFi 身份，ECDSA 自检通过"))
            } else {
                identity = try AccessoryIdentityStore.loadFromBundle()
                log(CWL("已从内置资源载入 MFi 身份，ECDSA 自检通过"))
            }
            startButton.isEnabled = projectionAvailable
            statusLabel.text = projectionAvailable ? CWL("可以开始连接") : projectionUnavailableMessage
        } catch {
            identity = nil
            statusLabel.text = !projectionAvailable ? projectionUnavailableMessage : requiresProjectionIdentity ? CWL("需要导入 MFi 证书") : CWL("可以开始连接")
            startButton.isEnabled = projectionAvailable && !derPlayIdentityImporting
            if (projectionAvailable && requiresProjectionIdentity) || importing {
                log(CWL("请通过 Documents/IdentityImport 导入 certificate.p7b、leaf.cer 和 private.x963。错误：{1}", [String(describing: error.localizedDescription)]))
            }
            if importing { saveIdentityImportResult("failure: \(error.localizedDescription)") }
        }
    }
    private func saveIdentityImportResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let value = "\(ISO8601DateFormatter().string(from: Date()))\n\(result)\n"
        do {
            try value.write(to: documents.appendingPathComponent("identity-import-result.txt"), atomically: true, encoding: .utf8)
        } catch {
            log(CWL("无法保存身份导入结果：{1}", [String(describing: error.localizedDescription)]))
        }
    }
    private func instrumentPhoneInfo() -> TailingPhoneInfo {
        let screen = view.window?.screen ?? UIScreen.main
        let rotation: Int
        switch view.window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: rotation = 1
        case .portraitUpsideDown: rotation = 2
        case .landscapeRight: rotation = 3
        default: rotation = 0
        }
        return TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
            versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
            model: UIDevice.current.model, systemVersion: UIDevice.current.systemVersion,
            width: Int(screen.bounds.width * screen.scale), height: Int(screen.bounds.height * screen.scale), rotation: rotation)
    }

    // Reuse the existing independent test-pattern output; no second receiver or HID stack.
    // Like OpenCfMoto's independent connection flow, it does not require MFi or a CarPlay session.
    @objc private func toggleVogeTestPattern() {
        if vogeTestSessionID != nil { stopVogeTestPattern(); return }
        let automotive = outputMode == .automotiveEasyConn
        guard automotive || outputMode == .voge250RR else { return }
        guard modeControl.selectedSegmentIndex == 1, !running, !waitingForNetwork else { return }
        if automotive { guard connectionSettingsEditable, !wifiJoinPending, !wifiAddSavePending, easyConnDiscoveryToken == nil else { return } }
        guard let address = automotive ? localCarPlayAddress : ReceiverConfiguration.wifiIPv4Address() else {
            updateMotorcycleStatus(automotive ? "请加入车机 Wi-Fi，或开启 iPhone 热点并让车机加入；如填写 IP，请确认同网段。" : CWL("请先加入车机 Wi-Fi，再发送测试图案。"))
            return
        }
        let addressOverride = (motorcycleAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if automotive, !addressOverride.isEmpty, (!ReceiverConfiguration.validCarLinkAddress(addressOverride) || addressOverride == address || !TailingDiscovery.isOnSameSubnet(localIP: address, peerIP: addressOverride)) {
            updateMotorcycleStatus("车机 IP 不在当前 Wi-Fi 网段，请核对地址或留空发现。"); return
        }
        let profile = automotive ? MotorcycleProfile.automotiveEasyConn.pxcProfile : MotorcycleProfile.voge250RR.pxcProfile
        if automotive { deviceAutoStart.invalidate() }
        let id = UUID()
        vogeTestSessionID = id
        automotiveTestActive = automotive
        if automotive { automotiveConnectionState = .connecting }
        vogeTestPatternButton.configuration?.title = CWL("停止测试图案")
        UIApplication.shared.isIdleTimerDisabled = true
        log("\(automotive ? "汽车亿连" : "无极 250RR") · 开始 PXC 测试图案 · Wi-Fi IP \(address)")
        vogeTestOutput.start(localAddress: address, targetAddress: addressOverride,
            phone: instrumentPhoneInfo(), profile: profile,
            onState: { [weak self] message in
                guard let self, self.vogeTestSessionID == id else { return }
                self.updateMotorcycleStatus(message)
            }, onLog: { [weak self] message in
                DispatchQueue.main.async {
                    guard let self, self.vogeTestSessionID == id else { return }
                    self.log(message)
                }
            }, requestKeyframe: {}, onGiveUp: { [weak self] in
                guard automotive else { return }
                DispatchQueue.main.async {
                    guard let self, self.vogeTestSessionID == id else { return }
                    self.stopVogeTestPattern()
                    self.updateMotorcycleStatus("车机测试连接未完成；请核对协议、Wi-Fi 和车机互联页面，详细原因见日志。")
                }
            }, testPattern: true, onAutomotiveState: { [weak self] state in
                guard automotive, let self, self.vogeTestSessionID == id else { return }
                self.automotiveConnectionState = state
            })
        if automotive { reloadVisibleSettings() }
    }

    private func stopVogeTestPattern() {
        guard vogeTestSessionID != nil else { return }
        let automotive = automotiveTestActive
        vogeTestSessionID = nil
        automotiveTestActive = false
        if automotive { automotiveConnectionState = .disconnected }
        vogeTestOutput.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        vogeTestPatternButton.configuration?.title = CWL("发送测试图案")
        updateMotorcycleStatus(CWL("已停止测试图案。"))
        log("\(automotive ? "汽车亿连" : "无极 250RR") · 已停止测试图案")
        if automotive {
            deviceAutoStart.invalidate()
            deviceAutoStart.suppressObservedAutomotive()
            updateVideoAspect(); refreshVideoOutputSummary(); reloadVisibleSettings()
        }
    }

    // R518 updateHomeDashboardColumnWidth: use viewport width rather than a short
    // status label or transient intrinsic size to size the full home column.
    private func updateHomeDashboardColumnWidth(viewportWidth: CGFloat? = nil) {
        guard let scroll = homeVideoScroll, let widthConstraint = homeDashboardWidthConstraint else { return }
        let viewportWidth = viewportWidth.map { max(0, $0 - view.safeAreaInsets.left - view.safeAreaInsets.right) } ?? scroll.bounds.width
        guard viewportWidth.isFinite, viewportWidth > 0 else { return }
        let targetWidth = min(max(0, viewportWidth - 32), 720)
        if abs(widthConstraint.constant - targetWidth) > 0.5 { widthConstraint.constant = targetWidth }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if !homeGeometryFrozen { view.setNeedsLayout() }
        if fullscreenController == nil { updateFullscreenSurfaceGeometry() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        physicalSafeArea.scheduleLocalCalibrationResumeIfNeeded()
        if fullscreenContainer == nil {
            guard !homeGeometryFrozen else { return }
            syncHomeContainerGeometry()
            if inlineGeometryTransitionID == nil { updateHomeDashboardColumnWidth(viewportWidth: homeContainer.bounds.width) }
            // The frame/insets were updated after the root's layout pass.
            homeContainer.layoutIfNeeded()
            layoutPersistentVideoCard()
            if inlineGeometryTransitionID == nil {
                scheduleHomePreviewRecheck()
                if derPlayShell.isAnimatingHomePreview {
                    connectionControlLayer?.reconcileHomeLayoutAnimation()
                } else {
                    connectionControlLayer?.reconcileSettledLayout()
                }
            }
        }
        else { updateFullscreenSurfaceGeometry(); capturePhysicalSafeArea() }
    }

    @objc private func connectionPlaybackTapped() {
        guard connectionControlLayer?.acceptsPlaybackTap == true,
              presentedViewController == nil,
              settingsNavigation?.presentedViewController == nil else { return }
        guard pendingSettingsRefreshID == nil else { return }
        settingsNavigation?.view.endEditing(true)
        view.endEditing(true)
        DerPlayHaptics.lightImpact()
        if connectionRefreshCanCancel {
            stop(reason: "playback-toggle"); return
        }
        refreshRecoveryRequiresManualStart = false
        if running && !pendingConnectionSettings.isEmpty {
            refreshCarPlayWithPendingSettings()
            return
        }
        if !running && !waitingForNetwork && !pendingConnectionSettings.isEmpty {
            guard (wholeConnectionTarget == nil ? canStageConnectionSettings : canStageWholeConnection), !importingVehicleIcon else { return }
            if let error = pendingSettingsError() { alert(CWL("刷新 CarPlay"), error); return }
            guard applyPendingConnectionSettings() else { return }
        }
        toggleReceiver()
        reloadVisibleSettings()
    }

    @objc private func toggleReceiver() {
        guard pendingSettingsRefreshID == nil, !physicalSafeArea.isCalibrating, !derPlayIdentityImporting, derPlayIdentityPicker == nil else { return }
        if running || waitingForNetwork { stop(reason: "playback-toggle"); return }
        guard connectionRefreshRecovery?.phase != .settling, connectionRefreshRecovery?.phase != .restoring else { return }
        let refreshID = connectionRefreshRecovery?.id, refreshPhase = connectionRefreshRecovery?.phase
        defer {
            // Covers synchronous validation/start refusal, including later
            // retries through the existing network/calibration start paths.
            if let refreshID, connectionRefreshRecovery?.id == refreshID,
               connectionRefreshRecovery?.phase == refreshPhase,
               !running, !waitingForNetwork, !physicalSafeArea.isCalibrating {
                connectionRefreshStartupFailed()
            }
        }
        guard !wifiAddSavePending, !wifiJoinPending else { return }
        cancelNinebotAutoStartProbe()
        // Remote iPad projection uses its existing separate client path.
        guard projectionAvailable else {
            statusLabel.text = projectionUnavailableMessage
            return
        }
        guard !requiresProjectionIdentity || identity != nil else {
            revealSettings(certificate: true)
            return
        }
        stopVogeTestPattern()
        let startupAt = ProcessInfo.processInfo.systemUptime
        if modeControl.selectedSegmentIndex == 1 {
            log("本机 CarPlay 启动计时：开始")
        }
        if !projectionRestart.isAutomatic {
            networkStartupRecovery.resetManualStart()
            carLifeCurrentRequest = nil
            carLifeCorrectionAttempted = false
            carLifeSourceRecoveryAttempted = false
            easyConnCurrentRequest = nil
            easyConnCanvasPreflightPending = false
            nativeInputCorrectionAttempted = false
            nativeInputCorrectionLimitLogged = false
        }
        clearStartupHint()
        updateCheckTask?.cancel()
        view.endEditing(true)
        refreshNetworkAddresses()
        if outputMode == .carLinkDirect, modeControl.selectedSegmentIndex != 2 {
            let message: String?
            if !CarLinkDirect.isAvailable {
                message = CWL("当前构建未包含 CarLink 直连组件。")
            } else if ReceiverConfiguration.wifiIPv4Address() == nil {
                message = CWL("请先加入 CarLink 车机可访问的 Wi-Fi。")
            } else if carLinkAddress.isEmpty {
                message = CWL("未找到当前 Wi-Fi 的 IPv4 网关，请手动填写车机 IP。")
            } else if !ReceiverConfiguration.validCarLinkAddress(carLinkAddress) ||
                        ReceiverConfiguration.localIPv4Addresses().contains(carLinkAddress) {
                message = CWL("请输入 CarLink 车机的 IPv4 地址。")
            } else {
                message = nil
            }
            if let message {
                statusLabel.text = message
                updateCarLinkStatus(message)
                revealSettings(output: true)
                return
            }
        }
        let channel = UInt8(channelField.text ?? "") ?? 36
        guard (1...196).contains(channel) else {
            revealSettings(wifi: true); statusLabel.text = CWL("兼容信道请输入 1–196，或留空使用默认值 36。"); return
        }
        let outputPort: UInt16?
        let httpsPort: UInt16?
        if outputMode == .browser && videoOutputSwitch.isOn {
            if let error = browserPortError {
                statusLabel.text = error
                revealSettings(output: true)
                return
            }
            outputPort = browserPort
            httpsPort = secureBrowserPort
        } else {
            outputPort = nil
            httpsPort = nil
        }
        let requiresWiFiCredentials = needsNetworkDetails
        guard !requiresWiFiCredentials || openNetworkSwitch.isOn || !(passwordField.text ?? "").isEmpty else {
            stopVehicleProjection()
            statusLabel.text = CWL("请输入 Wi-Fi 密码；开放网络请选择“无密码”。")
            revealSettings(wifi: true); return
        }
        let password = !requiresWiFiCredentials || openNetworkSwitch.isOn ? "" : (passwordField.text ?? "")
        if modeControl.selectedSegmentIndex == 2 {
            guard let identity, let target = remoteTarget else {
                statusLabel.text = CWL("请先选择 iPad 接收端，并确保两台设备位于同一 Wi-Fi。"); return
            }
            let config = ReceiverConfiguration(name: target.name, address: target.address,
                ssid: ssidField.text ?? "", password: password, port: target.port,
                wifiChannel: channel, audioEnabled: carPlayAudioChannelEnabled, videoOutputPort: nil, deviceID: target.deviceID)
            do { try config.validate(requiresLocalAddress: false) } catch {
                revealSettings(connection: true); statusLabel.text = error.localizedDescription; return
            }
            guard saveSettings(config) else { return }
            keepAlive.start()
            view.endEditing(true); running = true; modeControl.isEnabled = false; setEditing(false)
            antBMS.recordingVehicleName = outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
            antBMS.setReceiving(true)
            receiverPicker.isEnabled = false; receiverBrowser.stop()
            UIApplication.shared.isIdleTimerDisabled = true
            setPlaybackActionTitle(CWL("停止 iPad 连接"))
            log(CWL("正在请求把本机 CarPlay 投送到 {1}（{2}:{3}）", [String(describing: target.name), String(describing: target.address), String(describing: target.port)]))
            activeAccessoryConfiguration = config
            sameDevice.start(configuration: config, identity: identity, expectsLocalControl: false)
            return
        }
        if modeControl.selectedSegmentIndex == 1 {
            guard let identity else { return }
            guard let address = localCarPlayAddress else {
                let waitingForVehicle = beginVehicleProjection()
                waitForLocalNetwork(waitingForVehicle: waitingForVehicle)
                return
            }
            if beginLocalCalibrationIfNeeded() { return }
            var config = ReceiverConfiguration(name: nameField.text ?? "DerPlay", address: address,
                ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: carPlayAudioChannelEnabled,
                videoOutputPort: outputPort, secureVideoOutputPort: httpsPort,
                deviceID: ReceiverConfiguration.persistentDeviceID())
            if !projectionRestart.isAutomatic {
                projectionRestart.resetManualProjection()
                reportedScreen = nil; primaryViewer = nil
                instrumentSourceRecovery = nil
            }
            configureDisplay(&config)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if #unavailable(iOS 17.0) { config.tracksLocalOpeningPicture = true }
            #endif
            do { try config.validate(requiresWiFiCredentials: requiresWiFiCredentials) } catch {
                stopVehicleProjection()
                log(CWL("无法启动本机 CarPlay：{1}", [String(describing: error.localizedDescription)]))
                revealSettings(connection: true); statusLabel.text = error.localizedDescription; return
            }
            localFullscreenGeometryActive = usesLocalPhoneAutoGeometry && config.viewArea.isFull
            localFullCanvasActive = localFullscreenGeometryActive && config.localProtocolSafeArea != nil
            lastFullscreenGeometryEvidence = nil
            liveDisplay = DisplayPlan(width: config.width, height: config.height, fps: config.maxFPS,
                                      codec: config.videoCodec, physicalWidthMM: config.widthPhysicalMM, rawFPS: config.rawFPS)
            updateVideoAspect()
            guard saveSettings(config) else { stopVehicleProjection(); return }
            captureSessionPreviewCrop(config)

            startupOperation = DerPlayGeometryAdapter.startupOperation(area: config.viewArea, override: config.protocolAreaOverride,
                width: config.width, height: config.height, localOnly: usesLocalPhysicalSafeArea && config.videoOutputPort == nil && config.secureVideoOutputPort == nil)
            videoSurface.setStartupOperation(startupOperation)
            sessionHasVehicleButton = ProjectionDisplayCompatibility.vehicleButtonSize(config.oemIconPNG) != nil
            // Activate while foregrounded, before the virtual CarPlay route is selected.
            // Waiting until willResignActive can fail to acquire an audio session on CarAudio.
            keepAlive.start()
            view.endEditing(true)
            running = true; modeControl.isEnabled = false; setEditing(false)
            startAE6MemoryMonitorIfNeeded()
            antBMS.recordingVehicleName = outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
            antBMS.setReceiving(true)
            setPlaybackActionTitle(CWL("停止 CarPlay"))
            statusLabel.text = CWL("正在启动本机 CarPlay…")
            updateProjectionActivity(projectionRestart.isAutomatic ? "reconnecting" : "connecting")
            refreshHandlebarBluetooth()
            UIApplication.shared.isIdleTimerDisabled = true
            let startupID = UUID()
            localStartupID = startupID
            easyConnCanvasPreflightPending = config.easyConnCanvasPreflightEnabled
            browserPreflightPending = config.browserAudio && config.videoOutputPort != nil
            if browserPreflightPending { statusLabel.text = CWL("等待浏览器连接…") }
            let initialBrowserViewer = primaryViewer
            let initialBrowserRetainedDeclaration = browserRetainedDeclaration
            var browserPreparedConfiguration: ReceiverConfiguration?
            if isLocalCarPlayOnly {
                receiver.onNativePCMFormat = { [weak self] value in
                    guard let self, self.running, self.localStartupID == startupID, self.isLocalCarPlayOnly else { return }
                    self.reportedLocalPCMFormat = value
                    self.log("Native mixer format: id=\(value.formatID), flags=\(value.formatFlags), common=\(value.commonFormat), bits=\(value.bitsPerChannel), interleaved=\(value.isInterleaved)")
                }
            } else { receiver.onNativePCMFormat = nil }
            receiver.onCarLifeH264Request = { [weak self] value in
                guard let self, self.running, self.localStartupID == startupID, self.outputMode == .carLife else { return }
                self.reportedH264 = value
            }
            receiver.onGenericH264Request = { [weak self] value in
                guard let self, self.running, self.localStartupID == startupID, self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true else { return }
                self.reportedH264 = value
            }
            carLifePreparedConfiguration = nil
            receiver.onCarLifePreparedConfiguration = { [weak self] prepared in
                guard let self, self.running, self.localStartupID == startupID, self.outputMode == .carLife else { return }
                self.carLifePreparedConfiguration = prepared
                self.liveDisplay = DisplayPlan(width: prepared.width, height: prepared.height, fps: prepared.maxFPS,
                    codec: prepared.videoCodec, physicalWidthMM: prepared.widthPhysicalMM, rawFPS: prepared.rawFPS)
                self.captureSessionPreviewCrop(prepared)
                self.startupOperation = DerPlayGeometryAdapter.startupOperation(area: prepared.viewArea, override: prepared.protocolAreaOverride,
                    width: prepared.width, height: prepared.height, localOnly: false)
                self.videoSurface.setStartupOperation(self.startupOperation)
                self.updateVideoAspect()
                self.log("CarLife authenticated preflight selected native \(prepared.width)x\(prepared.height)@\(prepared.maxFPS); actual SPS pending")
            }
            receiver.onEasyConnPreparedConfiguration = { [weak self] prepared, format in
                guard let self, self.running, self.localStartupID == startupID,
                      self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true else { return }
                self.easyConnCanvasPreflightPending = false
                // Even on timeout the selected raster is now committed on both sides.
                // Late REQ16 is only evidence for a future start, not a restart trigger.
                if let format { self.easyConnCurrentRequest = format }
                self.liveDisplay = DisplayPlan(width: prepared.width, height: prepared.height, fps: prepared.maxFPS,
                    codec: prepared.videoCodec, physicalWidthMM: prepared.widthPhysicalMM, rawFPS: prepared.rawFPS)
                self.captureSessionPreviewCrop(prepared)
                self.startupOperation = DerPlayGeometryAdapter.startupOperation(area: prepared.viewArea, override: prepared.protocolAreaOverride,
                    width: prepared.width, height: prepared.height, localOnly: false)
                self.videoSurface.setStartupOperation(self.startupOperation)
                self.updateVideoAspect()
                self.log("EasyConn acknowledged canvas preflight selected native \(prepared.width)x\(prepared.height)@\(prepared.maxFPS); no corrective first-start restart")
            }
            receiver.onCarLifeVideoNegotiation = { [weak self] requested, selected in
                guard let self, self.running, self.localStartupID == startupID, self.outputMode == .carLife else { return }
                let previous = self.carLifeCurrentRequest
                let accepted = self.acceptCarLifeRequest(requested)
                // A real raster change on an established automatic session can re-arm
                // the existing one-shot correction; repeated INIT on startup cannot.
                if accepted, self.followsCarScreen, self.sourceVideoReadyForAutomation,
                   let previous, previous.width != requested.width || previous.height != requested.height {
                    self.carLifeCorrectionAttempted = false
                }
                if accepted, Int64(requested.width) * Int64(selected.height) != Int64(requested.height) * Int64(selected.width) {
                    self.log("CarLife 画布比例不一致：车机请求与源画布不同；实际车机显示区域未知，不做拉伸或旋转转码。")
                }
                self.log("CarLife capability: peer request \(requested.width)x\(requested.height) fps=\(requested.fps > 0 ? String(requested.fps) : requested.fps == 0 ? "unrestricted" : "unknown"); queued response \(selected.width)x\(selected.height) @ \(selected.fps) FPS H.264; peer codec capabilities not reported by this negotiation")
                // The protocol report follows startup on some peers. Reuse the existing
                // normal restart only once per manual attempt, never guess orientation.
                guard accepted, !self.carLifeCorrectionAttempted, !self.isCallTransitionProtected,
                      self.modeControl.selectedSegmentIndex == 1,
                      UIApplication.shared.applicationState == .active,
                      let live = self.liveDisplay else { return }
                let wanted = self.planDisplay(for: self.targetScreen)
                guard wanted.width != live.width || wanted.height != live.height || (requested.fps > 0 && wanted.fps != live.fps) else { return }
                self.carLifeCorrectionAttempted = true
                self.restartCarPlay(reason: "CarLife 当前报告与源画布不一致（\(live.width)×\(live.height)@\(live.fps) → \(wanted.width)×\(wanted.height)@\(wanted.fps)）", preservingBackgroundAudio: self.keepAlive.isRunning)
            }
            receiver.onNativeInputRenegotiationNeeded = { [weak self] unavailable in
                guard let self, self.running, self.localStartupID == startupID,
                      self.modeControl.selectedSegmentIndex == 1,
                      self.outputMode == .carLife || self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true,
                      UIApplication.shared.applicationState == .active, !self.isCallTransitionProtected else { return }
                guard !self.nativeInputCorrectionAttempted else {
                    if !self.nativeInputCorrectionLimitLogged {
                        self.nativeInputCorrectionLimitLogged = true
                        self.log("CarPlay audio fallback declaration still differs after one correction; manual reconnect required; current declaration retained")
                    }
                    return
                }
                self.nativeInputCorrectionAttempted = true
                self.restartCarPlay(reason: "当前车机音频策略变为\(unavailable ? "系统回退" : "车载兼容")；安全重新协商原生音频声明（一次）",
                    preservingBackgroundAudio: self.keepAlive.isRunning)
            }
            receiver.onGenericEasyConnVideoNegotiation = { [weak self] format in
                guard let self, self.running, self.localStartupID == startupID, self.outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true else { return }
                // REQ16 reports peer preference; RLY17 and the live native source use
                // the committed selection. Zero FPS is unknown, never a new cap.
                guard let raster = EasyConnGenericCanvasMemory.captureRaster(requestedWidth: format.width, requestedHeight: format.height),
                      raster.width == format.width, raster.height == format.height else { return }
                self.easyConnCurrentRequest = format
                self.log("Generic EasyConn capability: REQ16 peer \(format.width)x\(format.height); peer FPS=\(format.fps > 0 ? String(format.fps) : "unknown"); H.264 transport, peer decoder capabilities unverified")
                // Current native canvas is committed together with RLY17; a late peer
                // preference cannot silently change it or force a global restart.
            }
            sourceVideoReadyForAutomation = false
            if outputMode == .automotiveEasyConn {
                automotiveConnectionState = .connecting
                receiver.onAutomotiveState = { [weak self] state in
                    guard let self, self.running, self.localStartupID == startupID, self.outputMode == .automotiveEasyConn else { return }
                    self.automotiveConnectionState = state
                }
            } else { receiver.onAutomotiveState = nil }
            receiver.onProjectionVideoReady = { [weak self] in
                guard let self, self.running, self.localStartupID == startupID else { return }
                self.sameDevice.didReceiveVideo()
                guard !self.sourceVideoReadyForAutomation else { return }
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - startupAt) * 1000)
                self.log("本机 CarPlay 启动计时：收到首个视频关键帧，累计 \(elapsed) ms")
                self.sourceVideoReadyForAutomation = true
                self.clearStartupHint()
                if !self.displayedVideo { self.statusLabel.text = CWL("已收到 CarPlay 视频，等待本机显示") }
                self.updateCallContinuity()
                self.networkStartupTask?.cancel()
                self.networkStartupTask = nil
                self.updateProjectionActivity("video")
                self.connectionRefreshSourceReady()
            }
            receiver.onListening = { [weak self] port in
                guard let self, self.running, self.localStartupID == startupID else { return }
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - startupAt) * 1000)
                self.log("本机 CarPlay 启动计时：控制监听就绪，累计 \(elapsed) ms")
                var live = browserPreparedConfiguration ?? self.carLifePreparedConfiguration ?? config; live.port = port
                self.controlBrowser.start()
                self.activeAccessoryConfiguration = live
                if self.browserPreflightPending {
                    self.browserPreflightPending = false
                    self.scheduleScreenAdaptation()
                }
                if self.sourceVideoReadyForAutomation {
                    if live.carLifeEnabled, !self.isCallTransitionProtected {
                        self.sameDevice.listenerReady(configuration: live, identity: identity)
                    }
                    self.checkAccessoryRecovery(reason: "CarPlay 控制监听已恢复")
                } else {
                    self.sameDevice.listenerReady(configuration: live, identity: identity)
                }
            }
            prepareExternalOutput(configuration: config)
            let requestNinebotNavigation: (() -> Void)? = retriesNinebotNavigation && ninebotVehicle?.garage.selected != nil
                ? { [weak self] in
                    guard let self, self.running, self.localStartupID == startupID,
                          self.retriesNinebotNavigation else { return }
                    self.ninebotVehicle?.retryNavigationForWiFiRecovery()
                } : nil
            let prepareBrowserConfiguration: ((ReceiverConfiguration) -> ReceiverConfiguration?)? = browserPreflightPending
                ? { [weak self] original in
                    guard let self, self.running, self.localStartupID == startupID, self.outputMode == .browser else { return nil }
                    var prepared = original
                    // Current main-queue report, not a cached capability from another run.
                    if self.reportedBrowserDisplay != nil {
                        let previousScreenKey = self.liveBrowserScreenKey
                        let retained = initialBrowserViewer != nil && self.primaryViewer == initialBrowserViewer &&
                            previousScreenKey != nil && self.reportedScreen?.key == previousScreenKey ? initialBrowserRetainedDeclaration : nil
                        self.configureDisplay(&prepared, retainingBrowserDeclaration: retained)
                        do { try prepared.validate(requiresWiFiCredentials: requiresWiFiCredentials) }
                        catch {
                            self.log("Browser initial capability configuration invalid; using committed fallback: \(error.localizedDescription)")
                            prepared = original
                            self.liveBrowserScreenKey = previousScreenKey
                        }
                    }
                    self.cancelScreenAdaptation()
                    browserPreparedConfiguration = prepared
                    self.liveDisplay = DisplayPlan(width: prepared.width, height: prepared.height, fps: prepared.maxFPS,
                        codec: prepared.videoCodec, physicalWidthMM: prepared.widthPhysicalMM, rawFPS: prepared.rawFPS)
                    self.captureSessionPreviewCrop(prepared)
                    self.startupOperation = DerPlayGeometryAdapter.startupOperation(area: prepared.viewArea, override: prepared.protocolAreaOverride,
                        width: prepared.width, height: prepared.height, localOnly: false)
                    self.videoSurface.setStartupOperation(self.startupOperation)
                    self.updateVideoAspect()
                    self.log("Browser initial preflight: \(self.reportedBrowserDisplay == nil ? "no current report; committed fallback" : "current report available"), native \(prepared.width)x\(prepared.height)@\(prepared.maxFPS)")
                    return prepared
                } : nil
            receiver.start(configuration: config, identity: identity, preferredViewer: primaryViewer,
                           requestNinebotNavigation: requestNinebotNavigation, prepareBrowserConfiguration: prepareBrowserConfiguration)
            beginVehicleProjection()
            watchStartupAddress(address)
            return
        }
        let addresses = ReceiverConfiguration.localIPv4Addresses()
        if !addresses.contains(ipField.text ?? "") { ipField.text = browserAddress ?? addresses.first }
        var config = ReceiverConfiguration(name: nameField.text ?? "DerPlay", address: ipField.text ?? "",
            ssid: ssidField.text ?? "", password: password, wifiChannel: channel, audioEnabled: carPlayAudioChannelEnabled,
            videoOutputPort: outputPort, secureVideoOutputPort: httpsPort,
            deviceID: ReceiverConfiguration.persistentDeviceID())
        configureDisplay(&config)
        do { try config.validate(requiresWiFiCredentials: needsNetworkDetails) } catch {
            statusLabel.text = error.localizedDescription
            log(CWL("无法启动：{1}", [String(describing: error.localizedDescription)]))
            revealSettings(wifi: config.ssid.isEmpty, connection: true)
            return
        }
        guard saveSettings(config) else { return }
        captureSessionPreviewCrop(config)
        sessionHasVehicleButton = ProjectionDisplayCompatibility.vehicleButtonSize(config.oemIconPNG) != nil
        keepAlive.start()
        view.endEditing(true)
        running = true; modeControl.isEnabled = false; setEditing(false)
        antBMS.recordingVehicleName = outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
        antBMS.setReceiving(true)
        setPlaybackActionTitle(CWL("停止接收"))
        UIApplication.shared.isIdleTimerDisabled = true; statusLabel.text = CWL("正在启动接收服务…")
        receiver.onListening = { [weak self] port in
            guard let self, self.running else { return }
            var live = config; live.port = port
            self.statusLabel.text = CWL("正在等待 iPhone 连接")
            if self.bluetoothSetupSwitch.isOn { self.bluetooth.start(configuration: live) }
        }
        prepareExternalOutput(configuration: config)
        receiver.start(configuration: config, identity: identity)
        beginVehicleProjection()
    }

    private func refreshDerPlayVehicleCard(pairedName: String? = nil, phase: String? = nil, published: Bool = false) {
        derPlayShell.updateVehicleCard(DerPlayVehiclePresentation.make(
            instrumentMode: outputMode.usesInstrumentWiFi && outputMode != .automotiveEasyConn, remoteMode: modeControl.selectedSegmentIndex == 2,
            profileName: importedVehicle?.displayName ?? headUnitOutput.selectedTitle,
            pairingEnabled: supportsNinebotVehicle,
            pairedName: published ? pairedName : ninebotVehicle?.garage.selected?.name,
            phase: published ? phase : ninebotVehicle?.phase.rawValue))
    }

    private func refreshNinebotVehicleAutoWake() {
        let suffix = ninebotVehicleProfileSuffix
        if let current = ninebotVehicle, current.profileSuffix != suffix {
            stopVehicleProjection()
            if current.isPairing { current.cancelPairing() }
            ninebotVehicleObservation = nil
            ninebotVehicle = nil
        }
        ninebotVehicleAutoWakeSwitch.isOn = UserDefaults.standard.object(forKey: ninebotVehicleProfileEnabledKey) as? Bool ?? true
        ninebotVehicleButton.configuration?.subtitle = ninebotVehicle?.garage.selected?.name
        ninebotVehicleButton.isHidden = !supportsNinebotVehicle
        ninebotCardInstructions?.text = supportsNinebotVehicle ? Self.ninebotVehicleInstructions : ninebotInstructions
        if supportsNinebotVehicle {
            if ninebotVehicle == nil { setUpNinebotVehicle() }
            ninebotVehicleStatus.isHidden = ninebotVehicle?.garage.selected == nil && ninebotVehicle?.isPairing != true
        } else {
            ninebotVehicleStatus.isHidden = true
            stopVehicleProjection()
            if ninebotVehicle?.isPairing == true { ninebotVehicle?.cancelPairing() }
            ninebotVehicleObservation = nil
            ninebotVehicle = nil
        }
        refreshNinebotQuickRePairButton()
        refreshDerPlayVehicleCard()
    }

    private func setUpNinebotVehicle() {
        let ninebotVehicle = NinebotVehicleConnection(profileSuffix: ninebotVehicleProfileSuffix)
        self.ninebotVehicle = ninebotVehicle
        ninebotVehicle.onLog = { [weak self] in self?.log($0) }
        ninebotVehicle.onNavigationConfirmed = { [weak self, weak ninebotVehicle] in
            guard let self, let ninebotVehicle, self.ninebotVehicle === ninebotVehicle,
                  self.running, self.retriesNinebotNavigation else { return }
            self.receiver.ninebotNavigationConfirmed()
        }
        ninebotVehicleObservation = ninebotVehicle.$status
            .combineLatest(ninebotVehicle.$garage, ninebotVehicle.$phase, ninebotVehicle.$readyForButtonPress)
            .sink { [weak self, weak ninebotVehicle] status, garage, phase, readyForButton in
                guard let self, let ninebotVehicle, self.ninebotVehicle === ninebotVehicle else { return }
                self.refreshDerPlayVehicleCard(pairedName: garage.selected?.name, phase: phase.rawValue, published: true)
                self.ninebotVehicleButton.configuration?.subtitle = garage.selected?.name
                self.ninebotVehicleStatus.isHidden = garage.selected == nil && self.ninebotVehicle?.isPairing != true
                self.ninebotVehicleStatus.text = status
                self.ninebotVehicleStatus.textColor = readyForButton ? .systemGreen : .secondaryLabel
                self.ninebotVehicleStatus.font = readyForButton
                    ? .preferredFont(forTextStyle: .headline)
                    : .preferredFont(forTextStyle: .footnote)
                self.refreshNinebotQuickRePairButton()
            }
    }

    @objc private func ninebotVehicleAutoWakeChanged() {
        UserDefaults.standard.set(ninebotVehicleAutoWakeSwitch.isOn, forKey: ninebotVehicleProfileEnabledKey)
        refreshNinebotVehicleAutoWake()
        reloadVisibleSettings()
    }

    @discardableResult
    private func beginVehicleProjection() -> Bool {
        guard supportsNinebotVehicle, let ninebotVehicle, ninebotVehicle.garage.selected != nil else { return false }
        if !requestedVehicleProjection {
            requestedVehicleProjection = true
            ninebotVehicle.startProjection()
        }
        return true
    }

    private func stopVehicleProjection() {
        guard requestedVehicleProjection else { return }
        requestedVehicleProjection = false
        ninebotVehicle?.stopProjection()
    }

    private var localCarPlayAddress: String? {
        if outputMode == .automotiveEasyConn { return ReceiverConfiguration.automotiveNetworkAddress(target: (motorcycleAddressField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
        return outputMode.usesInstrumentWiFi ? ReceiverConfiguration.wifiIPv4Address() : browserAddress
    }

    private func refreshNetworkAddresses() {
        refreshBrowserAddressLabels()
    }

    private func waitForLocalNetwork(waitingForVehicle: Bool) {
        updateProjectionActivity("connecting")
        waitingForNetwork = true
        modeControl.isEnabled = false
        setEditing(false)
        setPlaybackActionTitle(CWL("取消连接"))
        statusLabel.text = waitingForVehicle
            ? CWL("正在连接车辆。请在系统设置加入车机 Wi-Fi。")
            : CWL("正在等待 Wi-Fi 分配 IP 地址…")
        networkStartupTask?.cancel()
        networkStartupTask = Task { [weak self] in
            var policy = NetworkStartupRecovery.Wait()
            for _ in 0..<(waitingForVehicle ? 120 : 20) {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self else { return }
                let address = self.localCarPlayAddress
                if policy.observe(address: address, foreground: UIApplication.shared.applicationState == .active) {
                    self.waitingForNetwork = false
                    self.modeControl.isEnabled = true
                    self.setEditing(true)
                    self.projectionRestart.performAutomatic(self.networkStartupRecovery.hasRestarted) { self.toggleReceiver() }
                    if !self.running, !self.waitingForNetwork { self.endProjectionActivity() }
                    return
                }
            }
            guard let self else { return }
            guard !Task.isCancelled, self.waitingForNetwork else { return }
            self.stop(reason: "network-startup-timeout")
            self.statusLabel.text = CWL("未获得 Wi-Fi 地址。请连接正确的 Wi-Fi 后重试。")
        }
    }

    private func watchStartupAddress(_ initialAddress: String) {
        networkStartupTask?.cancel()
        networkStartupTask = Task { [weak self] in
            var policy = NetworkStartupRecovery.Watch(initialAddress: initialAddress)
            let started = ProcessInfo.processInfo.systemUptime
            var reportedWaiting = false
            for _ in 0..<90 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.running, !self.sourceVideoReadyForAutomation, !self.displayedVideo else { return }
                let address = self.localCarPlayAddress
                self.refreshNetworkAddresses()
                // Diagnostic only: no address, SSID or session identity in logs.
                if !reportedWaiting, ProcessInfo.processInfo.systemUptime - started >= 10 {
                    reportedWaiting = true
                    self.log("Startup observation: no source/preview after 10s; addressPresent=\(address != nil), addressChanged=\(address != initialAddress)")
                }
                guard self.networkStartupRecovery.shouldRestart(watch: &policy, address: address,
                    foreground: UIApplication.shared.applicationState == .active) else { continue }
                self.log(CWL("启动期间 Wi-Fi 已切换或恢复，使用当前地址重新连接 CarPlay"))
                self.stop(reason: "startup-address-changed", keepVehicleNavigation: true)
                self.projectionRestart.performAutomatic { self.toggleReceiver() }
                return
            }
        }
    }

    private func checkAccessoryRecovery(reason: String) {
        guard running, sourceVideoReadyForAutomation, activeAccessoryConfiguration != nil else { return }
        receiver.checkVideoAfterInterruption(reason: reason)
    }

    private func stop(reason: String, keepVehicleNavigation: Bool = false, preservingBackgroundAudio: Bool = false,
                      preservingProjectionActivity: Bool = false, allowInstrumentAutoRestart: Bool = false) {
        let refreshFailure = ["receiver-failure", "bluetooth-receiver-failure", "accessory-startup-failure", "network-startup-timeout", "instrument-recovery-expired", "connection-refresh-startup-timeout"].contains(reason)
        let continuingRefresh = ["settings-refresh", "automatic-restart", "startup-address-changed"].contains(reason)
        if !refreshFailure && !continuingRefresh { cancelConnectionRefreshRecovery() }
        log("CarPlay 全局停止：reason=\(reason)，mode=\(modeControl.selectedSegmentIndex)，sourceVideo=\(sourceVideoReadyForAutomation)，preview=\(displayedVideo)")
        backgroundContinuationRetry?.cancel(); backgroundContinuationRetry = nil
        cancelCallBackgroundTask()
        activeAccessoryConfiguration = nil
        physicalSafeArea.cancelCalibration()
        if !preservingProjectionActivity { endProjectionActivity() }
        handlebarBluetooth.stop()
        if !keepVehicleNavigation { stopVehicleProjection() }
        cancelNinebotAutoStartProbe()
        deviceAutoStart.invalidate()
        deviceAutoStart.suppressInstrument(allowInstrumentAutoRestart && connectionRefreshRecovery == nil ? nil : instrumentAutoStartEndpoint()?.key)
        if outputMode == .automotiveEasyConn && !allowInstrumentAutoRestart {
            deviceAutoStart.suppressObservedAutomotive()
        }
        if !keepVehicleNavigation {
            antBMS.setReceiving(false)
        }
        localStartupID = nil
        sourceVideoReadyForAutomation = false
        automotiveConnectionState = .disconnected
        receiver.onAutomotiveState = nil
        reportedH264 = nil
        reportedH265 = nil
        reportedLocalAAC = nil
        reportedLocalPCM = nil
        reportedLocalPCMFormat = nil
        receiver.onNativePCMFormat = nil
        reportedBrowserDisplay = nil
        reportedPCMTransport = nil
        reportedLocalAudioRate = nil
        reportedLocalAudioChannels = nil
        reportedLocalAudioMaxChannels = nil
        receiver.onCarLifeH264Request = nil
        receiver.onGenericH264Request = nil
        receiver.onCarLifeVideoNegotiation = nil
        receiver.onCarLifePreparedConfiguration = nil
        receiver.onEasyConnPreparedConfiguration = nil
        easyConnCanvasPreflightPending = false
        browserPreflightPending = false
        receiver.onNativeInputRenegotiationNeeded = nil
        carLifePreparedConfiguration = nil
        receiver.onGenericEasyConnVideoNegotiation = nil
        receiver.onProjectionVideoReady = nil
        networkStartupTask?.cancel()
        networkStartupTask = nil
        waitingForNetwork = false
        clearStartupHint()
        updateCarLifeStatus(CWL("等待启动 CarPlay。"))
        updateCarLinkStatus(CWL("等待启动 CarPlay。"))
        carLinkPairingAlert?.dismiss(animated: true)
        running = false
        if pendingRootFullscreenEntry != nil {
            pendingRootFullscreenEntry = nil
            rootFullscreenMask = nil
            if inlineGeometryTransitionID == nil {
                restoreRootFullscreenOrientation()
                connectionControlLayer?.setLayoutReconciliationSuspended(false)
            }
        }
        ae6MemoryTimer?.invalidate(); ae6MemoryTimer = nil

        startupOperation = nil
        sessionPreviewCrop = nil
        videoSurface.setStartupOperation(nil)


        localFullCanvasActive = false
        localFullscreenGeometryActive = false
        fullscreenGeometryHistory.endSession()
        lastFullscreenGeometryEvidence = nil
        sessionHasVehicleButton = false
        cancelScreenAdaptation()
        reportedScreen = nil; primaryViewer = nil; projectionRestart.clearPending()
        instrumentRecoveryDeferred = false
        pictureInPicture.stop { [weak self] in
            guard let self, !self.running else { return }
            if !preservingBackgroundAudio { self.keepAlive.stop() }
            self.hideFullscreen()
            self.videoSurface.reset()
            self.inlineVideoContainer.isHidden = true
            self.derPlayShell.setLivePreviewVisible(false)
            self.layoutPersistentVideoCard()
        }
        skippedLocalVideo = false
        pendingFullscreenAfterConnectionClose = false
        displayedVideo = false
        homeOutputPicture = nil
        receiver.onListening = nil; bluetooth.stop(); sameDevice.stop(); controlBrowser.stop(); receiver.stop()
        clearNativeHomeArtwork()
        receiverBrowser.stop()
        modeControl.isEnabled = true
        UIApplication.shared.isIdleTimerDisabled = false; setEditing(true)
        modeChanged()
        updateVideoAspect { [weak self] in
            self?.videoActions.isHidden = true
            self?.controlBar.isHidden = true
        }
        statusLabel.text = !projectionAvailable ? projectionUnavailableMessage : requiresProjectionIdentity && identity == nil ? CWL("需要导入 MFi 证书") : CWL("已停止")
        log(CWL("CarPlay 接收已停止"))
        if refreshFailure { connectionRefreshStartupFailed() }
        else if connectionRefreshCanCancel { setPlaybackActionTitle(CWL("取消连接")); refreshHomePlaybackMaterial() }
    }

    private func clearStartupHint() {
        startupHintTask?.cancel()
        startupHintTask = nil
        startupHintGeneration = UUID()
        startupHint.text = nil
        startupHint.isHidden = true
    }

    private func scheduleStartupHint() {
        guard modeControl.selectedSegmentIndex == 1, !sourceVideoReadyForAutomation, startupHintTask == nil else { return }
        let generation = startupHintGeneration
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.startupHintGeneration == generation, self.running,
                  !self.displayedVideo, !self.sourceVideoReadyForAutomation, self.modeControl.selectedSegmentIndex == 1 else { return }
            self.startupHint.text = CWL("连接较久时，可尝试在系统设置中关闭再打开 Wi-Fi。当前仍在继续连接。")
            self.startupHint.isHidden = false
        }
        startupHintTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
    }
    private func startAE6MemoryMonitorIfNeeded() {
        guard outputMode == .zeehoAE6 else { return }
        ae6MemoryTimer?.invalidate()
        ae6Pressure = AE6CachePressure()
        ae6MemoryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] timer in
            guard let self, self.running, self.outputMode == .zeehoAE6 else { timer.invalidate(); return }
            let footprint = ProjectionMemory.footprintMiB()
            if self.ae6Pressure.shouldTrim(footprintMiB: footprint, now: ProcessInfo.processInfo.systemUptime) {
                self.log("极核 AE6 Pro 物理内存持续偏高（\(footprint ?? 0) MiB），请求清理画布缓存")
                self.receiver.discardZeehoRenderCaches()
            }
        }
    }

    private func logInstrumentFootprint() {
        guard running, (isZeehoAutoStartOutput || outputMode == .automotiveEasyConn), let mib = ProjectionMemory.footprintMiB() else { return }
        log("\(outputMode.title) · 进程物理内存 \(mib) MiB · 前台=\(UIApplication.shared.applicationState == .active)")
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        guard running else { return }
        let state = UIApplication.shared.applicationState
        logInstrumentFootprint()
        if outputMode == .zeehoAE6 { ae6Pressure.recordTrim(at: ProcessInfo.processInfo.systemUptime) }
        if isZeehoAutoStartOutput { receiver.discardZeehoRenderCaches() }
        log("iOS 内存警告 · 投屏运行中 · 前台=\(state == .active)")
    }

    private var isZeehoAutoStartOutput: Bool {
        outputMode.zeehoProfile != nil && outputMode != .qjSaisai450
    }
    private var supportsInstrumentAutoStart: Bool { supportsInstrumentAutoStart(for: outputMode) }
    private func supportsInstrumentAutoStart(for mode: HeadUnitOutput) -> Bool {
        mode.cfmoto || (mode.zeehoProfile != nil && mode != .qjSaisai450) || mode == .tailing ||
            mode.ninebotMode != nil || mode == .shouqu || mode.motorcycleProfile?.autoStartPxcProfile != nil
    }
    private func instrumentAutoStartEndpoint() -> (local: String, targets: [String], key: String, phoneType: PxcAutoStartProbe.PhoneType, ninebot: NinebotOutput.Mode?, shouqu: Bool, easyConn: CfmotoProfile?)? {
        let ninebot = outputMode.ninebotMode
        let shouqu = outputMode == .shouqu
        let easyConn = outputMode.motorcycleProfile?.autoStartPxcProfile
        guard supportsInstrumentAutoStart,
              let local = ReceiverConfiguration.wifiIPv4Address() else { return nil }
        let field: UITextField
        switch outputMode {
        case .tailing: field = tailingAddressField
        case .ninebot, .ninebotSeven, .ninebot43: field = activeNinebotAddressField
        case .shouqu: field = motorcycleAddressField
        case _ where easyConn != nil: field = motorcycleAddressField
        default: field = outputMode.cfmoto ? cfmotoAddressField : activeZeehoAddressField
        }
        let typed = importedVehicle?.address ?? field.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targets: [String]
        if isZeehoAutoStartOutput && usesAutomaticZeehoAddress {
            targets = TailingDiscovery.autoStartCandidates(localIP: local)
        } else if let target = typed.isEmpty ? PxcConnection.gateway(for: local) : typed {
            targets = [target]
        } else {
            return nil
        }
        guard !targets.isEmpty else { return nil }
        if outputMode == .nwt150Pro2025,
           !targets.allSatisfy({ $0 != local && TailingDiscovery.isOnSameSubnet(localIP: local, peerIP: $0) }) { return nil }
        return (local, targets, "\(outputMode.rawValue):\(local):\(targets.joined(separator: ","))",
                outputMode.cfmoto ? .android : .iOS, ninebot, shouqu, easyConn)
    }
    @objc private func instrumentAutoStartChanged(_ sender: UISwitch) {
        let enabled = sender.isOn
        instrumentAutoStartSwitch.setOn(enabled, animated: false)
        connectionAutoStartSwitch.setOn(enabled, animated: false)
        UserDefaults.standard.set(enabled, forKey: "experimentalInstrumentAutoStart")
        cancelNinebotAutoStartProbe()
        deviceAutoStart.invalidate()
        deviceAutoStart.suppressInstrument(nil)
        ensureInstrumentAutoStartTimer()
    }
    private func cancelNinebotAutoStartProbe() {
        guard let probe = ninebotAutoStartProbe else { return }
        // Invalidate the ticket but leave its slot occupied until the worker
        // finishes. Closing the socket synchronously releases the UDP port.
        deviceAutoStart.invalidate()
        ninebotAutoStartProbe = nil
        probe.cancel()
    }
    private func ensureInstrumentAutoStartTimer() {
        guard receiver.hasProjectionSource,
              (instrumentAutoStartSwitch.isOn || automotiveAutoStartEnabled), UIApplication.shared.applicationState == .active else {
            cancelNinebotAutoStartProbe()
            instrumentAutoStartTimer?.invalidate(); instrumentAutoStartTimer = nil
            return
        }
        guard instrumentAutoStartTimer == nil else { return }
        instrumentAutoStartTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.probeInstrumentAutoStart()
        }
    }
    private func probeAutomotiveAutoStart() {
        guard connectionRefreshRecovery == nil, !refreshRecoveryRequiresManualStart, receiver.hasProjectionSource, automotiveAutoStartEnabled else { return }
        guard let local = ReceiverConfiguration.wifiIPv4Address() else {
            deviceAutoStart.automotiveDisconnected(); return
        }
        guard !deviceAutoStart.isProbing, !automotiveTestActive, UIApplication.shared.applicationState == .active else { return }
        // Observe the network while running too, so manual stop can suppress that exact car.
        guard let ticket = deviceAutoStart.begin() else { return }
        fetchAutomotiveNetwork { [weak self] network in
            guard let self else { return }
            guard self.deviceAutoStart.finish(ticket), self.connectionRefreshRecovery == nil, !self.refreshRecoveryRequiresManualStart, self.outputMode == .automotiveEasyConn,
                  self.automotiveAutoStartEnabled, let network,
                  UIApplication.shared.applicationState == .active, ReceiverConfiguration.wifiIPv4Address() == local else { return }
            self.deviceAutoStart.observeAutomotive(network)
            guard self.deviceAutoStart.allowsAutomotive(network),
                  self.connectionSettingsEditable, !self.wifiJoinPending, !self.wifiAddSavePending,
                  !self.physicalSafeArea.isCalibrating, self.derPlayIdentityPicker == nil,
                  self.modeControl.selectedSegmentIndex == 1, self.identity != nil, self.presentedViewController == nil,
                  !self.needsNetworkDetails || (self.ssidField.text == network.ssid && (self.openNetworkSwitch.isOn || !(self.passwordField.text ?? "").isEmpty)),
                  (1...196).contains(Int(self.channelField.text ?? "") ?? 36),
                  let record = AutomotiveEasyConnAdapter.SentProfiles.match(network), record.address != local,
                  TailingDiscovery.isOnSameSubnet(localIP: local, peerIP: record.address) else { return }
            // Start the real PXC lifecycle exactly once, rather than a speculative probe followed
            // by a second handshake. No protocol fallback on rejection; retry requires user action
            // or observing a different network. Wi-Fi association itself cannot wake a sleeping car.
            self.deviceAutoStart.suppressAutomotive(network)
            guard self.applyAutomotiveProfile(record) else { return }
            self.log("汽车亿连：已授权的车机 Wi-Fi 配置匹配，前台启动本机 CarPlay")
            self.toggleReceiver()
        }
    }
    private func probeInstrumentAutoStart() {
        guard connectionRefreshRecovery == nil, !refreshRecoveryRequiresManualStart, receiver.hasProjectionSource else { return }
        if outputMode == .automotiveEasyConn { probeAutomotiveAutoStart(); return }
        if !outputMode.cfmoto, ReceiverConfiguration.wifiIPv4Address() == nil {
            deviceAutoStart.suppressInstrument(nil)
        }
        guard instrumentAutoStartSwitch.isOn, !deviceAutoStart.isProbing, !running, !waitingForNetwork,
              modeControl.selectedSegmentIndex == 1, identity != nil,
              UIApplication.shared.applicationState == .active, presentedViewController == nil,
              let endpoint = instrumentAutoStartEndpoint(), deviceAutoStart.allowsInstrument(endpoint.key) else { return }
        // Validate all normal start requirements before sending an experimental discovery request.
        if needsNetworkDetails {
            guard !(ssidField.text ?? "").isEmpty, openNetworkSwitch.isOn || !(passwordField.text ?? "").isEmpty else { return }
        }
        guard (1...196).contains(Int(channelField.text ?? "") ?? 36) else { return }
        guard let ticket = deviceAutoStart.begin() else { return }
        // Ninebot endpoints have exactly one configured target. Do not probe
        // other addresses or infer a different instrument mode.
        let ninebotProbe = endpoint.ninebot.map { _ in NinebotOutput.DiscoveryProbe() }
        ninebotAutoStartProbe = ninebotProbe
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let verified = endpoint.targets.contains {
                if let mode = endpoint.ninebot, let ninebotProbe {
                    return NinebotOutput.verifyInstrument(localIP: endpoint.local, targetIP: $0, mode: mode, discovery: ninebotProbe)
                }
                if let profile = endpoint.easyConn {
                    let variant = profile.pxcVariant
                    let advertised = variant.skipsEasyConnDiscovery ? nil :
                        EasyConnDiscovery.find(expected: $0, timeout: 1.5, decodesVogeTXT: variant == .voge250RR)
                    return PxcAutoStartProbe.verify(localIP: endpoint.local, targetIP: $0,
                        port: advertised?.port ?? 10930, phoneType: variant == .zontes150D ? .iOS : .android,
                        package: profile.packageOverride ?? variant.packageName ?? advertised?.package)
                }
                let hello = endpoint.shouqu ? (try? ShouquProtocol.hello) : nil
                return PxcAutoStartProbe.verify(localIP: endpoint.local, targetIP: $0,
                                                phoneType: endpoint.phoneType, hello: hello)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.ninebotAutoStartProbe === ninebotProbe { self.ninebotAutoStartProbe = nil }
                let current = self.deviceAutoStart.finish(ticket)
                guard verified, current, self.connectionRefreshRecovery == nil, !self.refreshRecoveryRequiresManualStart,
                      self.instrumentAutoStartSwitch.isOn, !self.running, !self.waitingForNetwork,
                      self.modeControl.selectedSegmentIndex == 1,
                      UIApplication.shared.applicationState == .active, self.presentedViewController == nil,
                      self.instrumentAutoStartEndpoint()?.key == endpoint.key else { return }
                self.deviceAutoStart.suppressInstrument(endpoint.key)
                self.log("实验自动启动：已收到当前档位的车机探测应答，启动本机 CarPlay")
                self.toggleReceiver()
            }
        }
    }
    @objc private func modeChanged() {
        cancelNinebotAutoStartProbe()
        if wholeConnectionTarget == nil && (!pendingConnectionSettings.isEmpty || pendingSettingsRefreshID != nil) {
            modeControl.selectedSegmentIndex = 1
        }
        stopVogeTestPattern()
        ensureInstrumentAutoStartTimer()
        if UIDevice.current.userInterfaceIdiom == .phone { modeControl.selectedSegmentIndex = 1 }
        UserDefaults.standard.set(modeControl.selectedSegmentIndex, forKey: "connectionMode")
        UserDefaults.standard.set(bluetoothSetupSwitch.isOn, forKey: "derplay.profile.bluetoothSetup")
        let local = modeControl.selectedSegmentIndex == 1
        let remote = modeControl.selectedSegmentIndex == 2
        receiverBrowser.stop(); remoteTarget = nil
        receiverPicker.isHidden = !remote
        if remote {
            receiverPicker.menu = nil; receiverPicker.isEnabled = false
            receiverPicker.setTitle(CWL("正在搜索 iPad 接收端…"), for: .normal)
            receiverBrowser.start()
        }
        let title = remote ? CWL("连接到 iPad") : local ? CWL("本机 CarPlay") : CWL("CarPlay 接收屏")
        let headingText = NSMutableAttributedString(string: title)
        if local, let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            headingText.append(NSAttributedString(string: "（\(version)）", attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: UIColor.secondaryLabel
            ]))
        }
        heading.attributedText = headingText
        explanation.text = remote ? CWL("选择一台 iPad，把这台 iPhone 的 CarPlay 投送到它的屏幕。")
            : local ? CWL("无需外接盒子，直接在这台 iPhone 上启动并显示 CarPlay。") : CWL("接收另一台 iPhone 的导航、音乐和触控画面。")
        connectionHelp.text = remote
            ? CWL("让 iPhone 和 iPad 连接同一个 Wi-Fi。")
            : local ? CWL("先在系统设置连接 Wi-Fi，再在 DerPlay 的「Wi-Fi 网络」确认当前网络。")
            : CWL("先启动此接收屏，再从另一台 iPhone 发起连接。")
        refreshNetworkSummary()
        refreshVideoOutputSummary()
        startButton.isEnabled = projectionAvailable && !derPlayIdentityImporting
        setPlaybackActionTitle(!projectionAvailable ? projectionUnavailableMessage : remote ? CWL("连接到 iPad") : local ? CWL("启动本机 CarPlay") : CWL("启动 CarPlay 接收屏"))
        statusLabel.text = !projectionAvailable ? projectionUnavailableMessage : requiresProjectionIdentity && identity == nil ? CWL("需要导入 MFi 证书") : remote ? CWL("请选择接收端") : CWL("准备就绪")
        refreshCurrentNetwork(requestPermission: false)
        reloadVisibleSettings()
    }
    private func setEditing(_ value: Bool) {
        if !value { easyConnDiscoveryToken = nil }
        [nameField, ipField, ssidField, passwordField, channelField, videoOutputPortField, secureVideoOutputPortField].forEach { $0.isEnabled = value }
        openNetworkSwitch.isEnabled = value
        browserMapSwitch.isEnabled = value
        videoOutputSwitch.isEnabled = value && outputMode == .browser
        orientationControl.isEnabled = value
        carLifeDirectionControl.isEnabled = value
        resolutionControl.isEnabled = value
        aspectRatioControl.isEnabled = value
        frameRateControl.isEnabled = value
        easyConnFPSControl.isEnabled = value
        codecControl.isEnabled = value
        [sizeModeControl, performanceControl].forEach { $0.isEnabled = value }
        [autoRestartSwitch, showTouchesSwitch].forEach { $0.isEnabled = value }
        bluetoothSetupSwitch.isEnabled = value
        transportProbeButton.isEnabled = value
        headUnitOutput.isEnabled = value
        vogeTestPatternButton.isEnabled = value
        zeehoAddressField.isEnabled = value
        zeehoSEPlusAddressField.isEnabled = value
        qjZeehoAddressField.isEnabled = value
        zeehoSEPlusAutomaticSwitch.isEnabled = value
        zeeho62AutomaticSwitch.isEnabled = value
        zeehoSEPlusFrameRateControl.isEnabled = value
        zeehoSEPlusCanvasControl.isEnabled = value
        zeehoSEPlusVideoModeControl.isEnabled = value
        motorcycleAddressField.isEnabled = value
        eryaVideoPortField.isEnabled = value; eryaControlPortField.isEnabled = value
        zeehoAE4iFrameRateControl.isEnabled = value
        zeehoAE4iBitrateControl.isEnabled = value
        zeehoAE4iEncodeProfileControl.isEnabled = value
        cfmotoAddressField.isEnabled = value
        eylinkAddressField.isEnabled = value
        ninebotAddressField.isEnabled = value
        ninebot43AddressField.isEnabled = value
        refreshNinebotQuickRePairButton()
        tailingAddressField.isEnabled = value
        tailingSevenAddressField.isEnabled = value
        ninebotVehicleAutoWakeSwitch.isEnabled = value
        zxmotoAddressField.isEnabled = value
        zxmotoPortField.isEnabled = value
        carLifeAddressField.isEnabled = value
        carLinkHeadUnitAddressField.isEnabled = value
    }
    private func logScreenCaptureDiagnostics(_ event: String) {
        let screen = viewIfLoaded?.window?.windowScene?.screen ?? UIScreen.main
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map { "\($0.portType.rawValue)/\($0.portName)" }.joined(separator: ",")
        let sceneState = viewIfLoaded?.window?.windowScene?.activationState.rawValue.description ?? "-"
        log("[MirrorDiag] event=\(event) captured=\(screen.isCaptured) appState=\(UIApplication.shared.applicationState.rawValue) sceneState=\(sceneState) screen=\(Int(screen.bounds.width))x\(Int(screen.bounds.height)) audioCategory=\(session.category.rawValue) audioMode=\(session.mode.rawValue) audioOptions=\(session.categoryOptions.rawValue) otherAudio=\(session.isOtherAudioPlaying) route=[\(outputs)] displayLayer=\(videoSurface.hasDisplayLayer)")
    }

    @objc private func screenCaptureStateChanged(_ note: Notification) {
        let screen = note.object as? UIScreen
        logScreenCaptureDiagnostics("screenCapturedChanged objectCaptured=\(screen.map { String($0.isCaptured) } ?? "unknown")")
    }

    @objc private func willResignActive() {
        logScreenCaptureDiagnostics("willResignActive")
        updateFullscreenSurfaceGeometry()

        physicalSafeArea.cancelCalibration()
        guard running else { return }
        updateCallContinuity()
        // As in CarWithin, let iOS decide whether silent playback can activate.
        keepAlive.start()
        if pausesLocalPreviewWhenInactive {
            receiver.setLocalVideoEnabled(false)
            skippedLocalVideo = true
            pictureInPicture.stop { [weak self] in
                guard let self, self.running, self.skippedLocalVideo else { return }
                self.videoSurface.suspendForExternalOutput()
            }
            log("极核车机继续输出，手机预览已暂停")
            return
        }
        pictureInPicture.awaitAutomaticStart()
    }
    @objc private func becameActive() {
        logScreenCaptureDiagnostics("didBecomeActive")
        updateCallContinuity()
        refreshNetworkAddresses()
        refreshProjectionActivity()
        physicalSafeArea.scheduleLocalCalibrationResumeIfNeeded()
        runPendingProjectionCommand()
        startHomeBackdropObservation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.checkForUpdates(manual: false)
            self?.checkForVehiclePresetUpdates()
        }
        pictureInPicture.returnedToForeground()
        receiver.setLocalVideoEnabled(true)
        if running { UIApplication.shared.isIdleTimerDisabled = true }
        resumeLocalVideo()
        pictureInPicture.contentDidChange()
        pictureInPicture.sourceMayBeReady()
        scheduleSettledPhysicalSafeAreaCapture()
        updateFullscreenSurfaceGeometry()
        if running { keepAlive.start() }
        if instrumentRecoveryDeferred, !isCallTransitionProtected, let instrument = instrumentSourceRecovery {
            instrumentRecoveryDeferred = false
            restartCarPlay(reason: "\(instrument.displayName)车机已回连，正在恢复 CarPlay 视频源", recoveringInstrument: instrument)
        } else if let reason = projectionRestart.takePending() {
            restartCarPlay(reason: reason, forPerformance: true)
        } else {
            scheduleScreenAdaptation()
        }
    }
    @objc private func pictureInPictureSwitchChanged() {
        UserDefaults.standard.set(pictureInPictureSwitch.isOn, forKey: "pictureInPictureEnabled")
        pictureInPicture.cancelPendingStart()
        if !pictureInPictureSwitch.isOn { pictureInPicture.stop() }
        updatePictureInPicturePolicy()
    }

    private func updatePictureInPicturePolicy() {
        pictureInPicture.setAutomatic(running && displayedVideo && pictureInPictureSwitch.isOn && !pausesLocalPreviewWhenInactive)
    }

    // MARK: Follow the head unit

    private func browserReportedDisplay(_ display: BrowserDisplay?, viewerID: UUID?) {
        guard running, outputMode == .browser else { return }
        reportedH264 = display?.supportsH264
        reportedBrowserDisplay = display
        log("Browser PCM Float32 API: \(display?.pcmFloat32.map { String($0) } ?? "unknown"), context rate: \(display?.audioRate.map { String($0) } ?? "unknown"), destination max channels: \(display?.audioMaxChannels.map { String($0) } ?? "unknown")")
        log("Browser destination current channels: \(reportedBrowserDisplay?.audioCurrentChannels.map(String.init) ?? "unknown")")
        log("Browser AAC-LC 48k stereo: \(reportedBrowserDisplay?.supportsAAC.map { String($0) } ?? "unknown")")
        // Do not replace a current same-viewer positive rate with a probe still in progress.
        if let display {
            var next = CarScreen.reported(display)
            if viewerID != nil, viewerID == primaryViewer, let previous = reportedScreen,
               previous.key == next.key {
                if next.refreshHz <= 0 { next.refreshHz = previous.refreshHz }
                // Codec evidence is independent of the refresh report. Do not
                // substitute a previous HEVC result for an unknown or negative one.
            }
            reportedScreen = next
        } else {
            reportedScreen = nil
        }
        primaryViewer = viewerID
        refreshScreenMenu()
        scheduleScreenAdaptation()
    }

    private func cancelScreenAdaptation() {
        screenAdaptation?.cancel()
        screenAdaptation = nil
        screenAdaptationID = nil
    }

    private func scheduleScreenAdaptation() {
        cancelScreenAdaptation()
        guard running, outputMode == .browser, reportedScreen != nil, !browserPreflightPending,
              modeControl.selectedSegmentIndex == 1, let session = localStartupID,
              !isCallTransitionProtected else { return }
        // The browser already debounces interactive resizing. Coalesce the
        // separate display/refresh-rate reports without a second multi-second wait.
        // Preserve the original five-second startup grace, but only wait its remainder.
        let remainingGrace = runningSince.map { max(0, 5 - (ProcessInfo.processInfo.systemUptime - $0)) } ?? 0
        let ticket = UUID()
        screenAdaptationID = ticket
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.localStartupID == session, self.screenAdaptationID == ticket else { return }
            self.cancelScreenAdaptation()
            self.adaptToPrimaryScreen()
        }
        screenAdaptation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.25, remainingGrace), execute: work)
    }

    private static func retainBrowserDeclaration(refreshHz: Int, automatic: Bool, sameScreenProfile: Bool) -> Bool {
        refreshHz <= 0 && automatic && sameScreenProfile
    }

    // requestAnimationFrame measures callback delivery, not a verified hardware
    // mode change. Keep the exact report for the next negotiation, but do not
    // tear down a live session for a rate-only change on the same screen profile.
    private static func browserRateRequiresRestart(reportedHz: Int, automatic: Bool,
                                                    sameScreenProfile: Bool,
                                                    sizeChanged: Bool, codecChanged: Bool) -> Bool {
        reportedHz > 0 && automatic && (!sameScreenProfile || sizeChanged || codecChanged)
    }

    private func adaptToPrimaryScreen() {
        guard running, outputMode == .browser, modeControl.selectedSegmentIndex == 1,
              !isCallTransitionProtected, let screen = reportedScreen, let live = liveDisplay else { return }
        let wanted = planDisplay(for: screen)
        // Ignore differences under 4 %: rounding, or a browser bar appearing.
        func near(_ a: Int, _ b: Int) -> Bool { abs(a - b) * 25 <= max(a, b) }
        let sizeChanged = !(near(wanted.width, live.width) && near(wanted.height, live.height))
        var changes: [String] = []
        if sizeChanged { changes.append("\(live.width)×\(live.height) → \(wanted.width)×\(wanted.height)") }
        // H.264 probe results cannot establish whether HEVC is supported.
        let codecKnown = screen.supportsH265 != nil
        let codecChanged = wanted.codec != live.codec && codecKnown
        // Unknown refresh never creates a restart. A material rate-only change
        // on the same profile is recorded by browserReportedDisplay
        // and can be used on the next manual start or independent renegotiation.
        if screen.refreshHz > 0, !near(wanted.fps, live.fps) {
            if Self.browserRateRequiresRestart(reportedHz: screen.refreshHz,
                automatic: frameRateControl.selectedSegmentIndex == 0,
                sameScreenProfile: liveBrowserScreenKey == screen.key,
                sizeChanged: sizeChanged, codecChanged: codecChanged) {
                changes.append("\(live.fps) → \(wanted.fps) FPS")
            } else if frameRateControl.selectedSegmentIndex == 0, !sizeChanged, !codecChanged {
                log("Browser refresh report \(screen.refreshHz) Hz: keeping live \(live.fps) FPS; rate-only report does not restart current profile")
            }
        }
        if codecChanged { changes.append("\(live.codec.displayName) → \(wanted.codec.displayName)") }
        guard !changes.isEmpty else { return }
        let reason = CWL("跟随主接收屏幕（{1}）", [String(describing: changes.joined(separator: "，"))])
        let state = UIApplication.shared.applicationState
        // A transition or PiP alone is not sufficient: restart stops PiP and
        // must keep the existing playing audio lease across stop/start.
        // Only retain for the same reported screen profile, not a new display.
        // The profile key is a compatibility hint, not a unique physical identity.
        let retained = Self.retainBrowserDeclaration(refreshHz: screen.refreshHz,
            automatic: frameRateControl.selectedSegmentIndex == 0,
            sameScreenProfile: liveBrowserScreenKey == screen.key) ? live : nil
        if state == .active {
            restartCarPlay(reason: reason, preservingBackgroundAudio: keepAlive.isRunning, retainingBrowserRate: retained)
        } else if state == .background, keepAlive.isPlaying, browserAddress != nil,
                  projectionRestart.beginBackgroundRecovery(eligible: true) {
            log("浏览器尺寸适配：后台保留现有音频保持，重新协商 CarPlay")
            restartCarPlay(reason: reason, preservingBackgroundAudio: true, retainingBrowserRate: retained)
        } else {
            // Retain reportedScreen. Foreground, call/keep-alive recovery, or
            // the next browser report can retry the latest plan safely.
            log("浏览器尺寸适配：等待可安全重连的状态")
        }
    }
    private func browserStruggling(peer: String, reason: String) {
        guard !isCallTransitionProtected else { return }
        log(CWL("浏览器 {1} 持续卡顿（{2}）", [String(describing: peer), String(describing: reason)]))
        guard let level = projectionRestart.lightenIfNeeded(enabled: autoRestartSwitch.isOn, running: running) else { return }
        requestRestart(reason: level == 1 ? CWL("画面卡顿，改用 30 FPS") : CWL("画面卡顿，改用 720P"))
    }
    private func requestRestart(reason: String) {
        guard !isCallTransitionProtected else { return }
        switch projectionRestart.request(reason: reason, foreground: UIApplication.shared.applicationState == .active) {
        case .exhausted:
            log(CWL("本次连接已自动重启 2 次，不再重启：{1}", [String(describing: reason)]))
        case .deferred:
            // Restarting off screen would drop the background keep-alive; wait until the app is back.
            log(CWL("回到 DerPlay 后重启：{1}", [String(describing: reason)]))
        case .restart:
            restartCarPlay(reason: reason, forPerformance: true)
        }
    }
    private func restartCarPlay(reason: String, forPerformance: Bool = false,
                                preservingBackgroundAudio: Bool = false,
                                recoveringInstrument: NativeReceiver.ReconnectingInstrument? = nil,
                                retainingBrowserRate: DisplayPlan? = nil) {
        guard running, modeControl.selectedSegmentIndex == 1 else { return }
        guard !isCallTransitionProtected else {
            log("CarPlay 通话中保留当前投屏，跳过自动重启：\(reason)")
            return
        }
        if forPerformance, !projectionRestart.admitPerformanceRestart() { return }
        log(CWL("自动重启 CarPlay：{1}", [String(describing: reason)]))
        let keepScreen = reportedScreen, keepViewer = primaryViewer, performance = projectionRestart.performance
        let recoveryNetwork = ssidField.text ?? ""
        let recoveryOutput = outputMode
        let recoveringNinebot = recoveringInstrument == .ninebot
        updateProjectionActivity("reconnecting")
        stop(reason: "automatic-restart", keepVehicleNavigation: recoveringNinebot, preservingBackgroundAudio: preservingBackgroundAudio,
             preservingProjectionActivity: true)
        let restartID = UUID()
        localStartupID = restartID
        if preservingBackgroundAudio && recoveringInstrument == nil { log("保留后台保持并尝试重新建立 CarPlay") }
        statusLabel.text = CWL("正在按新的画面设置重启 CarPlay…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.running, !self.waitingForNetwork, self.localStartupID == restartID else { return }
            if (preservingBackgroundAudio || recoveringInstrument != nil), self.outputMode != recoveryOutput {
                if recoveringNinebot { self.stopVehicleProjection() }
                self.keepAlive.stop()
                self.endProjectionActivity()
                return
            }
            // Carry a provisional browser raster only for the same browser output
            // and selected network. Audio reports are deliberately retired by stop.
            if recoveryOutput == .browser, self.outputMode == .browser,
               !self.isLocalCarPlayOnly, (self.ssidField.text ?? "") == recoveryNetwork {
                self.reportedScreen = keepScreen; self.primaryViewer = keepViewer
            }
            self.projectionRestart.restorePerformance(performance)
            self.browserRetainedDeclaration = self.primaryViewer != nil && self.reportedScreen != nil ? retainingBrowserRate : nil
            self.projectionRestart.performAutomatic { self.toggleReceiver() }
            self.browserRetainedDeclaration = nil
            if !self.running, !self.waitingForNetwork { self.endProjectionActivity() }
            guard preservingBackgroundAudio || recoveringInstrument != nil else { return }
            guard self.running, let attemptID = self.localStartupID, attemptID != restartID else {
                if !self.waitingForNetwork { self.keepAlive.stop() }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
                guard let self, self.running, self.localStartupID == attemptID else { return }
                if let recoveringInstrument {
                    guard self.instrumentSourceRecovery == recoveringInstrument else { return }
                    if recoveringNinebot {
                        self.requestRestart(reason: CWL("九号回连后仍未收到 CarPlay 新画面"))
                    } else {
                        self.log("\(recoveringInstrument.displayName)回连重启后仍未收到 CarPlay 新画面")
                    }
                    return
                }
                guard self.projectionRestart.timeOutBackgroundRecovery() else { return }
                self.requestRestart(reason: CWL("浏览器后台恢复未收到画面"))
            }
        }
    }

    /// The car button on the CarPlay home screen: 120 px, a white car on the app's blue.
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
    /// OEM artwork is independent of the menu entry and brand icons.
    private var usesScooterArtwork: Bool {
        modeControl.selectedSegmentIndex == 1 && outputMode.isDedicatedBMSMode && outputMode.usesInstrumentWiFi
    }
    // Shared semantic icons for editable, fixed-protocol and saved-value rows.
    // Use the original configuration key rather than translated labels for favorites.
    @MainActor private enum ConnectionItemIcon {
        static var quality: (String, UIColor) { ("DerPlayQualityHD", .systemGreen) }
        static var codec: (String, UIColor) { ("film.fill", .systemIndigo) }
        static var frameRate: (String, UIColor) { ("gauge.with.dots.needle.67percent", .systemOrange) }
        static var ratio: (String, UIColor) { ("aspectratio.fill", .systemGreen) }
        static var rotation: (String, UIColor) { ("rotate.right.fill", .systemGreen) }
        static var wifi: (String, UIColor) { ("wifi", .systemBlue) }
        static var map: (String, UIColor) { ("map", .systemGreen) }
        static var canvas: (String, UIColor) { ("rectangle", .systemBlue) }
        static var guide: (String, UIColor) { ("book.fill", .systemOrange) }
        static var phone: (String, UIColor) { ("iphone", .systemBlue) }
        static var field: (String, UIColor) { ("square.and.pencil", .systemBlue) }
        static func savedValue(_ key: String) -> (String, UIColor)? {
            switch key {
            case "receiverName", "videoOutputPort", "secureVideoOutputPort", "httpsDuckDomain": return field
            case "displayResolutionTier": return quality
            case "displayAspectRatio": return ratio
            case "displayMaxFPS": return frameRate
            case "videoCodec": return codec
            case "portraitDisplay": return rotation
            case "browserInstrumentMap": return map
            default: return nil
            }
        }
    }
    private var vehicleSettingsIcon: (String, UIColor) { ("DerPlaySettingsClassicFront", .systemBlue) }
    private func defaultVehicleAppearanceArtwork() -> Data? { defaultVehicleAppearanceArtwork(scooter: usesScooterArtwork) }
    private func defaultVehicleAppearanceArtwork(scooter usesScooterArtwork: Bool) -> Data? {
        let experimental = usesScooterArtwork ? "DerPlayVehicleScooterGrayExperiment" : "DerPlayVehicleCarGrayExperiment"
        let original = usesScooterArtwork ? "DerPlayVehicleScooterMask" : "DerPlayVehicleCarMask"
        for name in [experimental, original] {
            if let png = UIImage(named: name)?.pngData(),
               ProjectionDisplayCompatibility.vehicleButtonSize(png) == 120 { return png }
        }
        return nil
    }
    /// Keep the historical gray full artwork as a fallback if the mask is unavailable.
    private func defaultVehicleIcon() -> Data? { defaultVehicleIcon(scooter: usesScooterArtwork) }
    private func defaultVehicleIcon(scooter usesScooterArtwork: Bool) -> Data? {
        let name = usesScooterArtwork ? "DerPlayVehicleScooterGrayOEM" : "DerPlayVehicleDay"
        if let png = UIImage(named: name)?.pngData(),
           ProjectionDisplayCompatibility.vehicleButtonSize(png) == 120 { return png }
        let fallback = usesScooterArtwork ? "DerPlayVehicleScooterOEM" : "DerPlayVehicleNight"
        return UIImage(named: fallback)?.pngData() ?? Self.carButtonIcon
    }

    private func suspendHiddenLocalPreview() {
        guard running, UIApplication.shared.applicationState == .background,
              !pausesLocalPreviewWhenInactive, !pictureInPicture.canKeepSessionInBackground else { return }
        receiver.setLocalVideoEnabled(false)
        skippedLocalVideo = true
        videoSurface.suspendForExternalOutput()
    }

    private func resumeLocalVideo() {
        guard running else { return }
        videoSurface.resumeAfterBackground(skippedFrames: skippedLocalVideo)
        skippedLocalVideo = false
    }
    @objc private func foregrounded() {
        backgroundContinuationRetry?.cancel(); backgroundContinuationRetry = nil
        logScreenCaptureDiagnostics("willEnterForeground")
        ensureInstrumentAutoStartTimer()
        refreshNetworkAddresses()
        if !running && !waitingForNetwork { modeChanged() }
    }
    @objc private func backgrounded() {
        logScreenCaptureDiagnostics("didEnterBackground")
        sameDevice.endMediaEvidence()
        stopVogeTestPattern()
        cancelNinebotAutoStartProbe()
        deviceAutoStart.invalidate()
        instrumentAutoStartTimer?.invalidate(); instrumentAutoStartTimer = nil
        updateCheckTask?.cancel()
        receiverBrowser.stop()
        guard running else { return }
        // No local display is needed when the app is actually backgrounded and
        // PiP is neither starting, pending nor active. External media is independent.
        suspendHiddenLocalPreview()
        // willResignActive may have failed to start it (e.g. the session was busy); try once more
        // before deciding the session cannot survive in the background.
        updateCallContinuity()
        if !keepAlive.isRunning, keepAlive.start() { log(CWL("后台保持在进入后台时重试成功")) }
        if canRunInBackground {
            log(keepAlive.isPlaying ? CWL("App 已进入后台，CarPlay 继续运行") : CWL("App 已进入后台，由画中画保持运行"))
            scheduleScreenAdaptation()
        } else {
            // The call interruption may arrive between willResignActive and
            // AVAudioSession's route recovery. A missing keep-alive at this
            // instant is not a user request to stop CarPlay.
            log(CWL("App 已进入后台，后台保持暂不可用，保留 CarPlay 会话并重试"))
            scheduleBackgroundContinuationRetry()
        }
    }
    @objc private func copyLog() { UIPasteboard.general.string = lines.joined(separator: "\n") }
    private func log(_ message: String) {
        log(message, completion: nil)
    }
    private func log(_ message: String, completion: (() -> Void)?) {
        let timestamp = logClock.string(from: Date())
        lines.append("\(timestamp)  \(message)"); if lines.count > 200 { lines.removeFirst(lines.count - 200) }
        if logView.window != nil {
            logView.text = lines.joined(separator: "\n")
            if !logView.text.isEmpty { logView.scrollRangeToVisible(NSRange(location: logView.text.utf16.count - 1, length: 1)) }
        }
        LocalDiagnosticLog.append("\(timestamp)  \(message)", completion: completion)
        NSLog("[DerPlay] %@", message)
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
extension ReceiverViewController: CXCallObserverDelegate {
    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        DispatchQueue.main.async { [weak self] in self?.updateCallContinuity() }
    }
}
#endif

// MARK: - Settings pages

extension ReceiverViewController {
    /// Initial values and change handlers for every setting control. The controls live on the
    /// settings pages; the rest of this controller reads them directly.
    fileprivate func configureSettingsControls(installActions: Bool = true) {
        let brands: [(String, [HeadUnitOutput])] = [
            (CWL("九号"), [.ninebot43, .ninebot, .ninebotSeven]),
            (CWL("台铃"), [.tailing, .tailingSeven]),
            (CWL("极核"), [.zeeho, .zeehoAE5i, .zeehoSEPlus, .zeehoAE2, .zeehoAE4i, .zeehoAE6, .zeehoAE3]),
            (CWL("春风"), [.cfmoto5, .cfmoto62, .cfmoto700MT, .cfmoto800MT, .cfmoto800MTX, .cfmoto675SRR, .cfmoto500SR, .cfmoto450MT, .cfmoto450NK, .cfmoto675NK, .cfmoto800NKAdvanced]),
            (CWL("首驱"), [.shouqu, .shouqu5, .shouqu5JPEG, .shouqu62]),
            (CWL("本田"), [.ns150la, .sundiroNS125LA, .ns150gx25, .wuyangNWG150, .nwt150Pro2025, .wuyangNWF150]),
            (CWL("高金"), [.storr500]),
            (CWL("赛科龙"), [.zongshenRT150E]),
            (CWL("豪爵"), [.ufr150vvl]),
            (CWL("张雪"), [.zxmoto820r, .zxmoto25, .zxmoto26]),
            (CWL("贝纳利"), [.benelli552X2024, .benelli552X2024Test2, .benelli552X2025, .benelli552X2026, .benelliTRK]), (CWL("无极"), [.vogeDS800X, .vogeSR150C, .voge250RR, .vogeDS625X]),
            (CWL("升仕"), [.zontes150D, .zontes368E, .zontes368G, .zontes703RR]),
            (CWL("钱江"), [.qjSRT550, .qjSaisai450, .qjSaisai600RS]),
            (CWL("凯越"), [.kove625X, .kove650, .kove450Rally, .kove450R, .kove450RR, .kove450RRManIsland2, .kove450RRHighPerf, .kove800X, .kove800XEasyConn, .kove800XTravel24, .kove800XHard]),
            (CWL("摩托莫里尼"), [.moriniXCape1200])
        ]
        headUnitOutput.groups = brands.map { ChoiceMenu.Group(title: $0.0, indices: $0.1.map(\.menuIndex)) }

        let automaticStartEnabled = UserDefaults.standard.bool(forKey: "experimentalInstrumentAutoStart")
        for control in [instrumentAutoStartSwitch, connectionAutoStartSwitch] {
            control.isOn = automaticStartEnabled
            if installActions { control.addTarget(self, action: #selector(instrumentAutoStartChanged(_:)), for: .valueChanged) }
        }
        debugModeSwitch.isOn = LocalDiagnosticLog.isDebugModeEnabled
        if installActions { debugModeSwitch.addTarget(self, action: #selector(debugModeChanged), for: .valueChanged) }
        let defaults = UserDefaults.standard
        DerPlayConnectionSnapshot.removeRetiredGenericHandlebarPreferences(from: defaults)
        DerPlayConnectionSnapshot.removeRetiredBMSOverlayPreferences(from: defaults)
        defaults.removeObject(forKey: "carScreens")
        defaults.removeObject(forKey: "carScreenDefault")
        displaySettings.applyBrowserDefaultIfNeeded()
        orientationControl.selectedSegmentIndex = defaults.bool(forKey: "portraitDisplay") ? 1 : 0
        if installActions { orientationControl.addTarget(self, action: #selector(orientationChanged), for: .valueChanged) }
        carLifeDirectionControl.selectedSegmentIndex = ProjectionConfigurationPolicy.CarLifeCanvasDirection(rawValue: defaults.integer(forKey: "derplay.carLife.canvasDirection"))?.rawValue ?? 0
        if installActions { carLifeDirectionControl.addTarget(self, action: #selector(carLifeDirectionChanged), for: .valueChanged) }
        let display = displaySettings.load()
        resolutionControl.selectedSegmentIndex = display.resolutionIndex
        aspectRatioControl.selectedSegmentIndex = display.aspectRatioIndex
        sizeModeControl.selectedSegmentIndex = display.sizeModeIndex
        frameRateControl.selectedSegmentIndex = display.frameRateIndex
        let savedGenericFPS = defaults.integer(forKey: "derplay.genericEasyConn.maxFPS")
        easyConnFPSControl.selectedSegmentIndex = savedGenericFPS == 0 ? 2 : (savedGenericFPS == 60 ? 1 : 0)
        if installActions { easyConnFPSControl.addTarget(self, action: #selector(easyConnFPSChanged), for: .valueChanged) }
        codecControl.selectedSegmentIndex = display.codecIndex
        performanceControl.selectedSegmentIndex = BrowserPerformance.allCases.firstIndex(of:
            BrowserPerformance(rawValue: display.browserPerformance) ?? .auto) ?? 0
        autoRestartSwitch.isOn = display.autoRestart
        showTouchesSwitch.isOn = display.showTouches
        let displayControls: [UIControl] = [frameRateControl, codecControl,
                                            performanceControl, autoRestartSwitch, showTouchesSwitch]
        if installActions {
            displayControls.forEach { $0.addTarget(self, action: #selector(displaySettingChanged), for: .valueChanged) }
            [resolutionControl, aspectRatioControl, sizeModeControl].forEach { $0.addTarget(self, action: #selector(sharedRasterSettingChanged), for: .valueChanged) }
        }
        passwordField.isSecureTextEntry = true
        httpsMode.selectedSegmentIndex = HTTPSConfiguration.mode.rawValue
        if installActions { httpsMode.addTarget(self, action: #selector(httpsModeChanged), for: .valueChanged) }
        httpsDomainField.text = HTTPSConfiguration.domain
        httpsDomainField.keyboardType = .URL
        httpsTokenField.isSecureTextEntry = true
        httpsStatus.text = CWL("修改地址或证书后，重新启动 CarPlay 生效。")
        httpsTokenField.text = (try? HTTPSConfiguration.secret("duckToken")).flatMap { String(data: $0, encoding: .utf8) }
        if installActions { httpsDomainField.addTarget(self, action: #selector(saveHTTPSFields), for: .editingDidEnd) }
        if installActions { httpsTokenField.addTarget(self, action: #selector(saveHTTPSFields), for: .editingDidEnd) }
        passwordField.textContentType = .password
        ipField.keyboardType = .decimalPad
        // Older timing-only preferences still map to the existing DerPlay switch.
        let legacyPiPTiming = defaults.object(forKey: "pictureInPictureTiming") as? Int
        pictureInPictureSwitch.isOn = defaults.object(forKey: "pictureInPictureEnabled") as? Bool
            ?? legacyPiPTiming.map { $0 > 0 } ?? true
        if installActions { pictureInPictureSwitch.addTarget(self, action: #selector(pictureInPictureSwitchChanged), for: .valueChanged) }
        automaticVehiclePresetUpdate.isOn = defaults.object(forKey: Self.vehiclePresetAutoUpdateKey) as? Bool ?? true
        if installActions { automaticVehiclePresetUpdate.addTarget(self, action: #selector(vehiclePresetUpdateSwitchChanged), for: .valueChanged) }
        reloadVehiclePresets()
        let savedOutput = defaults.object(forKey: "headUnitOutputV2") as? Int
        let previousOutput = defaults.object(forKey: "headUnitOutput") as? Int
        let legacyOutput: HeadUnitOutput = defaults.bool(forKey: "carLifeEnabled") ? .carLife : .browser
        let migratedOutput = previousOutput.map { $0 == 1 ? HeadUnitOutput.carLife : .browser } ?? legacyOutput
        let savedCandidate = (savedOutput.flatMap(HeadUnitOutput.init(rawValue:)) ?? migratedOutput).selectableOutput
        // Retired outgoing video mode occupied raw ID 2. Never renumber vehicle IDs.
        // Migrate only that saved mode to local CarPlay (no browser listener).
        let retiredVideoOutput = savedOutput == 2
        let restoredOutput: HeadUnitOutput = retiredVideoOutput ? .browser : savedCandidate
        if retiredVideoOutput {
            defaults.set(HeadUnitOutput.browser.rawValue, forKey: "headUnitOutputV2")
            defaults.set(false, forKey: "videoOutputEnabled")
        }
        // Map only the three retired DerPlay experiments to the single EasyConn entry; other IDs remain stable.
        headUnitOutput.selectedSegmentIndex = HeadUnitOutput.menuOrder.firstIndex(of: restoredOutput) ?? HeadUnitOutput.browser.menuIndex
        if let id = defaults.string(forKey: "importedVehiclePresetID"),
           let index = vehiclePresets.firstIndex(where: { $0.id == id }) {
            headUnitOutput.selectedSegmentIndex = HeadUnitOutput.menuOrder.count + index
        }
        if outputMode == .automotiveEasyConn {
            // Persist the single EasyConn entry without carrying over a retired protocol choice.
            defaults.set(HeadUnitOutput.automotiveEasyConn.rawValue, forKey: "headUnitOutputV2")
        }
        if installActions { headUnitOutput.addTarget(self, action: #selector(headUnitOutputChanged), for: .valueChanged) }
        for (field, key) in [(zeehoAddressField, "zeehoAddress"), (zeehoSEPlusAddressField, "zeehoSEPlusAddress"), (qjZeehoAddressField, "qjZeehoAddress")] {
            field.text = defaults.string(forKey: key) ?? "192.168.0.1"
            field.keyboardType = .decimalPad
            if installActions { field.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        }
        zeehoSEPlusAutomaticSwitch.isOn = defaults.object(forKey: "zeehoSEPlusAutomaticAddress") as? Bool ?? true
        if installActions { zeehoSEPlusAutomaticSwitch.addTarget(self, action: #selector(zeehoAutomaticAddressChanged), for: .valueChanged) }
        zeeho62AutomaticSwitch.isOn = defaults.object(forKey: "zeeho62AutomaticAddress") as? Bool ?? true
        if installActions { zeeho62AutomaticSwitch.addTarget(self, action: #selector(zeehoAutomaticAddressChanged), for: .valueChanged) }
        let savedZeehoFrameRate = ZeehoFrameRate(rawValue: defaults.integer(forKey: "zeehoSEPlusFrameRate")) ?? .fps30
        zeehoSEPlusFrameRateControl.selectedSegmentIndex = ZeehoFrameRate.allCases.firstIndex(of: savedZeehoFrameRate) ?? 1
        if installActions { zeehoSEPlusFrameRateControl.addTarget(self, action: #selector(zeehoFrameRateChanged), for: .valueChanged) }
        zeehoSEPlusCanvasControl.selectedSegmentIndex = (ZeehoCanvas(rawValue: defaults.integer(forKey: "zeehoSEPlusCanvas")) ?? .wide).rawValue
        if installActions { zeehoSEPlusCanvasControl.addTarget(self, action: #selector(zeehoVideoSettingsChanged), for: .valueChanged) }
        zeehoSEPlusVideoModeControl.selectedSegmentIndex = (ZeehoVideoMode(rawValue: defaults.integer(forKey: "zeehoSEPlusVideoMode")) ?? .transcode).rawValue
        let savedAE4iFrameRate = ZeehoFrameRate(rawValue: defaults.integer(forKey: "zeehoAE4iFrameRate")) ?? .fps25
        zeehoAE4iFrameRateControl.selectedSegmentIndex = ZeehoFrameRate.allCases.firstIndex(of: savedAE4iFrameRate) ?? 0
        if installActions { zeehoAE4iFrameRateControl.addTarget(self, action: #selector(zeehoAE4iSettingsChanged), for: .valueChanged) }
        let savedAE4iBitrate = ZeehoBitrate(rawValue: defaults.integer(forKey: "zeehoAE4iBitrate")) ?? .auto
        zeehoAE4iBitrateControl.selectedSegmentIndex = ZeehoBitrate.allCases.firstIndex(of: savedAE4iBitrate) ?? 0
        if installActions { zeehoAE4iBitrateControl.addTarget(self, action: #selector(zeehoAE4iSettingsChanged), for: .valueChanged) }
        let savedAE4iProfile = ZeehoEncodeProfile(rawValue: defaults.integer(forKey: "zeehoAE4iEncodeProfile")) ?? .baseline
        zeehoAE4iEncodeProfileControl.selectedSegmentIndex = ZeehoEncodeProfile.allCases.firstIndex(of: savedAE4iProfile) ?? 0
        if installActions { zeehoAE4iEncodeProfileControl.addTarget(self, action: #selector(zeehoAE4iSettingsChanged), for: .valueChanged) }
        if installActions { zeehoSEPlusVideoModeControl.addTarget(self, action: #selector(zeehoVideoSettingsChanged), for: .valueChanged) }
        for field in [eryaVideoPortField, eryaControlPortField] {
            field.keyboardType = .numberPad
            if installActions { field.addTarget(self, action: #selector(saveMotorcycleAddress), for: .editingDidEnd) }
        }
        motorcycleAddressField.keyboardType = .decimalPad
        if installActions { motorcycleAddressField.addTarget(self, action: #selector(saveMotorcycleAddress), for: .editingDidEnd) }
        loadMotorcycleAddress()
        eylinkAddressField.text = defaults.string(forKey: "eylinkAddress") ?? "192.168.43.1"
        eylinkAddressField.keyboardType = .decimalPad
        if installActions { eylinkAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        cfmotoAddressField.text = defaults.string(forKey: "cfmotoAddress") ?? "192.168.0.1"
        cfmotoAddressField.keyboardType = .decimalPad
        if installActions { cfmotoAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        ninebotAddressField.text = defaults.string(forKey: "ninebotAddress") ?? "192.168.1.1"
        ninebotAddressField.keyboardType = .decimalPad
        if installActions { ninebotAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        ninebot43AddressField.text = defaults.string(forKey: "ninebot43Address") ?? "192.168.169.1"
        ninebot43AddressField.keyboardType = .decimalPad
        if installActions { ninebot43AddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        tailingAddressField.text = defaults.string(forKey: "tailingAddress") ?? "192.168.1.1"
        tailingSevenAddressField.text = defaults.string(forKey: "tailingSevenAddress") ?? ""
        tailingSevenAddressField.keyboardType = .decimalPad
        if installActions { tailingSevenAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        tailingAddressField.keyboardType = .decimalPad
        if installActions { tailingAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        defaults.register(defaults: [Self.ninebotVehicleAutoWakeKey: true])
        ninebotVehicleAutoWakeSwitch.isOn = defaults.bool(forKey: Self.ninebotVehicleAutoWakeKey)
        if installActions { ninebotVehicleAutoWakeSwitch.addTarget(self, action: #selector(ninebotVehicleAutoWakeChanged), for: .valueChanged) }
        loadZXMotoSettings()
        zxmotoAddressField.keyboardType = .decimalPad
        if installActions { zxmotoAddressField.addTarget(self, action: #selector(saveZXMotoSettings), for: .editingDidEnd) }
        zxmotoPortField.keyboardType = .numberPad
        if installActions { zxmotoPortField.addTarget(self, action: #selector(saveZXMotoSettings), for: .editingDidEnd) }
        updateZxMotoStatus(CWL("等待启动 CarPlay。"))
        carLinkHeadUnitAddressField.text = defaults.string(forKey: "carLinkHeadUnitAddress")
        carLinkHeadUnitAddressField.keyboardType = .decimalPad
        if installActions { carLinkHeadUnitAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        updateCarLinkStatus(CWL("等待启动 CarPlay。"))
        carLifeAddressField.text = defaults.string(forKey: "carLifeAddress")
        carLifeAddressField.keyboardType = .decimalPad
        if installActions { carLifeAddressField.addTarget(self, action: #selector(saveHeadUnitOutput), for: .editingDidEnd) }
        updateCarLifeStatus(CWL("等待启动 CarPlay。"))
        browserMapSwitch.isOn = defaults.bool(forKey: "browserInstrumentMap")
        if installActions {
            browserMapSwitch.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                UserDefaults.standard.set(self.browserMapSwitch.isOn, forKey: "browserInstrumentMap")
            }, for: .valueChanged)
        }
        videoOutputSwitch.isOn = defaults.object(forKey: "videoOutputEnabled") as? Bool ?? true
        if installActions { videoOutputSwitch.addTarget(self, action: #selector(videoOutputToggled), for: .valueChanged) }
        videoOutputPortField.text = String(defaults.object(forKey: "videoOutputPort") as? Int ?? 9888)
        secureVideoOutputPortField.text = (defaults.object(forKey: "secureVideoOutputPort") as? Int).map { String($0) }
        for (field, label) in [(videoOutputPortField, CWL("HTTP 端口")), (secureVideoOutputPortField, CWL("HTTPS 端口"))] {
            field.keyboardType = .numberPad
            field.accessibilityLabel = label
            if installActions { field.addTarget(self, action: #selector(videoOutputSettingChanged), for: .editingChanged) }
            if installActions { field.addTarget(self, action: #selector(saveBrowserPorts), for: .editingDidEnd) }
            let toolbar = UIToolbar()
            toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in
                field?.resignFirstResponder()
            })]
            toolbar.sizeToFit()
            field.inputAccessoryView = toolbar
        }
        if installActions { nameField.addTarget(self, action: #selector(receiverNameChanged), for: .editingDidEnd) }
        channelField.keyboardType = .numberPad
        [nameField, ipField, ssidField, passwordField, channelField, carLifeAddressField, carLinkHeadUnitAddressField, tailingAddressField, tailingSevenAddressField, zxmotoAddressField, zxmotoPortField, ninebotAddressField, ninebot43AddressField, zeehoAddressField, zeehoSEPlusAddressField, qjZeehoAddressField, cfmotoAddressField, motorcycleAddressField, eryaVideoPortField, eryaControlPortField, eylinkAddressField, videoOutputPortField, secureVideoOutputPortField, httpsDomainField, httpsTokenField].forEach {
            $0.returnKeyType = .done
            if installActions { $0.addTarget($0, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit) }
            if $0.inputAccessoryView == nil {
                let field = $0
                let toolbar = UIToolbar()
                toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in
                    field?.resignFirstResponder()
                })]
                toolbar.sizeToFit()
                field.inputAccessoryView = toolbar
            }
        }
    }


    @objc private func saveHeadUnitOutput() {
        UserDefaults.standard.set(importedVehicle?.id, forKey: "importedVehiclePresetID")
        UserDefaults.standard.set(importedVehicle == nil ? outputMode.rawValue : HeadUnitOutput.browser.rawValue, forKey: "headUnitOutputV2")
        UserDefaults.standard.set(carLinkHeadUnitAddressField.text ?? "", forKey: "carLinkHeadUnitAddress")
        UserDefaults.standard.set(carLifeAddressField.text ?? "", forKey: "carLifeAddress")
        UserDefaults.standard.set(zeehoAddressField.text ?? "", forKey: "zeehoAddress")
        UserDefaults.standard.set(zeehoSEPlusAddressField.text ?? "", forKey: "zeehoSEPlusAddress")
        UserDefaults.standard.set(qjZeehoAddressField.text ?? "", forKey: "qjZeehoAddress")
        UserDefaults.standard.set(cfmotoAddressField.text ?? "", forKey: "cfmotoAddress")
        UserDefaults.standard.set(eylinkAddressField.text ?? "", forKey: "eylinkAddress")
        UserDefaults.standard.set(ninebotAddressField.text ?? "", forKey: "ninebotAddress")
        UserDefaults.standard.set(ninebot43AddressField.text ?? "", forKey: "ninebot43Address")
        UserDefaults.standard.set(tailingAddressField.text ?? "", forKey: "tailingAddress")
        UserDefaults.standard.set(tailingSevenAddressField.text ?? "", forKey: "tailingSevenAddress")
        refreshVideoOutputSummary()
    }
    @objc private func zeehoFrameRateChanged() {
        guard !running else { return }
        UserDefaults.standard.set(selectedZeehoFrameRate.rawValue, forKey: "zeehoSEPlusFrameRate")
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    @objc private func zeehoVideoSettingsChanged() {
        guard !running else { return }
        UserDefaults.standard.set(selectedZeehoCanvas.rawValue, forKey: "zeehoSEPlusCanvas")
        UserDefaults.standard.set(zeehoSEPlusVideoModeControl.selectedSegmentIndex, forKey: "zeehoSEPlusVideoMode")
        updateVideoAspect()
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    @objc private func zeehoAE4iSettingsChanged() {
        guard !running else { return }
        let defaults = UserDefaults.standard
        defaults.set(selectedZeehoAE4iFrameRate.rawValue, forKey: "zeehoAE4iFrameRate")
        defaults.set(selectedZeehoAE4iBitrate.rawValue, forKey: "zeehoAE4iBitrate")
        defaults.set(selectedZeehoAE4iEncodeProfile.rawValue, forKey: "zeehoAE4iEncodeProfile")
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    @objc private func zeehoAutomaticAddressChanged() {
        UserDefaults.standard.set(zeehoSEPlusAutomaticSwitch.isOn, forKey: "zeehoSEPlusAutomaticAddress")
        UserDefaults.standard.set(zeeho62AutomaticSwitch.isOn, forKey: "zeeho62AutomaticAddress")
        refreshVideoOutputSummary()
        reloadVisibleSettings()
    }
    private func loadMotorcycleAddress() {
        motorcycleLoadedAddressKey = motorcycleAddressKey
        eryaVideoPortField.text = UserDefaults.standard.string(forKey: motorcycleAddressKey + "-videoPort") ?? "11111"
        eryaControlPortField.text = UserDefaults.standard.string(forKey: motorcycleAddressKey + "-controlPort") ?? "11113"
        motorcycleAddressField.text = UserDefaults.standard.string(forKey: motorcycleAddressKey) ?? outputMode.motorcycleProfile?.defaultAddress ?? ""
        switch outputMode.motorcycleProfile {
        case .kove450RRManIsland2: updateMotorcycleStatus(CWL("已通过原厂车机实车投屏验证。"))
        case .kove625X: updateMotorcycleStatus(CWL("已收到凯越 625X 实车出画反馈。"))
        case let profile? where !profile.isExperimental:
            updateMotorcycleStatus(CWL("已有车机实车出画记录。"))
        default: updateMotorcycleStatus(CWL("此档位仍待稳定出画验收。"))
        }
    }
    @objc private func saveMotorcycleAddress() {
        guard let key = motorcycleLoadedAddressKey else { return }
        UserDefaults.standard.set(motorcycleAddressField.text ?? "", forKey: key)
        UserDefaults.standard.set(eryaVideoPortField.text ?? "", forKey: key + "-videoPort")
        UserDefaults.standard.set(eryaControlPortField.text ?? "", forKey: key + "-controlPort")
    }
    private var offersInstrumentQRImport: Bool {
        connectionSettingsEditable && !wifiJoinPending && !wifiAddSavePending &&
            (outputMode.cfmoto || outputMode.motorcycleProfile?.transport == .easyConn)
    }

    private func discoverGenericEasyConn() {
        guard connectionSettingsEditable, outputMode.motorcycleProfile?.isExperimentalEasyConn == true,
              easyConnDiscoveryToken == nil, let local = localCarPlayAddress else {
            updateMotorcycleStatus("请先加入车机 Wi-Fi，或等待当前搜索结束。")
            return
        }
        let token = UUID(), mode = outputMode, original = motorcycleAddressField.text ?? ""
        let expected = original.trimmingCharacters(in: .whitespacesAndNewlines)
        easyConnDiscoveryToken = token
        updateMotorcycleStatus("正在使用 EasyConn 发现亿连设备…")
        Task { [weak self] in
            let discovery = EasyConnDashDiscovery(localIP: local, expectedHost: expected.isEmpty ? nil : expected)
            let endpoints = await discovery.discover(timeout: 9)
            guard let self, self.easyConnDiscoveryToken == token else { return }
            self.easyConnDiscoveryToken = nil
            guard self.connectionSettingsEditable, self.outputMode == mode,
                  self.localCarPlayAddress == local,
                  (self.motorcycleAddressField.text ?? "") == original else { return }
            if !endpoints.isEmpty {
                let addresses = endpoints.map { endpoint in
                    let address = "\(endpoint.host):\(endpoint.port)"
                    let package = endpoint.txt["packagename"] ?? endpoint.txt["packageName"] ?? endpoint.txt["package"]
                    self.log("[EasyConn] Bonjour 候选：\(address)\(package.map { " · \($0)" } ?? "")；尚需 PXC 探测确认")
                    return address
                }.joined(separator: "、")
                self.updateMotorcycleStatus("发现 \(endpoints.count) 个亿连候选：\(addresses)。启动时自动探测可用车机。")
            } else {
                self.updateMotorcycleStatus("Bonjour 暂未发现设备；启动时 EasyConn 仍会继续网关探测和同网段备用端口扫描。")
            }
            self.reloadVisibleSettings()
        }
    }

    private func instrumentQRRows() -> [SettingsRow] {
        guard offersInstrumentQRImport else { return [] }
        var rows: [SettingsRow] = []
        if outputMode.motorcycleProfile?.isExperimentalEasyConn == true {
            rows.append(.action("搜索亿连车机", icon: ConnectionItemIcon.wifi) { [unowned self] in
                self.discoverGenericEasyConn()
            })
        }
        #if !targetEnvironment(macCatalyst)
        if DataScannerViewController.isSupported {
            rows.append(.action(CWL("扫码车机二维码（实验）"), icon: ("qrcode.viewfinder", .systemBlue)) { [unowned self] in
                self.scanInstrumentQR()
            })
        }
        #endif
        rows.append(.action(CWL("粘贴车机二维码原文"), icon: ("doc.on.clipboard", .systemBlue)) { [unowned self] in
            self.pasteInstrumentQR()
        })
        return rows
    }

    #if !targetEnvironment(macCatalyst)
    private func scanInstrumentQR() {
        guard offersInstrumentQRImport else { return }
        let output = outputMode
        let presenter = settingsNavigation?.topViewController ?? self
        Task { @MainActor [weak self, weak presenter] in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, let presenter, self.offersInstrumentQRImport, self.outputMode == output,
                  presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
            guard granted, DataScannerViewController.isAvailable else {
                self.alert(CWL("相机不可用"), CWL("可在系统设置允许 DerPlay 使用相机，或粘贴二维码原文。"))
                return
            }
            let scanner = InstrumentQRScannerViewController(onRead: { [weak self] qr in
                self?.applyInstrumentQR(qr, for: output)
            }, onUnavailable: { [weak self] in
                self?.alert(CWL("相机不可用"), CWL("可在系统设置允许 DerPlay 使用相机，或粘贴二维码原文。"))
            })
            let navigation = UINavigationController(rootViewController: scanner)
            navigation.modalPresentationStyle = .fullScreen
            presenter.present(navigation, animated: true)
        }
    }
    #endif

    private func pasteInstrumentQR() {
        guard offersInstrumentQRImport else { return }
        let output = outputMode
        let alert = UIAlertController(title: CWL("粘贴车机二维码原文"),
            message: CWL("粘贴车机互联页面的二维码原文，可填入 Wi-Fi 名称、密码和二维码提供的车机 IP。"),
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = CWL("二维码原文")
            field.isSecureTextEntry = true
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: CWL("导入"), style: .default) { [weak self, weak alert] _ in
            guard let self, self.offersInstrumentQRImport, self.outputMode == output else { return }
            guard let text = alert?.textFields?.first?.text, let qr = EasyConnInstrumentQR(text: text) else {
                self.updateInstrumentQRStatus(CWL("无法读取二维码。请确认使用了当前车机互联页面的二维码。"))
                return
            }
            self.applyInstrumentQR(qr, for: output)
        })
        (settingsNavigation?.topViewController ?? self).present(alert, animated: true)
    }

    private func applyInstrumentQR(_ qr: EasyConnInstrumentQR, for output: HeadUnitOutput) {
        guard offersInstrumentQRImport, outputMode == output else { return }
        if let address = qr.address {
            if outputMode.cfmoto {
                cfmotoAddressField.text = address
                UserDefaults.standard.set(address, forKey: "cfmotoAddress")
            } else {
                motorcycleAddressField.text = address
                if let key = motorcycleLoadedAddressKey { UserDefaults.standard.set(address, forKey: key) }
            }
        }
        fillInstrumentWiFi(ssid: qr.ssid, password: qr.password)
        updateInstrumentQRStatus(qr.usesWiFiDirect
            ? CWL("已填入 Wi-Fi 参数。车机二维码指向 WLAN 直连，请在 iPhone 设置中确认车机是否提供可加入的热点。")
            : CWL("已填入 Wi-Fi 参数。请在 iPhone 设置中加入车机热点。"))
    }

    private func fillInstrumentWiFi(ssid: String, password: String?) {
        if ssidField.text != ssid {
            ssidField.text = ssid
            networkNameChanged()
        }
        if let password {
            passwordLoadedForSSID = ssid
            passwordField.text = password
            openNetworkSwitch.isOn = password.isEmpty
            passwordStatus.text = CWL("已从车机二维码填入 Wi-Fi 设置")
        } else {
            loadWiFiPassword()
        }
        refreshNetworkSummary()
    }

    private func updateInstrumentQRStatus(_ status: String) {
        if outputMode.cfmoto { updateCfmotoStatus(status) }
        else { updateMotorcycleStatus(status) }
        reloadVisibleSettings()
    }

    private func scanMotorcycleBluetooth() {
        guard !running, outputMode.motorcycleProfile?.transport == .thinkerRide else { return }
        motorcycleScanner?.stop(); motorcycleScanGeneration += 1
        let token = motorcycleScanGeneration, key = motorcycleBluetoothKey
        let scanner = ThinkerRideBLE(); motorcycleScanner = scanner
        var devices: [UUID: ThinkerRideBLE.Device] = [:]
        updateMotorcycleStatus(CWL("正在扫描车机蓝牙，请等待 6 秒…"))
        scanner.scan(found: { device in devices[device.id] = device }, failure: { [weak self] message in
            guard let self, self.motorcycleScanGeneration == token else { return }
            self.updateMotorcycleStatus(message)
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.motorcycleScanGeneration == token, !self.running else { scanner.stop(); return }
            scanner.stop(); self.motorcycleScanner = nil
            guard !devices.isEmpty else { self.updateMotorcycleStatus(CWL("未找到车机蓝牙，请打开车机互联页面后重试。")); return }
            let alert = UIAlertController(title: CWL("选择自己的车机"), message: CWL("启动 CarPlay 时将连接并配对此车机。"), preferredStyle: .alert)
            for item in devices.values.sorted(by: { $0.name == $1.name ? $0.id.uuidString < $1.id.uuidString : $0.name < $1.name }) {
                alert.addAction(UIAlertAction(title: item.name + " · " + item.id.uuidString.suffix(6), style: .default) { [weak self] _ in
                    guard let self, !self.running, self.motorcycleScanGeneration == token else { return }
                    UserDefaults.standard.set(item.id.uuidString, forKey: key)
                    UserDefaults.standard.set(item.name, forKey: key + "-name")
                    self.updateMotorcycleStatus(CWL("已选择车机：{1}", [item.name])); self.reloadVisibleSettings()
                })
            }
            alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
            var presenter: UIViewController = self
            while let presented = presenter.presentedViewController { presenter = presented }
            presenter.present(alert, animated: true)
        }
    }
    private func loadZXMotoSettings() {
        guard let address = outputMode.zxmotoPresetAddress else { return }
        let defaults = UserDefaults.standard
        let key = "zxmoto.\(outputMode.rawValue)"
        zxmotoAddressField.text = defaults.string(forKey: key + ".address") ?? address
        zxmotoPortField.text = defaults.string(forKey: key + ".port") ?? "11111"
    }

    @objc private func saveZXMotoSettings() {
        guard outputMode.isZXMoto else { return }
        let key = "zxmoto.\(outputMode.rawValue)"
        UserDefaults.standard.set(zxmotoAddressField.text ?? "", forKey: key + ".address")
        UserDefaults.standard.set(zxmotoPortField.text ?? "", forKey: key + ".port")
    }

    @objc private func headUnitOutputChanged() {
        easyConnDiscoveryToken = nil
        stopVogeTestPattern()
        saveMotorcycleAddress()
        motorcycleScanGeneration += 1; motorcycleScanner?.stop(); motorcycleScanner = nil
        loadMotorcycleAddress()
        if outputMode.isZXMoto {
            loadZXMotoSettings()
            updateZxMotoStatus(CWL("已选择 {1}", [outputMode.title]))
        }
        saveHeadUnitOutput()

        refreshNetworkSummary()
        refreshVideoOutputSummary()
        updateVideoAspect()
        reloadVisibleSettings()
    }
    @objc private func receiverNameChanged() {
        guard !running else { return }
        UserDefaults.standard.set(nameField.text ?? "DerPlay", forKey: "receiverName")
    }

    /// Both settings roots and their deep links use the same expanded home card.
    func revealSettings(wifi: Bool = false, output: Bool = false, vehicle: Bool = false,
                        connection: Bool = false, certificate: Bool = false) {
        guard !physicalSafeArea.isCalibrating, fullscreenContainer == nil, viewIfLoaded?.window != nil else { return }
        let navigation = settingsNavigation
        let embedded = navigation?.parent === self
        let blocked = activeWiFiForm != nil || navigation?.presentedViewController != nil ||
            navigation?.transitionCoordinator != nil || navigation?.isBeingDismissed == true ||
            (embedded && connectionControlLayer?.acceptsPlaybackTap != true)
        let action = DerPlaySettingsRoute.resolve(wifi: wifi, output: output, vehicle: vehicle,
            connection: connection, certificate: certificate, supportsVehicle: supportsNinebotVehicle,
            hasNavigation: navigation != nil, embedded: embedded, blocked: blocked,
            certificateVisible: navigation?.topViewController?.title == CWL("MFi 证书管理"),
            modalPresented: presentedViewController != nil)
        // Build shared-control pages only after the route has been accepted.
        func destination(_ target: DerPlaySettingsRoute.Destination) -> UIViewController? {
            if connectionDraftUnavailable || (modeControl.selectedSegmentIndex == 1 && detachedConnectionDraft == nil) { return nil }
            switch target {
            case .wifi:
                if let draft = detachedConnectionDraft { return detachedNetworkPage(draft.token) }
                return wifiPage()
            case .output:
                if let draft = detachedConnectionDraft { return detachedOutputPage(draft.token) }
                return settingsLocalOnly ? nil : headUnitPage()
            case .vehicle:
                if detachedConnectionDraft != nil { return protectedDevicePage(CWL("车辆配对")) { self.ninebotVehiclePage() } }
                return ninebotVehiclePage()
            default: return nil
            }
        }
        switch action {
        case .none: return
        case .closeConnectionForCertificate:
            guard let navigation, navigation.topViewController?.title != CWL("MFi 证书管理") else { return }
            switchSettingsRoot(connectionOnly: false, navigation: navigation)
            navigation.pushViewController(derPlayIdentityPage(), animated: true)
        case .pushCertificate:
            guard let navigation else { return }
            navigation.view.endEditing(true)
            navigation.popToRootViewController(animated: false)
            navigation.pushViewController(derPlayIdentityPage(), animated: true)
        case .showConnection(let target, let embedded):
            guard let navigation else { return }
            navigation.view.endEditing(true)
            if embedded { switchSettingsRoot(connectionOnly: true, navigation: navigation) }
            else { navigation.popToRootViewController(animated: false) }
            if let page = destination(target) { navigation.pushViewController(page, animated: true) }
            else if !embedded { navigation.pushViewController(connectionEditorPage(), animated: true) }
        case .openConnection(let target):
            guard prepareConnectionLayer(), let navigation = settingsNavigation else { return }
            if let page = destination(target) { navigation.pushViewController(page, animated: false) }
            connectionControlLayer?.setExpanded(true)
        case .openGeneral(let certificate):
            guard prepareConnectionLayer(connectionOnly: false), let navigation = settingsNavigation else { return }
            if certificate { navigation.pushViewController(derPlayIdentityPage(), animated: false) }
            connectionControlLayer?.setExpanded(true)
        }
    }

    // MARK: - Connection configuration favourites (presentation/preferences only)
    private var canRestoreConnectionProfile: Bool {
        connectionSettingsEditable && profileDeviceOperationsIdle
    }
    private var profileDeviceOperationsIdle: Bool {
        !wifiJoinPending && !wifiAddSavePending && !easyConnCanvasPreflightPending &&
        easyConnDiscoveryToken == nil && !physicalSafeArea.isCalibrating && fullscreenContainer == nil &&
        pendingProjectionCommand == nil && ninebotVehicle?.isPairing != true &&
        (ninebotVehicle?.canChooseVehicle ?? true) && antBMS.canRestoreConnectionPreferences
    }
    private var canStageWholeConnection: Bool {
        !waitingForNetwork && pendingSettingsRefreshID == nil && !derPlayIdentityImporting && !automotiveTestActive &&
        !wifiJoinPending && !wifiAddSavePending && !physicalSafeArea.isCalibrating && fullscreenContainer == nil &&
        !importingVehicleIcon && ninebotVehicle?.isPairing != true && antBMS.canStageConnectionPreferences &&
        (!running || modeControl.selectedSegmentIndex == 1)
    }

    private func captureConnectionProfile() throws -> DerPlayConnectionSnapshot {
        let defaults = UserDefaults.standard
        guard let presets = WiFiPresetStore.inspectionPresets(defaults) else { throw DerPlayProfileError.invalid }
        let network = WiFiPresetStore.inspectionSelected(in: presets, defaults: defaults).map {
            DerPlayConnectionSnapshot.Network(ssid: $0.ssid, channel: $0.channel, isOpen: $0.isOpen)
        }
        var vehicles: [String: String] = [:]
        for suffix in ["", ".5inch", ".7inch"] {
            let key = "ninebot.vehicle.selection" + suffix
            if let data = defaults.data(forKey: key) {
                let garage = try JSONDecoder().decode(NinebotVehicleSelection.self, from: data)
                vehicles[suffix] = garage.selectedID?.uuidString ?? ""
            } else { vehicles[suffix] = "" }
        }
        return try DerPlayConnectionSnapshot.capture(defaults, network: network, ninebotSelections: vehicles)
    }

    @objc private func connectionProfilePreferencesChanged() {
        // Defaults notifications can arrive from a protocol worker; do not read
        // UIKit controls or publish SwiftUI state off the main queue.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.profileRefreshWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.refreshConnectionProfilePresentation() }
            self.profileRefreshWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }
    }

    private func refreshConnectionProfilePresentation() {
        let profile = (try? connectionProfiles.load())?.active
        let liveMode = modeControl.selectedSegmentIndex == 2 ? CWL("连接到 iPad") : modeControl.selectedSegmentIndex == 0 ? CWL("CarPlay 接收屏") : outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle
        // A saved name can only describe the current live mode, never another mode.
        displayedConnectionName = profile.flatMap { profileModeTitle(for: $0.snapshot) == liveMode ? $0.name : nil }
        derPlayShell.updateConnectionProfileTitle(displayedConnectionName ?? liveMode)
        let matched = profile.map { saved in (try? captureConnectionProfile()).map { saved.snapshot.matches($0) } ?? false } ?? false
        homeControlModeTapButton.accessibilityHint = matched && pendingConnectionSettings.isEmpty ? CWL("已保存的连接") : CWL("未保存修改")
        refreshHomeControlProgress()
        refreshConnectionEditorHeader()
    }

    // Existing controls commit to working preferences when stopped. Pending
    // changes are projected into a value snapshot, never executed to save.
    private var canSaveConnectionEditor: Bool {
        detachedConnectionDraft != nil
    }
    private func editorProfile(in library: DerPlayConnectionProfileStore.Library) -> DerPlayConnectionProfile? {
        if let draft = detachedConnectionDraft {
            return library.profiles.first { $0.id == draft.profileID }
        }
        return library.active
    }

    private func captureConnectionEditorSnapshot() throws -> DerPlayConnectionSnapshot {
        if let draft = detachedConnectionDraft { return draft.snapshot }
        if let target = wholeConnectionTarget { return target.snapshot }
        var draft = try captureConnectionProfile()
        guard !pendingConnectionSettings.isEmpty else { return draft }
        guard pendingWiFiEdits.isEmpty, pendingSettingsError() == nil else { throw DerPlayProfileError.unavailable }
        // Only project known preferences. The actual transaction includes side effects
        // (pairing, geometry and network operations), which must not be run for Save.
        let directControls: [(UIControl, String)] = [
            (browserMapSwitch, "browserInstrumentMap"), (showTouchesSwitch, "showTouches"),
            (autoRestartSwitch, "autoRestart"), (connectionAutoStartSwitch, "experimentalInstrumentAutoStart"),
            (zeehoSEPlusAutomaticSwitch, "zeehoSEPlusAutomaticAddress"), (zeeho62AutomaticSwitch, "zeeho62AutomaticAddress")]
        for key in pendingConnectionSettings.stagedKeys {
            let value = pendingConnectionSettings.stagedValue(key)
            if key == "outputMode" {
                guard let choice = pendingOutputChoice else { throw DerPlayProfileError.invalid }
                try draft.setDraftPreference("headUnitOutputV2", choice.rawMode ?? HeadUnitOutput.browser.rawValue)
                try draft.setDraftPreference("importedVehiclePresetID", choice.presetID)
                // Match applyOutputChoice: non-browser choices leave videoOutputEnabled unchanged.
                if choice.rawMode == HeadUnitOutput.browser.rawValue { try draft.setDraftPreference("videoOutputEnabled", choice.browser) }
            } else if key == "wifiPreset" {
                draft.network = pendingWiFiPreset.map { .init(ssid: $0.ssid, channel: $0.channel, isOpen: $0.isOpen) }
            } else if key == "vehicleIcon" {
                try draft.setDraftPreference("customVehicleButtonPNG", pendingVehicleIcon)
            } else if key.hasPrefix("nativeAudio."), let enabled = value as? Bool {
                let target: String
                if key == "nativeAudio.global" { target = "unifiedCarPlayAudioChannelEnabled" }
                else if key.hasPrefix("nativeAudio.instrument.") { target = "carPlayInstrumentAudioChannel." + String(key.dropFirst("nativeAudio.instrument.".count)) }
                else if key.hasPrefix("nativeAudio.preset.") { target = "carPlayPresetAudioChannel." + String(key.dropFirst("nativeAudio.preset.".count)) }
                else { throw DerPlayProfileError.invalid }
                try draft.setDraftPreference(target, enabled)
            } else if key.hasPrefix("dock."), let position = value as? DerPlayDockPosition {
                try draft.setDraftPreference("derplay.dockPosition." + String(key.dropFirst("dock.".count)), position == .automatic ? nil : position.rawValue)
            } else if key.hasPrefix("sharedRaster."), let reset = value as? Bool, reset {
                guard let raw = Int(key.dropFirst("sharedRaster.".count)), let mode = HeadUnitOutput(rawValue: raw),
                      let preference = sharedRasterPreference(for: mode) else { throw DerPlayProfileError.unavailable }
                try draft.retireLegacyRaster(preference)
            } else if key.hasPrefix("nextPreference.") || key.hasPrefix("nextAddress.") {
                guard let dot = key.firstIndex(of: "."), let value else { throw DerPlayProfileError.invalid }
                try draft.setDraftPreference(String(key[key.index(after: dot)...]), value)
            } else if let text = value as? String, key == pendingKey(nameField) {
                try draft.setDraftPreference("receiverName", text)
            } else if let text = value as? String, key == pendingKey(videoOutputPortField) || key == pendingKey(secureVideoOutputPortField) {
                let preference = key == pendingKey(videoOutputPortField) ? "videoOutputPort" : "secureVideoOutputPort"
                if text.isEmpty && preference == "secureVideoOutputPort" { try draft.setDraftPreference(preference, nil) }
                else {
                    guard let port = Int(text), (1...65535).contains(port) else { throw DerPlayProfileError.invalid }
                    try draft.setDraftPreference(preference, port)
                }
            } else if let direct = directControls.first(where: { pendingKey($0.0) == key }), let flag = value as? Bool {
                try draft.setDraftPreference(direct.1, flag)
            } else if let index = value as? Int {
                if key == pendingKey(resolutionControl), (0...2).contains(index) {
                    // The original closure captured its output scope. With a queued
                    // output switch that scope is not recoverable from this key.
                    guard !settingsOutputDiffers else { throw DerPlayProfileError.unavailable }
                    try draft.setDraftPreference("displayResolutionTier", index)
                    try draft.retireLegacyRaster(sharedRasterPreference(for: settingsOutputMode))
                } else if key == pendingKey(codecControl), ["auto", "h264", "h265"].indices.contains(index) {
                    try draft.setDraftPreference("videoCodec", ["auto", "h264", "h265"][index])
                } else if key == pendingKey(frameRateControl), [0, 30, 60].indices.contains(index) {
                    try draft.setDraftPreference("displayMaxFPS", [0, 30, 60][index])
                } else if key == pendingKey(easyConnFPSControl), [30, 60, 0].indices.contains(index) {
                    try draft.setDraftPreference("derplay.genericEasyConn.maxFPS", [30, 60, 0][index])
                } else if key == "automotiveCanvas.false", [30, 60, 0].indices.contains(index) {
                    try draft.setDraftPreference("derplay.automotiveEasyConn.maxFPS", [30, 60, 0][index])
                } else if key == pendingKey(carLifeDirectionControl), (0...2).contains(index) {
                    try draft.setDraftPreference("derplay.carLife.canvasDirection", index)
                } else if key == pendingKey(orientationControl), (0...1).contains(index) {
                    try draft.setDraftPreference("portraitDisplay", index == 1)
                } else if key == pendingKey(performanceControl), BrowserPerformance.allCases.indices.contains(index) {
                    try draft.setDraftPreference("browserPerformance", BrowserPerformance.allCases[index].rawValue)
                } else if key == "pictureRatio", (0...(ReceiverConfiguration.aspectRatios.count + 1)).contains(index) {
                    guard !settingsOutputDiffers else { throw DerPlayProfileError.unavailable }
                    try draft.setDraftPreference("displaySizeMode", index == 0 ? 0 : 1)
                    if index > 0 { try draft.setDraftPreference("displayAspectRatio", index == 1 ? CWL("预设比例") : ReceiverConfiguration.aspectRatios[index - 2].title) }
                    try draft.retireLegacyRaster(sharedRasterPreference(for: settingsOutputMode))
                } else if key.hasPrefix("genericCanvas.") {
                    try draft.setDraftPreference("derplay.genericEasyConn.canvas." + String(key.dropFirst("genericCanvas.".count)), index)
                } else { throw DerPlayProfileError.unavailable }
            } else { throw DerPlayProfileError.unavailable }
        }
        _ = try draft.decodedValues()
        return draft
    }

    private func saveEditorConnection(name: String? = nil, update id: UUID? = nil) throws {
        guard canSaveConnectionEditor, let editor = connectionEditor, settingsNavigation?.topViewController === editor else { throw DerPlayProfileError.unavailable }
        guard var draft = detachedConnectionDraft else { throw DerPlayProfileError.unavailable }
        if let id, draft.profileID != id { throw DerPlayProfileError.unavailable }
        let savedID = try connectionProfiles.saveDraft(draft, name: name, summary: detachedProfileSummary(draft.snapshot))
        if let entry = connectionDraftEntry { connectionDraftCache.discard(entry) }
        draft.saved(as: savedID)
        detachedConnectionDraft = draft
        // Save as New must not make the new record the running connection.
        if case .current(let currentID)? = connectionDraftEntry, currentID == savedID, name == nil {
            connectionDraftEntry = .current(savedID)
        } else { connectionDraftEntry = .saved(savedID) }
    }

    // Detached editor rows are constructed from the selected value snapshot,
    // not from the controls/defaults of the current CarPlay session.
    private func draftOutputChoice(_ snapshot: DerPlayConnectionSnapshot) -> PendingOutputChoice {
        let values = (try? snapshot.decodedValues()) ?? [:]
        let preset = values["importedVehiclePresetID"] as? String
        let raw = values["headUnitOutputV2"] as? Int
        let legacy: HeadUnitOutput = (values["carLifeEnabled"] as? Bool == true) ? .carLife : .browser
        let migrated = (values["headUnitOutput"] as? Int).map { $0 == 1 ? HeadUnitOutput.carLife : .browser } ?? legacy
        let mode: HeadUnitOutput = raw == 2 ? .browser : (raw.flatMap(HeadUnitOutput.init(rawValue:)) ?? migrated).selectableOutput
        return .init(rawMode: preset == nil ? mode.rawValue : nil, presetID: preset,
                     browser: preset == nil && raw != 2 && mode == .browser && (values["videoOutputEnabled"] as? Bool ?? true))
    }

    private func detachedOutputContext(_ snapshot: DerPlayConnectionSnapshot) -> (mode: HeadUnitOutput, preset: VehiclePreset?, local: Bool) {
        let choice = draftOutputChoice(snapshot)
        let preset = vehiclePresets.first { $0.id == choice.presetID }?.preset
        let mode: HeadUnitOutput
        if let preset {
            switch preset.engine {
            case .ninebotFiveV1: mode = .ninebot
            case .ninebotSevenV1: mode = .ninebotSeven
            case .declaredJPEGV1: mode = .declaredProtocol
            }
        } else { mode = HeadUnitOutput(rawValue: choice.rawMode ?? 0) ?? .browser }
        return (mode, preset, choice.presetID == nil && mode == .browser && !choice.browser)
    }

    private func detachedProfileSummary(_ snapshot: DerPlayConnectionSnapshot) -> String {
        let choice = draftOutputChoice(snapshot)
        let values = (try? snapshot.decodedValues()) ?? [:]
        let general = choice.rawMode == HeadUnitOutput.browser.rawValue
        let codec = general ? ((values["videoCodec"] as? String ?? "auto") == "auto" ? CWL("自动") : (values["videoCodec"] as? String ?? "").uppercased()) : "—"
        let fps = values["displayMaxFPS"] as? Int ?? 0
        return profileModeTitle(for: snapshot) + " · — × — · " + codec + " · " + (general ? (fps == 0 ? CWL("自动") : "\(fps) FPS") : "— FPS")
    }

    private func editDetachedConnection(_ token: UUID, reload: Bool = true, _ change: (inout DerPlayConnectionSnapshot) throws -> Void) {
        guard var draft = detachedConnectionDraft, draft.token == token else { return }
        do {
            try draft.edit(change)
            detachedConnectionDraft = draft
            refreshConnectionEditorHeader()
            if reload { (settingsNavigation?.topViewController as? SettingsPageController)?.reload() }
        } catch { profileAlert(CWL("连接设置"), profileMessage(error)) }
    }

    private func detachedChoice<T: Equatable>(_ draft: DerPlayConnectionDraft, key: String, items: [String], values: [T], fallback: T,
        additionalEdit: ((inout DerPlayConnectionSnapshot) throws -> Void)? = nil) -> ChoiceMenu {
        let menu = ChoiceMenu(items: items, wrapsTitle: true)
        let saved = (try? draft.snapshot.decodedValues())?[key] as? T ?? fallback
        menu.selectedSegmentIndex = values.firstIndex(of: saved) ?? values.firstIndex(of: fallback) ?? 0
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, values.indices.contains(menu.selectedSegmentIndex) else { return }
            let value = values[menu.selectedSegmentIndex]
            self.editDetachedConnection(draft.token) { snapshot in
                try snapshot.setDraftPreference(key, value)
                try additionalEdit?(&snapshot)
            }
        }, for: .valueChanged)
        return menu
    }

    private func detachedSwitch(_ draft: DerPlayConnectionDraft, key: String, fallback: Bool) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = (try? draft.snapshot.decodedValues())?[key] as? Bool ?? fallback
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            self.editDetachedConnection(draft.token) { try $0.setDraftPreference(key, toggle.isOn) }
        }, for: .valueChanged)
        return toggle
    }

    private func detachedText(_ draft: DerPlayConnectionDraft, key: String, fallback: String = "", numeric: Bool = false) -> UITextField {
        let field = UITextField()
        field.text = (try? draft.snapshot.decodedValues())?[key] as? String ?? fallback
        field.keyboardType = numeric ? .numbersAndPunctuation : .default
        field.returnKeyType = .done
        field.addTarget(field, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        let toolbar = UIToolbar()
        toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in field?.resignFirstResponder() })]
        toolbar.sizeToFit(); field.inputAccessoryView = toolbar
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field, field.markedTextRange == nil else { return }
            self.editDetachedConnection(draft.token, reload: false) { try $0.setDraftPreference(key, field.text ?? "") }
        }, for: [.editingChanged, .editingDidEnd])
        return field
    }

    private func detachedPort(_ draft: DerPlayConnectionDraft, key: String, fallback: Int?) -> UITextField {
        let field = UITextField()
        field.text = ((try? draft.snapshot.decodedValues())?[key] as? Int ?? fallback).map(String.init)
        field.keyboardType = .numberPad
        let toolbar = UIToolbar()
        toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in field?.resignFirstResponder() })]
        toolbar.sizeToFit(); field.inputAccessoryView = toolbar
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field, let current = self.detachedConnectionDraft, current.token == draft.token else { return }
            let input = field.text ?? ""
            if input.isEmpty, fallback == nil {
                self.editDetachedConnection(draft.token, reload: false) { try $0.setDraftPreference(key, nil) }
            } else if let port = Int(input), (1...65535).contains(port) {
                self.editDetachedConnection(draft.token, reload: false) { try $0.setDraftPreference(key, port) }
            } else {
                field.text = ((try? current.snapshot.decodedValues())?[key] as? Int ?? fallback).map(String.init)
                self.profileAlert(CWL("连接设置"), CWL("HTTP 端口请输入 1–65535。"))
            }
        }, for: .editingDidEnd)
        return field
    }

    private func detachedOutputRows(_ draft: DerPlayConnectionDraft, mode: HeadUnitOutput, preset: VehiclePreset?, local: Bool) -> [SettingsRow] {
        let values = (try? draft.snapshot.decodedValues()) ?? [:]
        let address = CWL("车机 IP 地址")
        func text(_ key: String, _ fallback: String = "", title: String? = nil) -> SettingsRow {
            .field(title ?? address, detachedText(draft, key: key, fallback: fallback, numeric: true))
        }
        func toggle(_ title: String, key: String, fallback: Bool = false) -> SettingsRow {
            .control(title, detachedSwitch(draft, key: key, fallback: fallback))
        }
        if let preset {
            var rows: [SettingsRow] = [.info(address, preset.address, icon: ConnectionItemIcon.field)]
            if supportsInstrumentAutoStart(for: mode) {
                rows.append(toggle(CWL("车机自动启动（实验）"), key: "experimentalInstrumentAutoStart"))
            }
            return rows
        }
        var rows: [SettingsRow] = []
        switch mode {
        case .browser:
            if !local {
                rows += [.field(CWL("HTTP 端口"), detachedPort(draft, key: "videoOutputPort", fallback: 9888)),
                    .field(CWL("HTTPS 端口"), detachedPort(draft, key: "secureVideoOutputPort", fallback: nil)),
                    .control(CWL("地址方案"), icon: ("globe", .systemTeal), detachedChoice(draft, key: "httpsMode", items: [CWL("本地 IP"), "sslip.io", "DuckDNS"], values: [0,1,2], fallback: 0)),
                    .control(CWL("浏览器性能"), detachedChoice(draft, key: "browserPerformance", items: BrowserPerformance.allCases.map(\.title), values: BrowserPerformance.allCases.map(\.rawValue), fallback: "auto")),
                    toggle(CWL("显示触摸点"), key: "showTouches"), toggle(CWL("卡顿自动降级"), key: "autoRestart")]
                if values["httpsMode"] as? Int == HTTPSConfiguration.Mode.duckDNS.rawValue {
                    rows.append(.field(CWL("域名"), detachedText(draft, key: "httpsDuckDomain"), placeholder: "name.duckdns.org"))
                }
            }
        case .carLife: rows.append(text("carLifeAddress"))
        case .carLinkDirect: rows.append(text("carLinkHeadUnitAddress"))
        case .ninebot, .ninebotSeven, .ninebot43:
            let suffix = mode == .ninebot ? ".5inch" : mode == .ninebotSeven ? ".7inch" : ""
            rows += [text(mode == .ninebot43 ? "ninebot43Address" : "ninebotAddress", mode == .ninebot43 ? "192.168.169.1" : "192.168.1.1"),
                toggle(CWL("九号蓝牙自动唤醒"), key: Self.ninebotVehicleAutoWakeKey + suffix, fallback: true)]
            // Only select an existing paired record, never perform a new pairing from a draft.
            if let data = UserDefaults.standard.data(forKey: "ninebot.vehicle.selection" + suffix),
               let garage = try? JSONDecoder().decode(NinebotVehicleSelection.self, from: data) {
                let menu = ChoiceMenu(items: [CWL("未选车辆")] + garage.vehicles.map(\.name))
                let ids = [""] + garage.vehicles.map { $0.id.uuidString }
                menu.selectedSegmentIndex = ids.firstIndex(of: draft.snapshot.ninebotSelections[suffix] ?? "") ?? 0
                menu.addAction(UIAction { [weak self, weak menu] _ in
                    guard let self, let menu, ids.indices.contains(menu.selectedSegmentIndex) else { return }
                    self.editDetachedConnection(draft.token) { $0.ninebotSelections[suffix] = ids[menu.selectedSegmentIndex] }
                }, for: .valueChanged)
                rows.append(.control(CWL("已保存的车辆"), menu))
            }
        case .tailing: rows.append(text("tailingAddress", "192.168.1.1"))
        case .tailingSeven: rows.append(text("tailingSevenAddress"))
        case .cfmoto5, .cfmoto62: rows.append(text("cfmotoAddress", "192.168.0.1"))
        case .zxmoto820r: rows.append(text("eylinkAddress", "192.168.43.1"))
        case .zxmoto25, .zxmoto26:
            let key = "zxmoto.\(mode.rawValue)"
            rows += [text(key + ".address", mode.zxmotoPresetAddress ?? ""), text(key + ".port", "11111", title: CWL("镜像端口"))]
        default:
            if mode.zeehoProfile != nil {
                let automaticKey = mode == .zeehoSEPlus ? "zeehoSEPlusAutomaticAddress" : "zeeho62AutomaticAddress"
                let supportsAutomatic = mode != .qjSaisai450 && mode != .zeehoAE5i
                if supportsAutomatic { rows.append(toggle(CWL("自动查找车机 IP"), key: automaticKey, fallback: true)) }
                if mode == .zeehoAE5i || (supportsAutomatic && (values[automaticKey] as? Bool ?? true)) {
                    rows.append(.info(address, CWL("连接时自动匹配，结果见日志"), icon: ConnectionItemIcon.field))
                } else {
                    rows.append(text(mode == .qjSaisai450 ? "qjZeehoAddress" : mode == .zeehoSEPlus ? "zeehoSEPlusAddress" : "zeehoAddress", "192.168.0.1"))
                }
            } else if let profile = mode.motorcycleProfile {
                let key = "motorcycleIP-" + profile.rawValue
                rows.append(text(key, profile.defaultAddress))
                if profile.usesEryaPorts {
                    rows += [text(key + "-videoPort", "11111", title: CWL("画面 TCP 端口")), text(key + "-controlPort", "11113", title: CWL("控制 TCP 端口"))]
                }
            }
        }
        if mode == .automotiveEasyConn {
            rows.append(.control(CWL("车机 Wi-Fi 自动启动（实验）"), icon: ("bolt.circle", .systemBlue),
                detachedChoice(draft, key: AutomotiveEasyConnAdapter.autoStartKey, items: [CWL("关闭"), CWL("仅已绑定车机（前台）")], values: [false,true], fallback: false)))
        }
        if supportsInstrumentAutoStart(for: mode) {
            rows.append(toggle(CWL("车机自动启动（实验）"), key: "experimentalInstrumentAutoStart"))
        }
        return rows
    }

    private func detachedOutputPage(_ token: UUID) -> SettingsPageController {
        page(CWL("连接与输出")) { [unowned self] in
            guard let draft = detachedConnectionDraft, draft.token == token else { return [] }
            let context = detachedOutputContext(draft.snapshot)
            return [SettingsSection(profileModeTitle(for: draft.snapshot), detachedOutputRows(draft, mode: context.mode, preset: context.preset, local: context.local))]
        }
    }

    // Explicit device operations are not part of a connection draft. They
    // keep their original device/Keychain implementations and require idle.
    private func protectedDevicePage(_ title: String, make: () -> UIViewController) -> UIViewController {
        guard canRestoreConnectionProfile else {
            return page(title) { [unowned self] in [SettingsSection(footer: self.profileMessage(DerPlayProfileError.unavailable), [])] }
        }
        return make()
    }

    private func currentDeviceManagementPage() -> SettingsPageController {
        page(CWL("当前设备管理")) { [unowned self] in
            var rows: [SettingsRow] = [
                .page(CWL("管理 Wi-Fi 凭证"), icon: ConnectionItemIcon.wifi) { [unowned self] in self.protectedDevicePage(CWL("Wi-Fi 网络")) { self.wifiListPage(referenceOnly: true) } },
                .page(CWL("实际画布校准"), icon: ConnectionItemIcon.canvas) { [unowned self] in self.protectedDevicePage(CWL("自由画布")) { self.viewAreaPage(calibrationOnly: self.modeControl.selectedSegmentIndex == 1) } },
                .page(CWL("车机设备操作"), icon: ("slider.horizontal.3", .systemGray)) { [unowned self] in self.protectedDevicePage(self.connectionOutputPageTitle) { self.modeControl.selectedSegmentIndex == 1 ? self.deviceOutputOperationsPage() : self.headUnitPage() } }
            ]
            if supportsNinebotVehicle {
                rows.append(.page(CWL("车辆配对"), icon: ("scooter", .systemBlue)) { [unowned self] in self.protectedDevicePage(CWL("车辆配对")) { self.ninebotVehiclePage() } })
            }
            if outputMode == .browser && videoOutputSwitch.isOn {
                rows.append(.page(CWL("HTTPS 设置"), icon: ("lock.shield", .systemBlue)) { [unowned self] in self.protectedDevicePage(CWL("HTTPS 设置")) { self.httpsSettingsPage() } })
            }
            if permitsLegacyHandlebar(for: outputMode) {
                if modeControl.selectedSegmentIndex == 1 {
                    if outputMode != .zeehoAE6 {
                        rows.append(.page(CWL("系统音量"), icon: ("speaker.wave.2", .systemBlue)) { [unowned self] in self.protectedDevicePage(CWL("系统音量")) { self.handlebarDeviceVolumePage() } })
                    }
                } else {
                    rows.append(.page(CWL("车辆按键"), icon: ("gamecontroller", .systemBlue)) { [unowned self] in self.protectedDevicePage(CWL("车辆按键")) { self.handlebarPage() } })
                }
            }
            if isLocalCarPlayOnly || outputMode.isDedicatedBMSMode {
                rows.append(.page(CWL("电池与 BMS"), icon: ("battery.100", .systemGreen)) { [unowned self] in self.protectedDevicePage(CWL("电池与 BMS")) { self.antBMS.settingsPage(extraDisplayRow: self.supportsProjectionBatteryDisplay ? self.projectionBatteryDisplayRow() : nil) } })
            }
            return [SettingsSection(footer: CWL("这里操作当前真实设备及共享记录，不属于编辑草稿。请先停止 CarPlay 并取消待生效配置。"), rows)]
        }
    }

    private func detachedNetworkPage(_ token: UUID) -> SettingsPageController {
        page(CWL("Wi-Fi 网络")) { [unowned self] in
            guard let draft = detachedConnectionDraft, draft.token == token else { return [] }
            guard let presets = WiFiPresetStore.inspectionPresets() else { return [SettingsSection(footer: profileMessage(DerPlayProfileError.invalid), [])] }
            var rows = presets.map { preset -> SettingsRow in
                let network = DerPlayConnectionSnapshot.Network(ssid: preset.ssid, channel: preset.channel, isOpen: preset.isOpen)
                var row = SettingsRow.action(preset.ssid, icon: ConnectionItemIcon.wifi) { [weak self] in
                    self?.editDetachedConnection(token, reload: false) { $0.network = network }
                    self?.settingsNavigation?.popViewController(animated: true)
                }
                row.checked = { draft.snapshot.network == network }
                return row
            }
            rows.append(.page(CWL("管理 Wi-Fi 凭证"), icon: ("lock.shield", .systemBlue)) { [unowned self] in
                self.protectedDevicePage(CWL("Wi-Fi 网络")) { self.wifiListPage(referenceOnly: true) }
            })
            return [SettingsSection(footer: CWL("这里只选择已有 Wi-Fi；密码与网络记录仍由原网络管理维护。"), rows)]
        }
    }

    private func stageDetachedConnection(_ token: UUID) {
        // Commit any visible text/port editor into the draft before freezing it.
        settingsNavigation?.view.endEditing(true)
        guard let draft = detachedConnectionDraft, draft.token == token, connectionRefreshRecovery == nil, canStageWholeConnection, pendingWiFiEdits.isEmpty else { return }
        confirmProfileChange(CWL("设为待生效连接"), message: CWL("将替换现有待生效配置；只有手动刷新或启动 CarPlay 才会应用。")) { [weak self] in
            guard let self, self.detachedConnectionDraft?.token == token,
                  self.detachedConnectionDraft?.target == draft.target,
                  self.settingsNavigation?.topViewController === self.connectionEditor,
                  self.connectionRefreshRecovery == nil, self.canStageWholeConnection, self.pendingWiFiEdits.isEmpty else { throw DerPlayProfileError.unavailable }
            let target = draft.target
            try self.validateConnectionProfileReferences(target.snapshot)
            self.pendingConnectionSettings.clear()
            self.pendingConnectionSettings.stage("wholeConnection", current: Optional<DerPlayConnectionTarget>.none, value: Optional(target)) { _ in }
            self.pendingSettingsChanged()
        }
    }

    private func detachedConnectionSections(_ draft: DerPlayConnectionDraft) -> [SettingsSection] {
        let values = (try? draft.snapshot.decodedValues()) ?? [:]
        let (mode, preset, local) = detachedOutputContext(draft.snapshot)
        let generic = mode.motorcycleProfile?.usesGenericEasyConnMedia == true || mode == .automotiveEasyConn
        let shared = preset == nil && (mode == .browser || mode == .carLife || mode == .carLinkDirect || generic)
        let title = (try? connectionProfiles.load())?.profiles.first { $0.id == draft.profileID }?.name ?? CWL("未保存的连接")
        let networkRows: [SettingsRow] = [
            .page(CWL("互联模式"), icon: ("DerPlayInterconnectWirelessCar", .systemBlue), detail: { [unowned self] in self.profileModeTitle(for: draft.snapshot) }) { [unowned self] in self.interconnectPage() },
            .page(CWL("Wi-Fi 网络"), icon: ConnectionItemIcon.wifi, detail: { draft.snapshot.network?.ssid ?? CWL("未选择") }) { [unowned self] in self.detachedNetworkPage(draft.token) }
        ]
        var picture: [SettingsRow] = []
        if !local {
            let audioKey = preset.map { "carPlayPresetAudioChannel.\($0.id)" } ?? (mode.usesInstrumentWiFi ? "carPlayInstrumentAudioChannel.\(mode.rawValue)" : "unifiedCarPlayAudioChannelEnabled")
            let audioDefault = mode == .automotiveEasyConn ? (values["unifiedCarPlayAudioChannelEnabled"] as? Bool ?? true) : true
            picture.append(.control(CWL("原生音频"), icon: ("speaker.wave.2", .systemBlue), detachedSwitch(draft, key: audioKey, fallback: audioDefault)))
        }
        if shared {
            let preference = sharedRasterPreference(for: mode)
            if let preference, let stored = values[preference.key] as? Int, stored != preference.automaticValue {
                let dimensions: (width: Int, height: Int)? = mode == .automotiveEasyConn
                    ? AutomotiveEasyConnAdapter.Canvas(rawValue: stored)?.dimensions
                    : EasyConnGenericCanvas(rawValue: stored)?.dimensions
                if let dimensions {
                    picture.append(.info(CWL("旧版固定画布"), "\(dimensions.width)×\(dimensions.height)"))
                    picture.append(.action(CWL("使用通用画面设置"), icon: ("arrow.uturn.backward", .systemBlue)) { [weak self] in
                        self?.editDetachedConnection(draft.token) { try $0.retireLegacyRaster(preference) }
                    })
                }
            }
            picture.append(.control(CWL("画质"), icon: ConnectionItemIcon.quality, detachedChoice(draft, key: "displayResolutionTier", items: [CWL("低清"), CWL("标清"), CWL("高清")], values: [0,1,2], fallback: 1) {
                try $0.retireLegacyRaster(preference)
            }))
            if mode == .browser {
                picture.append(.control(CWL("编码"), icon: ConnectionItemIcon.codec, detachedChoice(draft, key: "videoCodec", items: [CWL("自动"), "H.264", "H.265"], values: ["auto","h264","h265"], fallback: "auto")))
            } else { picture.append(.info(CWL("编码"), "H.264", icon: ConnectionItemIcon.codec)) }
            if mode == .carLinkDirect { picture.append(.info(CWL("帧率"), CWL("最高 30 FPS"), icon: ConnectionItemIcon.frameRate)) }
            else {
                let key = mode == .automotiveEasyConn ? "derplay.automotiveEasyConn.maxFPS" : generic ? "derplay.genericEasyConn.maxFPS" : "displayMaxFPS"
                picture.append(.control(CWL("帧率"), icon: ConnectionItemIcon.frameRate, detachedChoice(draft, key: key, items: [CWL("自动"), "30 FPS", "60 FPS"], values: [0,30,60], fallback: 0)))
            }
        } else {
            // Do not derive a dedicated instrument's fixed raster from another session.
            picture.append(.info(CWL("车机画面"), CWL("沿用所选车型的原有协议设置")))
            // The existing compatibility/automatic EasyConn entries keep their
            // explicit initial-canvas selector; do not promote them to shared media.
            if preset == nil, let profile = mode.motorcycleProfile, profile.isGenericEasyConn, !profile.usesGenericEasyConnMedia {
                picture.append(.control(CWL("初始 CarPlay 画布"), icon: ConnectionItemIcon.canvas,
                    detachedChoice(draft, key: "derplay.genericEasyConn.canvas.\(mode.rawValue)", items: EasyConnGenericCanvas.allCases.map(\.title), values: EasyConnGenericCanvas.allCases.map(\.rawValue), fallback: EasyConnGenericCanvas.autoMatch.rawValue)))
            }
        }
        if mode == .zeehoAE4i || mode == .zeehoAE6 || mode == .zeehoAE3 {
            picture.append(.control(CWL("车机目标帧率"), icon: ConnectionItemIcon.frameRate, detachedChoice(draft, key: "zeehoAE4iFrameRate", items: ZeehoFrameRate.allCases.map(\.title), values: ZeehoFrameRate.allCases.map(\.rawValue), fallback: 25)))
            picture.append(.control(CWL("编码码率"), icon: ("speedometer", .systemOrange), detachedChoice(draft, key: "zeehoAE4iBitrate", items: ZeehoBitrate.allCases.map(\.title), values: ZeehoBitrate.allCases.map(\.rawValue), fallback: 0)))
            picture.append(.control(CWL("编码档位"), icon: ("film", .systemIndigo), detachedChoice(draft, key: "zeehoAE4iEncodeProfile", items: ZeehoEncodeProfile.allCases.map(\.title), values: ZeehoEncodeProfile.allCases.map(\.rawValue), fallback: 0)))
        }
        if mode == .zeehoSEPlus {
            picture.append(.control(CWL("车机目标帧率"), icon: ConnectionItemIcon.frameRate, detachedChoice(draft, key: "zeehoSEPlusFrameRate", items: ZeehoFrameRate.allCases.map(\.title), values: ZeehoFrameRate.allCases.map(\.rawValue), fallback: 30)))
            picture.append(.control(CWL("CarPlay 画面"), icon: ConnectionItemIcon.canvas, detachedChoice(draft, key: "zeehoSEPlusCanvas", items: ZeehoCanvas.allCases.map(\.title), values: ZeehoCanvas.allCases.map(\.rawValue), fallback: 0)))
            picture.append(.control(CWL("视频发送方式"), icon: ("film", .systemIndigo), detachedChoice(draft, key: "zeehoSEPlusVideoMode", items: ZeehoVideoMode.allCases.map(\.title), values: ZeehoVideoMode.allCases.map(\.rawValue), fallback: 0)))
        }
        if !local { picture.append(.control(CWL("副屏地图"), icon: ConnectionItemIcon.map, detachedSwitch(draft, key: "browserInstrumentMap", fallback: false))) }
        picture.append(.page(CWL("自由画布"), icon: ("rectangle.inset.filled", .systemIndigo)) { [unowned self] in
            self.detachedCanvasPage(draft.token, mode: mode, shared: shared)
        })
        let connection = detachedOutputRows(draft, mode: mode, preset: preset, local: local)
        picture.append(.page(CWL("车辆设置"), icon: vehicleSettingsIcon) { [unowned self] in self.detachedVehiclePage(draft.token) })
        if permitsLegacyHandlebar(for: mode) {
            picture.append(.page(CWL("车辆按键"), icon: ("gamecontroller", .systemBlue)) { [unowned self] in self.detachedHandlebarPage(draft.token) })
        }
        let stage = SettingsRow.action(CWL("设为待生效连接"), icon: ("arrow.triangle.2.circlepath", .systemBlue)) { [weak self] in self?.stageDetachedConnection(draft.token) }.enabledWhen { [weak self] in self?.connectionRefreshRecovery == nil && self?.canStageWholeConnection == true && self?.pendingWiFiEdits.isEmpty == true }
        var actions = [stage]
        if draft.isDirty {
            actions.append(.action(CWL("放弃草稿修改"), icon: ("trash", .systemGray)) { [weak self] in
                guard let self, self.detachedConnectionDraft?.token == draft.token else { return }
                self.confirmProfileChange(CWL("放弃草稿修改"), message: CWL("已保存连接、待生效配置和运行会话不会改变。"), destructive: true) { [weak self] in
                    guard let self, self.detachedConnectionDraft?.token == draft.token else { throw DerPlayProfileError.unavailable }
                    if let entry = self.connectionDraftEntry { self.connectionDraftCache.discard(entry) }
                    self.detachedConnectionDraft = .init(profileID: draft.profileID, snapshot: draft.baseline)
                }
            })
        }
        if !pendingConnectionSettings.isEmpty {
            actions.append(.action(CWL("取消待应用的修改"), icon: ("arrow.uturn.backward", .systemGray)) { [weak self] in
                guard let self, self.pendingSettingsRefreshID == nil else { return }
                self.confirmProfileChange(CWL("取消待应用的修改"), message: CWL("编辑草稿和已保存连接不会被删除。")) { [weak self] in
                    guard let self, self.pendingSettingsRefreshID == nil else { throw DerPlayProfileError.unavailable }
                    self.pendingConnectionSettings.clear(); self.pendingSettingsChanged()
                }
            })
        }
        return [SettingsSection(title, networkRows), SettingsSection(CWL("CarPlay 设置"), picture),
                SettingsSection(CWL("连接与输出"), footer: CWL("凭证、配对及实时画布校准属于独立设备管理，不随草稿保存或应用。"), connection),
                SettingsSection(footer: CWL("保存只更新连接库；编辑不会改变待生效配置或当前运行会话。") + "\n" + CWL("未保存草稿在本次应用运行期间保留；重新进入可继续编辑，退出应用前请保存。"), actions)]
    }

    private func detachedVehiclePage(_ token: UUID) -> SettingsPageController {
        page(CWL("车辆设置")) { [unowned self] in
            guard let draft = detachedConnectionDraft, draft.token == token else { return [] }
            let icon = (try? draft.snapshot.decodedValues())?[Self.customVehicleIconKey] as? Data
            var rows: [SettingsRow] = [.field(CWL("车辆名称"), detachedText(draft, key: "receiverName", fallback: "DerPlay"))]
            if let icon, let image = UIImage(data: icon) {
                let view = UIImageView(image: image.withRenderingMode(.alwaysOriginal))
                view.contentMode = .scaleAspectFit
                view.heightAnchor.constraint(equalToConstant: 40).isActive = true
                rows.append(.view(view))
                rows.append(.action(CWL("恢复默认图标"), icon: ("arrow.counterclockwise", .systemGray)) { [weak self] in
                    self?.editDetachedConnection(token) { try $0.setDraftPreference(Self.customVehicleIconKey, nil) }
                })
            }
            rows.append(.action(CWL("从照片选择图标"), icon: ("photo", .systemBlue)) { [weak self] in
                guard let self, self.detachedConnectionDraft?.token == token, !self.importingVehicleIcon else { return }
                self.photoImportPurpose = .draftVehicleIcon(token)
                var configuration = PHPickerConfiguration(); configuration.filter = .images; configuration.selectionLimit = 1
                let picker = PHPickerViewController(configuration: configuration); picker.delegate = self
                (self.settingsNavigation ?? self).present(picker, animated: true)
            })
            return [SettingsSection(CWL("CarPlay 车辆图标"), rows)]
        }
    }

    private func detachedCanvasPage(_ token: UUID, mode: HeadUnitOutput, shared: Bool) -> SettingsPageController {
        page(CWL("自由画布")) { [unowned self] in
            guard let draft = detachedConnectionDraft, draft.token == token else { return [] }
            let values = (try? draft.snapshot.decodedValues()) ?? [:]
            let dockKey = "derplay.dockPosition.\(mode.rawValue)"
            var rows: [SettingsRow] = [.control(CWL("Dock 栏"), icon: ("rectangle.bottomthird.inset.filled", .systemIndigo), detachedChoice(draft, key: dockKey, items: DerPlayDockPosition.allCases.map { CWL($0.title) }, values: DerPlayDockPosition.allCases.map(\.rawValue), fallback: "automatic"))]
            if shared {
                let ratios = [CWL("预设比例")] + ReceiverConfiguration.aspectRatios.map(\.title)
                let menu = ChoiceMenu(items: [CWL("自动")] + ratios)
                menu.selectedSegmentIndex = values["displaySizeMode"] as? Int == 1 ? ((ratios.firstIndex(of: values["displayAspectRatio"] as? String ?? "") ?? 0) + 1) : 0
                menu.addAction(UIAction { [weak self, weak menu] _ in
                    guard let self, let menu, (0...ratios.count).contains(menu.selectedSegmentIndex) else { return }
                    self.editDetachedConnection(token) { snapshot in
                        let index = menu.selectedSegmentIndex
                        try snapshot.setDraftPreference("displaySizeMode", index == 0 ? 0 : 1)
                        if index > 0 { try snapshot.setDraftPreference("displayAspectRatio", ratios[index - 1]) }
                        try snapshot.retireLegacyRaster(self.sharedRasterPreference(for: mode))
                    }
                }, for: .valueChanged)
                rows.append(.control(CWL("画面比例"), icon: ConnectionItemIcon.ratio, menu))
            } else { rows.append(.info(CWL("画面比例"), CWL("自动"), icon: ConnectionItemIcon.ratio)) }
            if shared, UIDevice.current.userInterfaceIdiom == .pad {
                rows.append(.control(CWL("CarPlay 方向"), icon: ConnectionItemIcon.rotation, detachedChoice(draft, key: "portraitDisplay", items: [CWL("横屏"), CWL("竖屏")], values: [false,true], fallback: false)))
            }
            if mode == .carLife {
                rows.append(.control(CWL("画面旋转"), icon: ConnectionItemIcon.rotation, detachedChoice(draft, key: "derplay.carLife.canvasDirection", items: [CWL("自动"), CWL("横屏"), CWL("竖屏")], values: [0,1,2], fallback: 0)))
            } else { rows.append(.info(CWL("画面旋转"), CWL("自动"), icon: ConnectionItemIcon.rotation)) }
            return [SettingsSection(footer: CWL("实时画布和触摸边界须使用所选车机的真实尺寸，现有数据保持不变。"), rows)]
        }
    }

    private func connectionEditorPage() -> SettingsPageController {
        if detachedConnectionDraft == nil && modeControl.selectedSegmentIndex == 1 {
            do {
                let library = try connectionProfiles.load()
                let id = wholeConnectionTarget.map { $0.profileID } ?? library.activeID
                try openConnectionDraft(.current(id)) {
                    var snapshot = try captureConnectionEditorSnapshot()
                    // Inactive-mode values are editor metadata, not live defaults.
                    if wholeConnectionTarget == nil, let saved = library.profiles.first(where: { $0.id == id }) {
                        snapshot.modePreferences = saved.snapshot.modePreferences
                    }
                    return .init(profileID: id, snapshot: snapshot)
                }
            } catch { connectionDraftUnavailable = true }
        }
        let editor = rootSettingsPage(connectionOnly: true)
        connectionEditor = editor
        editor.onAppear = { [weak self] in self?.refreshConnectionEditorHeader() }
        refreshConnectionEditorHeader()
        return editor
    }

    private func refreshConnectionEditorHeader() {
        guard let editor = connectionEditor else { return }
        let profile = (try? connectionProfiles.load()).flatMap { editorProfile(in: $0) }
        let matches = profile.map { saved in (try? captureConnectionEditorSnapshot()).map { saved.snapshot.editorMatches($0) } ?? false } ?? false
        let dirty = !matches
        guard dirty, detachedConnectionDraft != nil else { editor.navigationItem.rightBarButtonItem = nil; return }
        if editor.navigationItem.rightBarButtonItem == nil {
            editor.navigationItem.rightBarButtonItem = UIBarButtonItem(title: CWL("保存"), image: nil, primaryAction: UIAction { [weak self] _ in self?.showConnectionSaveOptions() }, menu: nil)
        }
    }

    private func showConnectionSaveOptions() {
        guard let navigation = settingsNavigation, let editor = connectionEditor, navigation.topViewController === editor,
              navigation.presentedViewController == nil else { return }
        navigation.view.endEditing(true)
        guard canSaveConnectionEditor, (try? captureConnectionEditorSnapshot()) != nil else {
            profileAlert(CWL("保存"), CWL("部分待生效设置需先应用，再保存连接；不会自动刷新 CarPlay。"))
            return
        }
        guard let library = try? connectionProfiles.load() else {
            profileAlert(CWL("连接管理"), CWL("收藏数据无法读取，已保留原始数据。")); return
        }
        let editorToken = detachedConnectionDraft?.token
        let saveNew: () -> Void = { [weak self] in
            guard let self, self.detachedConnectionDraft?.token == editorToken else { return }
            self.promptProfileName(CWL("保存为新连接"), initial: self.detachedConnectionDraft.map { self.profileModeTitle(for: $0.snapshot) } ?? self.settingsOutputName) { [weak self] name in
                guard let self, self.detachedConnectionDraft?.token == editorToken else { throw DerPlayProfileError.unavailable }
                try self.saveEditorConnection(name: name)
            }
        }
        guard let active = editorProfile(in: library) else { saveNew(); return }
        let alert = UIAlertController(title: CWL("保存连接配置"), message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("更新「{1}」", [active.name]), style: .default) { [weak self] _ in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.performProfileChange {
                    guard let self, self.detachedConnectionDraft?.token == editorToken else { throw DerPlayProfileError.unavailable }
                    try self.saveEditorConnection(update: active.id)
                }
            }
        })
        alert.addAction(UIAlertAction(title: CWL("保存为新连接"), style: .default) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: saveNew)
        })
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        navigation.present(alert, animated: true)
    }

    private func profileModeTitle(for snapshot: DerPlayConnectionSnapshot) -> String {
        let values = (try? snapshot.decodedValues()) ?? [:]
        if let presetID = values["importedVehiclePresetID"] as? String,
           let preset = vehiclePresets.first(where: { $0.id == presetID }) {
            return preset.preset.displayName
        }
        let choice = draftOutputChoice(snapshot)
        if let raw = choice.rawMode, let output = HeadUnitOutput(rawValue: raw) {
            return output == .browser && !choice.browser ? CWL("本机 CarPlay") : output.title
        }
        return CWL("互联模式")
    }

    private func profileNetworkTitle(for snapshot: DerPlayConnectionSnapshot) -> String {
        guard let ssid = snapshot.network?.ssid, !ssid.isEmpty else { return CWL("Wi-Fi 未保存") }
        return ssid
    }

    private func profileOutputSummary(for profile: DerPlayConnectionProfile) -> String {
        let parts = profile.summary
            .components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let index = parts.firstIndex(where: { $0.contains("×") }) {
            return parts[index...].joined(separator: " · ")
        }
        return parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : "— × — · — · — FPS"
    }

    private func profileRowSubtitle(for profile: DerPlayConnectionProfile) -> NSAttributedString {
        let isTarget = wholeConnectionTarget.map { $0.profileID == profile.id && $0.snapshot.editorMatches(profile.snapshot) } ?? false
        let modeLine = profileModeTitle(for: profile.snapshot) + " · " + profileNetworkTitle(for: profile.snapshot) + (isTarget ? " · " + CWL("待生效") : "")
        let outputLine = profileOutputSummary(for: profile)
        let subtitle = NSMutableAttributedString(string: "")
        let lineStyle = NSMutableParagraphStyle()
        lineStyle.lineSpacing = 2
        lineStyle.paragraphSpacing = 3
        subtitle.append(NSAttributedString(string: modeLine + "\n", attributes: [
            .font: UIFont.preferredFont(forTextStyle: .subheadline),
            .foregroundColor: UIColor.secondaryLabel,
            .paragraphStyle: lineStyle
        ]))
        subtitle.append(NSAttributedString(string: outputLine, attributes: [
            .font: UIFont.preferredFont(forTextStyle: .footnote),
            .foregroundColor: UIColor.tertiaryLabel,
            .paragraphStyle: lineStyle
        ]))
        return subtitle
    }

    private func interconnectBrandGroups() -> [(String, (String, UIColor), [HeadUnitOutput])] {
        let brands: [(String, (String, UIColor), [HeadUnitOutput])] = [
                ("九号", ("DerPlayBrandNinebot", .systemBlue), [.ninebot43, .ninebot, .ninebotSeven]),
                ("台铃", ("DerPlayBrandTailing", .systemRed), [.tailing, .tailingSeven]),
                ("极核", ("DerPlayBrandZeeho", .systemOrange), [.zeeho, .zeehoAE5i, .zeehoSEPlus, .zeehoAE2, .zeehoAE4i, .zeehoAE6, .zeehoAE3]),
                ("春风", ("DerPlayBrandCfmoto", .systemPurple), [.cfmoto5, .cfmoto62, .cfmoto700MT, .cfmoto800MT, .cfmoto800MTX, .cfmoto675SRR, .cfmoto500SR, .cfmoto450MT, .cfmoto450NK, .cfmoto675NK, .cfmoto800NKAdvanced]),
                ("首驱", ("DerPlayBrandShouqu", .systemOrange), [.shouqu, .shouqu5, .shouqu5JPEG, .shouqu62]),
                ("本田", ("DerPlayBrandHonda", .systemOrange), [.ns150la, .sundiroNS125LA, .ns150gx25, .wuyangNWG150, .nwt150Pro2025, .wuyangNWF150]),
                ("高金", ("DerPlayBrandGaokin", .systemOrange), [.storr500]),
                ("赛科龙", ("DerPlayBrandCyclone", .systemOrange), [.zongshenRT150E]),
                ("豪爵", ("DerPlayBrandHaojue", .systemOrange), [.ufr150vvl]),
                ("张雪", ("DerPlayBrandZhangxue", .systemOrange), [.zxmoto820r, .zxmoto25, .zxmoto26]),
                ("贝纳利", ("DerPlayBrandBenelli", .systemOrange), [.benelli552X2024, .benelli552X2024Test2, .benelli552X2025, .benelli552X2026, .benelliTRK]),
                ("无极", ("DerPlayBrandVoge", .systemOrange), [.vogeDS800X, .vogeSR150C, .voge250RR, .vogeDS625X]),
                ("升仕", ("DerPlayBrandZontes", .systemOrange), [.zontes150D, .zontes368E, .zontes368G, .zontes703RR]),
                ("钱江", ("DerPlayBrandQJMotor", .systemOrange), [.qjSRT550, .qjSaisai450, .qjSaisai600RS]),
                ("凯越", ("DerPlayBrandKove", .systemOrange), [.kove625X, .kove450Rally, .kove800X, .kove650, .kove800XEasyConn, .kove800XTravel24, .kove450R, .kove450RR, .kove450RRHighPerf, .kove450RRManIsland2, .kove800XHard]),
                ("莫里尼", ("DerPlayBrandMorini", .systemOrange), [.moriniXCape1200])
            ]
        return brands
    }

    private func connectionProfileIcon(_ snapshot: DerPlayConnectionSnapshot) -> (String, UIColor) {
        guard let values = try? snapshot.decodedValues(), values["importedVehiclePresetID"] == nil,
              let raw = values["headUnitOutputV2"] as? Int ?? values["headUnitOutput"] as? Int,
              let mode = HeadUnitOutput(rawValue: raw) else { return ("scooter", .systemBlue) }
        switch mode {
        case .browser: return ((values["videoOutputEnabled"] as? Bool ?? false) ? "DerPlayModeSafari" : "DerPlayModeLocal", .systemGray)
        case .carLife: return ("DerPlayBrandCarLife", .systemGray)
        case .carLinkDirect: return ("DerPlayBrandCarlink", .systemGray)
        case .automotiveEasyConn: return ("DerPlayBrandEasyConnection", .systemGray)
        default: return interconnectBrandGroups().first(where: { $0.2.contains(mode) })?.1 ?? ("scooter", .systemOrange)
        }
    }

    private func connectionProfileRow(_ profile: DerPlayConnectionProfile, checked: Bool = false) -> SettingsRow {
        var row = SettingsRow.action(profile.name, icon: connectionProfileIcon(profile.snapshot)) { [weak self] in
            self?.openSavedConnection(profile.id)
        }
        row.attributedSubtitle = { [weak self] in
            guard let self else { return nil }
            return self.profileRowSubtitle(for: profile)
        }
        row.checked = { checked }
        row.onContextMenu = { [weak self] in
            UIMenu(children: [
                UIAction(title: CWL("重命名"), image: UIImage(systemName: "pencil")) { _ in self?.promptProfileName(CWL("重命名"), initial: profile.name) { [weak self] name in try self?.connectionProfiles.rename(profile.id, name: name) } },
                UIAction(title: CWL("复制配置"), image: UIImage(systemName: "plus.square.on.square")) { _ in self?.promptProfileName(CWL("复制配置"), initial: profile.name + " " + CWL("副本")) { [weak self] name in
                    guard let self, let latest = try self.connectionProfiles.load().profiles.first(where: { $0.id == profile.id }) else { throw DerPlayProfileError.missing }
                    try self.connectionProfiles.add(name: name, summary: latest.summary, snapshot: latest.snapshot)
                } },
                UIAction(title: CWL("删除"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    self?.confirmProfileChange(CWL("删除连接"), message: CWL("只删除收藏，不删除网络、车辆或凭证。"), destructive: true) { [weak self] in
                        guard let self else { return }
                        try self.connectionProfiles.remove(profile.id)
                        self.connectionDraftCache.removeProfile(profile.id)
                    }
                }
            ])
        }
        return row
    }

    private func profileMessage(_ error: Error) -> String {
        switch error as? DerPlayProfileError {
        case .duplicate: return CWL("名称已存在，请使用其他名称。")
        case .missing: return CWL("关联的网络、屏幕或车辆记录已删除，请重新配置后保存。")
        case .unavailable: return CWL("当前连接或设备状态不允许恢复配置。请停止连接并结束配对后重试。")
        default: return CWL("配置数据无效或版本不兼容。未覆盖原收藏。")
        }
    }

    private func profileAlert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("好"), style: .default))
        settingsNavigation?.present(alert, animated: true)
    }

    private func performProfileChange(_ action: () throws -> Void) {
        do { try action() }
        catch { profileAlert(CWL("连接管理"), profileMessage(error)) }
        refreshConnectionProfilePresentation()
        (settingsNavigation?.topViewController as? SettingsPageController)?.reload()
    }

    private func promptProfileName(_ title: String, initial: String, action: @escaping (String) throws -> Void) {
        let alert = UIAlertController(title: title, message: CWL("名称将显示在主页顶部。"), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = initial; field.placeholder = CWL("配置名称"); field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: CWL("保存"), style: .default) { [weak self, weak alert] _ in
            guard let self, let name = alert?.textFields?.first?.text else { return }
            // UIKit is dismissing the input alert; present any validation error on the next turn.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.performProfileChange { try action(name) } }
        })
        settingsNavigation?.present(alert, animated: true)
    }

    private func confirmProfileChange(_ title: String, message: String, destructive: Bool = false, action: @escaping () throws -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: CWL("确认"), style: destructive ? .destructive : .default) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.performProfileChange(action) }
        })
        settingsNavigation?.present(alert, animated: true)
    }

    private func openConnectionProfiles() {
        guard activeWiFiForm == nil, presentedViewController == nil,
              fullscreenContainer == nil, !physicalSafeArea.isCalibrating else { return }
        if let navigation = settingsNavigation as? DerPlayGlassNavigationController {
            guard navigation.parent === self, navigation.presentedViewController == nil,
                  navigation.transitionCoordinator == nil, connectionControlLayer?.acceptsPlaybackTap == true else { return }
            if profileNavigation === navigation && navigation.viewControllers.count == 1 { closeConnectionLayer(); return }
            navigation.view.endEditing(true)
            leaveConnectionDraft()
            connectionEditor = nil
            settingsLayerConnectionOnly = true
            let root = connectionProfilesPage()
            root.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.closeConnectionLayer() })
            profileNavigation = navigation
            navigation.setViewControllers([root], animated: false)
            return
        }
        if prepareConnectionLayer(profiles: true) { connectionControlLayer?.setExpanded(true) }
    }

    private func connectionProfilesPage() -> SettingsPageController {
        let list = page(CWL("连接管理")) { [unowned self] in
            guard let library = try? connectionProfiles.load() else {
                return [SettingsSection(footer: CWL("收藏数据无法读取，已保留原始数据。"), [])]
            }
            let create = SettingsRow.action(CWL("新建连接"), icon: ("plus", .systemBlue)) { [weak self] in self?.beginNewConnection() }
            let saved = library.profiles.map { profile in
                connectionProfileRow(profile, checked: library.activeID == profile.id)
            }
            let footer = CWL("点击连接进行选择及编辑，长按可重命名、复制或删除")
            var actions = [create]
            if failedConnectionRefreshTarget != nil {
                actions.append(.action(CWL("编辑上次刷新失败的连接"), icon: ("arrow.uturn.backward", .systemOrange)) { [weak self] in
                    self?.openFailedRefreshConnection()
                }.enabledWhen { [weak self] in self?.connectionRefreshRecovery == nil })
                actions.append(.action(CWL("丢弃上次刷新失败的配置"), icon: ("trash", .systemGray)) { [weak self] in
                    guard let self, self.connectionRefreshRecovery == nil else { return }
                    self.failedConnectionRefreshTarget = nil
                    self.connectionDraftCache.discard(.failedRefresh)
                    self.reloadVisibleSettings()
                })
            }
            return [SettingsSection(actions), SettingsSection(CWL("已保存的连接"), footer: footer, saved)]
        }
        list.onAppear = { [weak self, weak list] in
            guard let self, let list, self.settingsNavigation?.topViewController === list else { return }
            self.leaveConnectionDraft()
            self.connectionEditor = nil
        }
        return list
    }

    private func pushConnectionEditor() {
        guard let navigation = settingsNavigation, navigation.transitionCoordinator == nil else { return }
        navigation.pushViewController(connectionEditorPage(), animated: true)
    }

    private func openSavedConnection(_ id: UUID) {
        guard let navigation = settingsNavigation, navigation.transitionCoordinator == nil else { return }
        performProfileChange {
            guard let profile = try connectionProfiles.load().profiles.first(where: { $0.id == id }) else { throw DerPlayProfileError.missing }
            _ = try profile.snapshot.decodedValues()
            try openConnectionDraft(.saved(id)) { .init(profileID: id, snapshot: profile.snapshot) }
            pushConnectionEditor()
        }
    }

    private func beginNewConnection() {
        guard let navigation = settingsNavigation, navigation.transitionCoordinator == nil else { return }
        performProfileChange {
            let previous = try captureConnectionProfile()
            let draft = try previous.newConnectionDefaults(localOutput: HeadUnitOutput.browser.rawValue, standardTier: ProjectionConfigurationPolicy.ResolutionTier.standard.rawValue)
            try openConnectionDraft(.new) { .init(profileID: nil, snapshot: draft) }
            pushConnectionEditor()
        }
    }

    private func openFailedRefreshConnection() {
        guard connectionRefreshRecovery == nil, let target = failedConnectionRefreshTarget,
              let navigation = settingsNavigation, navigation.transitionCoordinator == nil else { return }
        performProfileChange {
            let library = try connectionProfiles.load()
            let id = library.profiles.first { $0.id == target.profileID && $0.snapshot.editorMatches(target.snapshot) }?.id
            // A cached edit belongs to this failed snapshot, never a different
            // later refresh that reused the transient entry.
            try openConnectionDraft(.failedRefresh, acceptingCache: {
                $0.profileID == id && $0.baseline.editorMatches(target.snapshot)
            }) { .init(profileID: id, snapshot: target.snapshot) }
            pushConnectionEditor()
        }
    }

    private func validateConnectionProfileReferences(_ snapshot: DerPlayConnectionSnapshot) throws {
        let values = try snapshot.decodedValues()
        if let mode = values["connectionMode"] as? Int {
            guard mode == modeControl.selectedSegmentIndex else { throw DerPlayProfileError.unavailable }
        }
        if let raw = values["headUnitOutputV2"] as? Int, raw != 2 {
            guard let output = HeadUnitOutput(rawValue: raw), HeadUnitOutput.menuOrder.contains(output.selectableOutput) || output == .declaredProtocol else { throw DerPlayProfileError.invalid }
        }
        if let id = values["importedVehiclePresetID"] as? String, !vehiclePresets.contains(where: { $0.id == id }) { throw DerPlayProfileError.missing }
        guard let networks = WiFiPresetStore.inspectionPresets() else { throw DerPlayProfileError.invalid }
        if let network = snapshot.network {
            guard let current = networks.first(where: { $0.ssid == network.ssid }) else { throw DerPlayProfileError.missing }
            // A saved reference cannot overwrite newer shared network metadata.
            guard current.channel == network.channel, current.isOpen == network.isOpen else { throw DerPlayProfileError.unavailable }
            if !network.isOpen {
                guard let password = try WiFiCredentials.password(for: network.ssid), !password.isEmpty else { throw DerPlayProfileError.unavailable }
            }
        } else if !networks.isEmpty { throw DerPlayProfileError.missing }
        for (suffix, id) in snapshot.ninebotSelections where !id.isEmpty {
            guard let data = UserDefaults.standard.data(forKey: "ninebot.vehicle.selection" + suffix),
                  let garage = try? JSONDecoder().decode(NinebotVehicleSelection.self, from: data),
                  garage.vehicles.contains(where: { $0.id.uuidString == id }) else { throw DerPlayProfileError.missing }
        }
        let http = values["videoOutputPort"] as? Int ?? 9888
        let https = values["secureVideoOutputPort"] as? Int ?? (http < 65535 ? http + 1 : 9889)
        guard http != https else { throw DerPlayProfileError.invalid }
        // Global HTTPS credential slots are shared, not copied or resurrected.
        if values["httpsMode"] as? Int == HTTPSConfiguration.Mode.duckDNS.rawValue,
           let domain = values["httpsDuckDomain"] as? String,
           !domain.isEmpty, HTTPSConfiguration.normalizedDomain(domain) == nil { throw DerPlayProfileError.invalid }
    }

    private func applyConnectionProfile(_ snapshot: DerPlayConnectionSnapshot) throws {
        let defaults = UserDefaults.standard
        let previousBMSID = defaults.string(forKey: "antBMSPeripheral")
        let previousBMSFamily = previousBMSID.flatMap { defaults.string(forKey: "bmsFamily." + $0) }
        let previousBMSEnabled = defaults.bool(forKey: "antBMSEnabled")
        try snapshot.apply(to: defaults)
        if let network = snapshot.network {
            // Metadata and credentials belong to shared device management.
            // Validation above rejects a stale reference instead of rewriting it.
            WiFiPresetStore.select(network.ssid)
            defaults.set(network.ssid, forKey: "wifiSSID")
            defaults.set(Int(network.channel), forKey: "wifiChannel")
        }
        // Modify only the chosen ID in existing garages. Pairing records and
        // Keychain keys remain authoritative and are never copied/deleted.
        for (suffix, value) in snapshot.ninebotSelections {
            let id = UUID(uuidString: value)
            if let vehicle = ninebotVehicle, vehicle.profileSuffix == suffix {
                if vehicle.garage.selectedID != id { vehicle.selectVehicle(id) }
                guard vehicle.garage.selectedID == id else { throw DerPlayProfileError.unavailable }
            } else {
                let key = "ninebot.vehicle.selection" + suffix
                if let data = defaults.data(forKey: key) {
                    var garage = try JSONDecoder().decode(NinebotVehicleSelection.self, from: data)
                    garage.select(id)
                    guard garage.selectedID == id else { throw DerPlayProfileError.missing }
                    defaults.set(try JSONEncoder().encode(garage), forKey: key)
                } else if id != nil { throw DerPlayProfileError.missing }
            }
        }
        // Rehydrate the original controls without registering a second set of targets.
        nameField.text = defaults.string(forKey: "receiverName") ?? "DerPlay"
        bluetoothSetupSwitch.isOn = defaults.bool(forKey: "derplay.profile.bluetoothSetup")
        if let network = WiFiPresetStore.selected() { applyWiFiPreset(network) }
        else { ssidField.text = nil; passwordField.text = nil; passwordLoadedForSSID = nil; channelField.text = "36"; openNetworkSwitch.isOn = false }
        configureSettingsControls(installActions: false)
        if let mode = defaults.object(forKey: "connectionMode") as? Int, (0...2).contains(mode) {
            modeControl.selectedSegmentIndex = mode
        }
        antBMS.reloadConnectionPreferences(previousID: previousBMSID, previousFamily: previousBMSFamily, previousEnabled: previousBMSEnabled)
        modeChanged()

        updateVideoAspect()
        refreshNetworkSummary()
        refreshVideoOutputSummary()
        refreshDerPlayVehicleCard()
        refreshProjectionActivity(force: true)
        reloadVisibleSettings()
    }

    /// One stopped-only snapshot application path, shared by target and rollback.
    private func restoreConnectionTarget(_ target: DerPlayConnectionTarget) throws {
        guard !running, !waitingForNetwork, profileDeviceOperationsIdle else { throw DerPlayProfileError.unavailable }
        try validateConnectionProfileReferences(target.snapshot)
        let previousInstrumentAutoStart = UserDefaults.standard.bool(forKey: "experimentalInstrumentAutoStart")
        let previousAutomotiveAutoStart = automotiveAutoStartEnabled
        deviceAutoStart.invalidate()
        motorcycleScanGeneration += 1; motorcycleScanner?.stop(); motorcycleScanner = nil
        try withConnectionProfileRollback {
            try connectionProfiles.applyTarget(target, validate: validateConnectionProfileReferences, capture: captureConnectionProfile, apply: applyConnectionProfile)
        }
        // Match the old preference-change side effects only after the entire
        // transaction succeeds; failed restores must not clear suppression.
        if previousInstrumentAutoStart != UserDefaults.standard.bool(forKey: "experimentalInstrumentAutoStart") {
            deviceAutoStart.suppressInstrument(nil)
        }
        if previousAutomotiveAutoStart != automotiveAutoStartEnabled { deviceAutoStart.clearAutomotiveSuppression() }
        refreshConnectionProfilePresentation()
    }

    private func applyWholeConnectionTarget(_ target: DerPlayConnectionTarget, reportFailure: Bool = true) -> Bool {
        guard !running, !waitingForNetwork, canStageWholeConnection, wholeConnectionTarget == target else { return false }
        do {
            try restoreConnectionTarget(target)
            pendingConnectionSettings.clear()
            pendingSettingsChanged()
            return true
        } catch {
            if reportFailure { alert(CWL("刷新 CarPlay"), profileMessage(error)) }
            return false
        }
    }

    private func withConnectionProfileRollback(_ action: () throws -> Void) throws {
        // A failed application must also restore shared Wi-Fi metadata, not
        // just the selected preset. Keep this backup only in process memory.
        let defaults = UserDefaults.standard
        let familyKeys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("bmsFamily.") && DerPlayConnectionSnapshot.allows($0) }
        let wifiKeys = ["wifiPresets.v1", "selectedWiFiPreset", "wifiSSID", "wifiChannel"] + familyKeys
        let wifiBefore = Dictionary(uniqueKeysWithValues: wifiKeys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } })
        do { try action() } catch {
            for key in Set(wifiKeys).union(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("bmsFamily.") && DerPlayConnectionSnapshot.allows($0) }) {
                if let value = wifiBefore[key] { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            if let network = WiFiPresetStore.selected() { applyWiFiPreset(network) }
            throw error
        }
    }

    private func openConnectionLayer() { openConnectionProfiles() }

    private func openHomeSettings(connectionOnly: Bool) {
        guard activeWiFiForm == nil, !physicalSafeArea.isCalibrating, fullscreenContainer == nil,
              presentedViewController == nil else { return }
        if let navigation = settingsNavigation {
            guard navigation.parent === self, navigation.presentedViewController == nil,
                  navigation.transitionCoordinator == nil, connectionControlLayer?.acceptsPlaybackTap == true else { return }
            if profileNavigation !== navigation && settingsLayerConnectionOnly == connectionOnly { closeConnectionLayer() }
            else { switchSettingsRoot(connectionOnly: connectionOnly, navigation: navigation) }
        } else if prepareConnectionLayer(connectionOnly: connectionOnly) { connectionControlLayer?.setExpanded(true) }
    }

    private func switchSettingsRoot(connectionOnly: Bool, navigation: UINavigationController) {
        navigation.view.endEditing(true)
        profileNavigation = nil
        settingsLayerConnectionOnly = connectionOnly
        leaveConnectionDraft()
        connectionEditor = nil
        let root = connectionOnly ? connectionEditorPage() : rootSettingsPage(connectionOnly: false)
        root.overrideUserInterfaceStyle = .dark
        root.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.closeConnectionLayer() })
        navigation.setViewControllers([root], animated: false)
    }

    private func prepareConnectionLayer(connectionOnly: Bool = true, profiles: Bool = false) -> Bool {
        guard !physicalSafeArea.isCalibrating, settingsNavigation == nil, presentedViewController == nil,
              fullscreenContainer == nil, let layer = connectionControlLayer else { return false }
        view.endEditing(true)
        settingsLayerConnectionOnly = connectionOnly
        let root = profiles ? connectionProfilesPage() : (connectionOnly ? connectionEditorPage() : rootSettingsPage(connectionOnly: false))
        let navigation = derPlayShell.embedConnectionSettings(root: root, on: self, layer: layer) { [weak self] in
            self?.closeConnectionLayer()
        }
        settingsNavigation = navigation
        // All three roots share the same live card and scroll envelope.
        if profiles { profileNavigation = navigation }
        return true
    }

    private func closeConnectionLayer() {
        guard let navigation = settingsNavigation, navigation.parent === self,
              navigation.presentedViewController == nil, navigation.transitionCoordinator == nil else { return }
        navigation.view.endEditing(true)
        connectionControlLayer?.setExpanded(false)
    }

    private func finishConnectionLayer() {
        guard let navigation = settingsNavigation, navigation.parent === self else { return }
        derPlayShell.detachConnectionSettings(navigation, layer: connectionControlLayer)
        let detachedOnly = detachedConnectionDraft != nil || connectionDraftUnavailable || profileNavigation === navigation
        settingsNavigation = nil
        profileNavigation = nil
        connectionEditor = nil
        leaveConnectionDraft()
        if !detachedOnly { settingsDismissed() }
        else { refreshConnectionProfilePresentation() }
        if pendingFullscreenAfterConnectionClose {
            pendingFullscreenAfterConnectionClose = false
            if running, displayedVideo { showFullscreen() }
        }
    }

    fileprivate func settingsDismissed() {
        activeWiFiForm = nil
        wifiDraftPermissionCompletion = nil
        awaitingNetworkPermission = false
        view.endEditing(true)
        if connectionRefreshRecovery == nil && modeControl.selectedSegmentIndex != 1 {
            UserDefaults.standard.set(nameField.text ?? "DerPlay", forKey: "receiverName")
            saveHeadUnitOutput()
        }
        refreshNetworkSummary(); refreshVideoOutputSummary(); updateVideoAspect()
        updatePictureInPicturePolicy()
        refreshConnectionProfilePresentation()
    }

    private var editingLockedFooter: String? { running ? CWL("运行中可记录支持的配置；刷新 CarPlay 后修改生效。配对、证书及即时网络操作仍需停止连接。") : nil }
    private func page(_ title: String, _ build: @escaping () -> [SettingsSection]) -> SettingsPageController {
        SettingsPageController(title: title, build: build)
    }
    private func ninebotVehiclePage() -> UIViewController {
        guard let ninebotVehicle else { return modeControl.selectedSegmentIndex == 1 ? deviceOutputOperationsPage() : headUnitPage() }
        let controller = UIHostingController(rootView: NinebotVehiclePairingView(
            connection: ninebotVehicle, locked: running || waitingForNetwork
        ))
        controller.title = CWL("车辆配对")
        controller.navigationItem.largeTitleDisplayMode = .never
        return controller
    }
    private func ninebotVehicleLogPage() -> UIViewController {
        guard let ninebotVehicle else { return logPage() }
        let controller = UIHostingController(rootView: NinebotVehicleDiagnosticsLogView(
            connection: ninebotVehicle
        ))
        controller.title = CWL("九号蓝牙日志")
        controller.navigationItem.largeTitleDisplayMode = .never
        return controller
    }

    private func scanZeehoDashes() {
        guard !running, !waitingForNetwork, let presenter = settingsNavigation?.topViewController else { return }
        guard let local = ReceiverConfiguration.wifiIPv4Address() else {
            alert(CWL("未连接 Wi-Fi"), CWL("请先连接车机 Wi-Fi。"))
            return
        }
        let mode = outputMode
        updateZeehoStatus(CWL("正在通过 Bonjour 扫描车机…"))
        ZeehoDiscovery.shared.start(timeout: 4) { [weak self, weak presenter] results in
            guard let self, let presenter, self.settingsNavigation?.topViewController === presenter,
                  presenter.presentedViewController == nil, presenter.viewIfLoaded?.window != nil,
                  !self.running, !self.waitingForNetwork, self.outputMode == mode else { return }
            guard ReceiverConfiguration.wifiIPv4Address() == local else {
                self.updateZeehoStatus(CWL("网络已变化，请重新扫描。"))
                return
            }
            let dashes = TailingDiscovery.localDashes(results, localIP: local, port: TailingPorts.ios.announcement)
            self.updateZeehoStatus(dashes.isEmpty ? CWL("未发现车机，请确认已连接车机 Wi-Fi。") : CWL("扫描完成"))
            guard !dashes.isEmpty else { return }
            let sheet = UIAlertController(title: CWL("选择车机"), message: CWL("选择后将使用固定地址。"), preferredStyle: .actionSheet)
            for dash in dashes {
                sheet.addAction(UIAlertAction(title: "\(dash.serviceName)  \(dash.summary)", style: .default) { [weak self] _ in
                    guard let self, !self.running, !self.waitingForNetwork, self.outputMode == mode,
                          ReceiverConfiguration.wifiIPv4Address() == local else { return }
                    self.activeZeehoAddressField.text = dash.host
                    self.saveHeadUnitOutput()
                    let toggle = mode == .zeehoSEPlus ? self.zeehoSEPlusAutomaticSwitch : self.zeeho62AutomaticSwitch
                    toggle.setOn(false, animated: true)
                    self.updateZeehoStatus(CWL("已选择车机 ") + dash.host)
                    self.zeehoAutomaticAddressChanged()
                })
            }
            sheet.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
            }
            presenter.present(sheet, animated: true)
        }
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
                SettingsSection(CWL("1. 选择互联模式"), [
                    .spacedGuide(CWL("本机 CarPlay"), icon: ConnectionItemIcon.phone, CWL("在连接设置中选择本机 CarPlay，直接在当前 iPhone 上显示画面")),
                    .spacedGuide(CWL("浏览器"), icon: ("globe", .systemTeal), CWL("在连接设置中选择浏览器，通过其他设备的浏览器显示画面")),
                    .spacedGuide(CWL("车机"), icon: ("car.fill", .systemIndigo), CWL("在连接设置中选择车机支持的互联模式，打开车机上的互联软件"))
                ]),
                SettingsSection(CWL("2. 连接 Wi-Fi"), [
                    .spacedGuide(CWL("让 iPhone 加入 Wi-Fi"), icon: ConnectionItemIcon.wifi, CWL("本机模式加入任意网络即可运行。浏览器和车机加入相同网络运行。iPhone热点网络暂不支持"))
                ]),
                SettingsSection(CWL("3. 启动投屏"), [
                    .spacedGuide(CWL("启动 CarPlay"), icon: ("play.fill", .systemGreen), CWL("点击启动按钮，等待投屏连接完成"))
                ]),
                SettingsSection(CWL("4. 常见问题"), [
                    .spacedGuide(CWL("没有互联网可以投屏吗？"), icon: ConnectionItemIcon.wifi, CWL("可以，投屏本身无需互联网连接，但在线导航、音乐等服务可能需要互联网")),
                    .spacedGuide(CWL("媒体无声或麦克风无声"), icon: ("speaker.wave.2", .systemOrange), CWL("不支持CarPlay车载音频的设备，请在连接设置中关闭「原生音频」，使用iPhone或蓝牙播放声音")),
                    .spacedGuide(CWL("画面卡顿或声音卡顿怎么办？"), icon: ("gauge.with.dots.needle.67percent", .systemPurple), CWL("画面卡顿：请在「连接设置」中调整画质、帧率及编码方式。\n\n声音卡顿：请关闭「原生音频」，下拉打开 iPhone 控制中心，选择蓝牙设备播放声音")),
                    .spacedGuide(CWL("无法连接怎么办？"), icon: ("arrow.clockwise", .systemGreen), CWL("检查互联模式、Wi-Fi 网络和配置是否正确，重复启动，在「关于」中联系我反馈问题"))
                ])
            ]
        }
    }

    private func httpsHelpPage() -> SettingsPageController {
        page(CWL("HTTPS 低延迟")) {
            [
                SettingsSection(CWL("从 HTTP 接收页开始"), footer: CWL("在接收设备上打开 HTTP 接收页，点「配置 HTTPS」，再按页面步骤为该设备安装证书。"), []),
                SettingsSection(CWL("iPhone 和 iPad"), footer: CWL("下载描述文件后，在系统设置安装，再前往「通用 › 关于本机 › 证书信任设置」开启完全信任，最后打开 HTTPS 地址。"), []),
                SettingsSection("Android", footer: CWL("下载 Android 证书，按接收页指引在系统设置中安装为 CA 证书，再打开 HTTPS 地址。系统菜单名称随品牌而异。"), [])
            ]
        }
    }

    private var installedAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var canAutomaticallyCheckUpdates: Bool {
        UIApplication.shared.applicationState == .active && !running && !physicalSafeArea.isCalibrating
            && viewIfLoaded?.window != nil && presentedViewController == nil
            && connectionControlLayer?.isExpandedOrMoving != true
    }

    private func checkForUpdates(manual: Bool = true) {
        guard UIApplication.shared.applicationState == .active, !checkingForUpdates else { return }
        if !manual {
            guard canAutomaticallyCheckUpdates, AppUpdatePolicy().shouldCheck() else { return }
        }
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
                    guard self.settingsNavigation?.viewIfLoaded?.window != nil else { return }
                    AppUpdatePolicy().succeeded()
                    self.showVersionDetails(release, automatic: false)
                } else {
                    guard self.canAutomaticallyCheckUpdates else { return }
                    AppUpdatePolicy().succeeded()
                    if AppUpdatePolicy().shouldOffer(release, installedBuild: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0) {
                        self.showVersionDetails(release, automatic: true)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                AppUpdatePolicy().failed()
                if manual, self.settingsNavigation?.viewIfLoaded?.window != nil {
                    self.alert(CWL("暂无新版"), "")
                }
            }
        }
    }

    private func showVersionHistory() {
        let history = ReleaseHistoryView(installed: installedAppVersion, canDownload: { [weak self] in
            self?.running == false && UIApplication.shared.applicationState == .active
        })
        let controller = UIHostingController(rootView: NavigationStack {
            history.toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(CWL("完成")) { [weak self] in self?.updateSheet?.dismiss(animated: true) }
                }
            }
        })
        presentReleaseController(controller, automatic: false)
    }

    private func showVersionDetails(_ release: AppRelease, automatic: Bool) {
        let details = ReleaseDetailView(
            release: release, installed: installedAppVersion, latestTag: release.tag_name,
            canDownload: { [weak self] in
                self?.running == false && UIApplication.shared.applicationState == .active
            }, automatic: automatic, close: { [weak self] in
                self?.updateSheet?.dismiss(animated: true)
            })
        presentReleaseController(UIHostingController(rootView: NavigationStack { details }), automatic: automatic)
    }

    private func presentReleaseController(_ controller: UIViewController, automatic: Bool) {
        let presenter = settingsNavigation ?? self
        guard presenter.presentedViewController == nil else { return }
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [.large()]
        updateSheet = controller
        updateSheetAutomatic = automatic
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    // MARK: Root

    fileprivate func rootSettingsPage(connectionOnly: Bool = false) -> SettingsPageController {
        SettingsPageController(title: connectionOnly ? CWL("连接设置") : CWL("设置"),
                               balancesRootHeader: true) { [unowned self] in
            if connectionOnly {
                if let draft = detachedConnectionDraft { return detachedConnectionSections(draft) }
                if connectionDraftUnavailable || modeControl.selectedSegmentIndex == 1 {
                    var actions: [SettingsRow] = []
                    if !pendingConnectionSettings.isEmpty {
                        actions.append(.action(CWL("取消待应用的修改"), icon: ("arrow.uturn.backward", .systemGray)) { [weak self] in
                            guard let self, self.pendingSettingsRefreshID == nil else { return }
                            self.confirmProfileChange(CWL("取消待应用的修改"), message: CWL("编辑草稿和已保存连接不会被删除。")) { [weak self] in
                                guard let self, self.pendingSettingsRefreshID == nil else { throw DerPlayProfileError.unavailable }
                                self.pendingConnectionSettings.clear(); self.pendingSettingsChanged()
                            }
                        })
                    }
                    return [SettingsSection(footer: CWL("现有待生效设置含独立草稿无法迁移的操作。请先应用或取消，再重新打开连接设置。"), actions)]
                }
                // Non-CarPlay iPad receiving/sending roles retain their original controls.

                let selector = SettingsRow.page(CWL("互联模式"), icon: ("DerPlayInterconnectWirelessCar", .systemBlue), detail: { [unowned self] in
                    self.pendingOutputTitle
                }) { [unowned self] in self.interconnectPage() }
                let networkRows: [SettingsRow] = [selector,
                    .page(CWL("Wi-Fi 网络"), icon: ConnectionItemIcon.wifi, detail: { [unowned self] in
                        let title = self.pendingWiFiPreset?.ssid ?? CWL("未选择")
                        return self.pendingWiFiPreset != WiFiPresetStore.selected() || !self.pendingWiFiEdits.isEmpty ? title + " · " + CWL("待生效") : title
                    }) { [unowned self] in self.presetsPage() }
                ]
                let outputMode = settingsOutputMode
                let localOnly = settingsLocalOnly
                var carPlayRows: [SettingsRow] = []
                if !localOnly {
                    carPlayRows.append(.control(CWL("原生音频"), icon: ("speaker.wave.2", .systemBlue), self.carPlayAudioChannelSwitch()))
                }
                let pictureSections = displaySettingsSections()
                let pictureRows = pictureSections.flatMap(\.rows)
                carPlayRows.append(contentsOf: pictureRows)
                carPlayRows.append(.page(CWL("自由画布"), icon: ("rectangle.inset.filled", .systemIndigo)) { [unowned self] in self.viewAreaPage() })
                if !localOnly {
                    carPlayRows.append(.control(CWL("副屏地图"), icon: ConnectionItemIcon.map, pendingSwitch(browserMapSwitch)))
                }
                if !pendingConnectionSettings.isEmpty {
                    carPlayRows.append(.action(CWL("取消待应用的修改"), icon: ("arrow.uturn.backward", .systemGray), detail: { [weak self] in
                        self.map { String($0.pendingConnectionSettings.count) }
                    }) { [weak self] in
                        guard let self, self.pendingSettingsRefreshID == nil else { return }
                        self.pendingConnectionSettings.clear(); self.pendingSettingsChanged()
                    }.enabledWhen { [weak self] in self?.pendingSettingsRefreshID == nil })
                }
                carPlayRows.append(.page(CWL("车辆设置"), icon: vehicleSettingsIcon) { [unowned self] in self.vehiclePage() })
                if permitsLegacyHandlebar(for: outputMode) {
                    carPlayRows.append(.page(CWL("车辆按键"), icon: ("gamecontroller", .systemBlue)) { [unowned self] in self.handlebarPage() })
                }
                var upstreamNetwork: [SettingsRow] = []
                if !localOnly {
                    upstreamNetwork.append(.page(connectionOutputPageTitle, icon: ("slider.horizontal.3", .systemGray)) { [unowned self] in self.headUnitPage() })
                    if outputMode == .browser {
                        upstreamNetwork.append(.page(CWL("HTTPS 设置"), icon: ("lock.shield", .systemBlue)) { [unowned self] in self.httpsSettingsPage() })
                    }
                }
                if settingsSupportsNinebotVehicle {
                    upstreamNetwork.append(.page(CWL("车辆配对"), icon: ("scooter", .systemBlue), detail: { [unowned self] in
                        self.settingsOutputDiffers ? CWL("待生效") : (self.ninebotVehicle?.garage.selected?.name ?? CWL("未选车辆"))
                    }) { [unowned self] in self.settingsOutputDiffers ? self.pendingModeOperationPage(CWL("车辆配对")) : self.ninebotVehiclePage() })
                }
                // BMS configuration has one entry, separate from output-specific controls.
                let footers = [editingLockedFooter, localOnly ? nil : CWL("刷新 CarPlay 后切换。纯地图只影响外接画面，请在手机上操作。等待副屏或副屏断开时显示主屏。"), CWL("显示缩放请在原生 CarPlay 设置中调节智能显示缩放（如系统支持）。")].compactMap { $0 } + pictureSections.compactMap { $0.footer }
                var seenFooters = Set<String>()
                let carPlayFooter = footers.filter { !$0.isEmpty && seenFooters.insert($0).inserted }.joined(separator: "\n")
                let editorName = (try? connectionProfiles.load()).flatMap { editorProfile(in: $0) }?.name ?? CWL("未保存的连接")
                var sections = [SettingsSection(editorName, networkRows),
                    SettingsSection(CWL("CarPlay 设置"), footer: carPlayFooter.isEmpty ? nil : carPlayFooter, carPlayRows)]
                if !upstreamNetwork.isEmpty {
                    sections.append(SettingsSection(CWL("连接与输出"), upstreamNetwork))
                }
                if localOnly || outputMode.isDedicatedBMSMode {
                    sections.append(SettingsSection([batterySettingsRow()]))
                }
                if UIDevice.current.userInterfaceIdiom == .pad {
                    var padRows: [SettingsRow] = [.view(modeControl)]
                    if modeControl.selectedSegmentIndex == 0 {
                        padRows.append(.control(CWL("蓝牙引导"), icon: ("dot.radiowaves.right", .systemBlue), bluetoothSetupSwitch))
                    }
                    if modeControl.selectedSegmentIndex == 2 { padRows.append(.view(receiverPicker)) }
                    sections.append(SettingsSection(CWL("iPad 模式"), padRows))
                } else if modeControl.selectedSegmentIndex == 2 {
                    sections.append(SettingsSection([.view(receiverPicker)]))
                }
                return sections
            }
            let guideRows: [SettingsRow] = [
                .page(CWL("使用说明"), icon: ConnectionItemIcon.guide) { [unowned self] in self.usagePage() }
            ]
            let generalRows: [SettingsRow] = [
                .page(CWL("主题"), icon: ("photo.on.rectangle.angled", .systemPurple)) { [unowned self] in self.homeBackgroundPage() },
                .control(CWL("画中画"), icon: ("pip.fill", .systemPurple), pictureInPictureSwitch)
            ] + projectionActivitySettingsRow()
            let managementRows: [SettingsRow] = [
                .page(CWL("当前设备管理"), icon: ("gearshape.2", .systemGray)) { [unowned self] in self.currentDeviceManagementPage() },
                .page(CWL("MFi 证书管理"), icon: ("lock.shield", .systemGreen), detail: { [unowned self] in self.identity == nil ? CWL("未配置") : CWL("已载入") }) { [unowned self] in self.derPlayIdentityPage() },
                .page(CWL("关于"), icon: ("info.circle.fill", .systemGray)) { [unowned self] in self.aboutPage() }
            ]
            return [SettingsSection(guideRows), SettingsSection(generalRows), SettingsSection(managementRows)]
        }
    }

    // R518 checked list; selection writes the same upstream menu index and invokes its existing save callbacks.
    private func interconnectPage() -> SettingsPageController {
        page(CWL("互联模式")) { [unowned self] in
            let draftToken = self.detachedConnectionDraft?.token
            let selection = self.detachedConnectionDraft.map { self.draftOutputChoice($0.snapshot) } ?? self.pendingOutputChoice
            let editable = draftToken != nil || self.canEditNextConnectionSettings
            let select: (Int, Bool?) -> Void = { [weak self] index, browser in
                guard let self, editable, let navigation = self.settingsNavigation,
                      navigation.transitionCoordinator == nil, navigation.viewControllers.count > 1,
                      let choice = self.outputChoice(index: index, browser: browser) else { return }
                if let draftToken {
                    guard self.detachedConnectionDraft?.token == draftToken else { return }
                    self.editDetachedConnection(draftToken, reload: false) { snapshot in
                        let previous = self.draftOutputChoice(snapshot)
                        try snapshot.selectMode(from: DerPlayConnectionSnapshot.modeScope(rawMode: previous.rawMode, browser: previous.browser, presetID: previous.presetID),
                            to: DerPlayConnectionSnapshot.modeScope(rawMode: choice.rawMode, browser: choice.browser, presetID: choice.presetID),
                            rawMode: choice.rawMode ?? HeadUnitOutput.browser.rawValue, browser: choice.browser, presetID: choice.presetID)
                    }
                } else if self.canEditNextConnectionSettings && self.usesPendingConnectionSettings {
                    self.stageConnectionSetting("outputMode", current: self.liveOutputChoice, value: Optional(choice), priority: 100) { [weak self] value in
                        if let value { self?.applyOutputChoice(value) }
                    }
                } else if self.canEditNextConnectionSettings { self.applyOutputChoice(choice) }
                else { return }
                navigation.popViewController(animated: true)
            }
            func row(_ title: String, index: Int, browser: Bool? = nil, icon: (String, UIColor)) -> SettingsRow {
                let selected = selection == self.outputChoice(index: index, browser: browser)
                var row = SettingsRow.action(title, icon: icon) { select(index, browser) }
                row.checked = { selected }
                return row.enabledWhen { [weak self] in
                    if let draftToken { return self?.detachedConnectionDraft?.token == draftToken }
                    return self?.canEditNextConnectionSettings == true
                }
            }
            let browserIndex = HeadUnitOutput.browser.menuIndex
            let rows = [row(CWL("本机 CarPlay"), index: browserIndex, browser: false, icon: ("DerPlayModeLocal", .systemGray)),
                        row(HeadUnitOutput.browser.title, index: browserIndex, browser: true, icon: ("DerPlayModeSafari", .systemGray)),
                        row(HeadUnitOutput.carLinkDirect.title, index: HeadUnitOutput.carLinkDirect.menuIndex, icon: ("DerPlayBrandCarlink", .systemGray)),
                        row(HeadUnitOutput.carLife.title, index: HeadUnitOutput.carLife.menuIndex, icon: ("DerPlayBrandCarLife", .systemGray)),
                        row(HeadUnitOutput.automotiveEasyConn.title, index: HeadUnitOutput.automotiveEasyConn.menuIndex, icon: ("DerPlayBrandEasyConnection", .systemGray))]
            // Presentation only: explicit stable mode groups, never infer brands from localized titles.
            // Imported presets and future unclassified modes remain reachable as individual rows.
            let brands = self.interconnectBrandGroups()
            var emitted = Set<String>()
            var tiles: [ChoiceMenu] = []
            var otherRows: [SettingsRow] = []
            for mode in HeadUnitOutput.menuOrder where ![.browser, .carLinkDirect, .carLife, .automotiveEasyConn].contains(mode) {
                if let brand = brands.first(where: { $0.2.contains(mode) }) {
                    guard emitted.insert(brand.0).inserted else { continue }
                    let choices = HeadUnitOutput.menuOrder.filter { brand.2.contains($0) }
                    let menu = ChoiceMenu(items: choices.map(\.title), wrapsTitle: true)
                    menu.unselectedTitle = CWL("请选择")
                    menu.selectedSegmentIndex = choices.firstIndex(where: { $0.rawValue == selection?.rawMode }) ?? -1
                    menu.isEnabled = editable
                    menu.addAction(UIAction { [weak menu] _ in
                        guard let menu, choices.indices.contains(menu.selectedSegmentIndex) else { return }
                        select(choices[menu.selectedSegmentIndex].menuIndex, nil)
                    }, for: .valueChanged)
                    menu.configureBrandTile(title: CWL(brand.0), icon: brand.1, traits: self.traitCollection)
                    tiles.append(menu)
                } else {
                    otherRows.append(row(mode.title, index: mode.menuIndex, icon: ("scooter", .systemOrange)))
                }
            }
            for (index, entry) in self.vehiclePresets.enumerated() {
                otherRows.append(row(entry.preset.displayName, index: HeadUnitOutput.menuOrder.count + index, icon: ("scooter", .systemBlue)))
            }
            // Keep three columns in normal text sizes; accessibility text sizes
            // use fewer columns so long model names can wrap without clipping.
            let columns = self.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 1 : 3
            let footer = draftToken != nil ? CWL("编辑连接不会影响正在运行的 CarPlay。") : (usesPendingConnectionSettings ? CWL("互联模式在刷新时切换；连接设置显示待生效模式的配置。") : nil)
            let grid = InterconnectBrandGrid(tiles: tiles, columns: columns)
            var sections = [SettingsSection(CWL("通用互联"), rows),
                            SettingsSection(CWL("品牌车型"), footer: otherRows.isEmpty ? footer : nil, [.view(grid)])]
            if !otherRows.isEmpty { sections.append(SettingsSection(CWL("其他车型"), footer: footer, otherRows)) }
            return sections
        }
    }

    private func originalPictureRatioMenu() -> ChoiceMenu {
        // Use the upstream ratio list/indices, including its native preset and auto mode.
        let ratios = ReceiverConfiguration.aspectRatios.map(\.title)
        let menu = ChoiceMenu(items: [CWL("自动"), CWL("预设比例")] + ratios)
        menu.selectedSegmentIndex = followsCarScreen ? 0 : aspectRatioControl.selectedSegmentIndex + 1
        menu.isEnabled = !running && !waitingForNetwork
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, !self.running, !self.waitingForNetwork else { return }
            self.sizeModeControl.selectedSegmentIndex = menu.selectedSegmentIndex == 0 ? 0 : 1
            if menu.selectedSegmentIndex > 0 { self.aspectRatioControl.selectedSegmentIndex = menu.selectedSegmentIndex - 1 }
            self.sharedRasterSettingChanged()
        }, for: .valueChanged)
        let mode = settingsOutputMode
        return pendingChoice(menu, key: "pictureRatio", commitOverride: { [weak self] index in
            guard let self else { return }
            self.sizeModeControl.selectedSegmentIndex = index == 0 ? 0 : 1
            if index > 0 { self.aspectRatioControl.selectedSegmentIndex = index - 1 }
            self.retireLegacyGenericEasyConnRaster(for: mode)
            self.displaySettingChanged()
        })
    }

    // Publish the home dashboard's current connection and browser status.
    @objc private func dashboardStatusChanged(_ notification: Notification) {
        guard notification.object is StatusLabel else { return }
        scheduleDashboardRefresh()
    }

    private func resetHomeOutputObservation() {
        homeOutputTimer?.invalidate(); homeOutputTimer = nil
        homeOutputRun = UUID(); homeOutputReadPending = false; homeOutputReadID = nil; homeOutputPicture = nil
        guard running else { scheduleDashboardRefresh(); return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshHomeOutputPicture() }
        homeOutputTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        scheduleDashboardRefresh()
    }

    private func refreshHomeOutputPicture() {
        guard running else { return }
        if homeOutputReadPending {
            guard ProcessInfo.processInfo.systemUptime - homeOutputReadStarted >= 2 else { return }
            // Retire a stalled read and allow the next timer tick to retry. Keep the last
            // confirmed picture; a slow snapshot read is not evidence of a stopped sender.
            homeOutputReadPending = false
            homeOutputReadID = nil
        }
        if outputMode == .browser && !videoOutputSwitch.isOn {
            homeOutputPicture = videoSurface.outputPictures.snapshot()
            scheduleDashboardRefresh()
            return
        }
        let mode: NativeReceiver.OutputPictureMode
        switch outputMode {
        case .browser: mode = .browser
        case .carLife: mode = .carLife
        case .cfmoto5: mode = .cfmoto5
        case .cfmoto62: mode = .cfmoto62
        case .tailing: mode = .tailing
        case .tailingSeven: mode = .tailingSeven
        case .declaredProtocol: mode = .declared
        case .ninebot, .ninebot43, .ninebotSeven: mode = .ninebot
        case .zeeho: mode = .zeeho62
        case .carLinkDirect: mode = .carLinkDirect
        default:
            if outputMode.zeehoProfile != nil { mode = .zeeho }
            else if eylinkProfile != nil { mode = .eylink }
            else if outputMode.isZXMoto { mode = .zxmoto }
            else if let transport = outputMode.motorcycleProfile?.transport {
                switch transport {
                case .easyConn: mode = .easyConn
                case .kove24: mode = .kove24
                case .kove800XEY: mode = .kove800XEY
                default: mode = .motorcycle
                }
            } else { mode = .unavailable }
        }
        let run = homeOutputRun
        let readID = UUID()
        homeOutputReadID = readID
        homeOutputReadPending = true
        homeOutputReadStarted = ProcessInfo.processInfo.systemUptime
        receiver.readOutputPicture(mode: mode) { [weak self] snapshot in
            guard let self, self.running, self.homeOutputRun == run,
                  self.homeOutputReadID == readID else { return }
            self.homeOutputReadPending = false
            self.homeOutputReadID = nil
            if let snapshot {
                // A new telemetry epoch means a new sender connection: replace even an
                // empty snapshot so no values from the previous session remain visible.
                if self.homeOutputPicture?.sessionID != snapshot.sessionID {
                    self.homeOutputPicture = snapshot
                } else if snapshot.format != nil {
                    self.homeOutputPicture = snapshot
                }
                // A same-session empty snapshot cannot erase the last confirmed picture.
            } else {
                // The provider is no longer active; do not carry its values into a later run.
                self.homeOutputPicture = nil
            }
            self.scheduleDashboardRefresh()
        }
    }

    private func homeConnectionLine() -> String? {
        let kind: DerPlayHomeViewModel.ConnectionKind
        let message: String?
        switch outputMode {
        case .browser:
            guard videoOutputSwitch.isOn else { return nil } // 本机 CarPlay has no external peer.
            kind = .browser; message = browserViewersLabel.text
        case .carLife: kind = .carLife; message = carLifeStatus.text
        case .carLinkDirect: kind = .carLink; message = carLinkStatus.text
        case .automotiveEasyConn, .easyConnGeneric, .easyConnGenericLegacy, .easyConnGenericAuto:
            kind = .easyConn; message = motorcycleStatus.text
        default:
            kind = .instrument
            if outputMode.ninebotMode != nil { message = ninebotStatus.text }
            else if outputMode.zeehoProfile != nil { message = zeehoStatus.text }
            else if outputMode.cfmoto { message = cfmotoStatus.text }
            else if eylinkProfile != nil { message = eylinkStatus.text }
            else if outputMode.isZXMoto { message = zxmotoStatus.text }
            else if outputMode.motorcycleProfile != nil { message = motorcycleStatus.text }
            else if outputMode.isTailing { message = tailingStatus.text }
            else { message = nil }
        }
        return DerPlayHomeViewModel.connectionLine(message, kind: kind, localize: CWL)
    }

    private func scheduleDashboardRefresh() {
        refreshHomeControlProgress()
        derPlayShell.scheduleDashboardStatus { [weak self] in
            guard let self else { return ([], nil, false, false) }
            let needsCertificate = self.projectionAvailable && self.requiresProjectionIdentity && self.identity == nil && !self.derPlayIdentityImporting && !self.running && !self.waitingForNetwork
            if !self.projectionAvailable { return ([self.projectionUnavailableMessage], nil, false, false) }
            if self.derPlayIdentityImporting { return ([CWL("验证中…")], nil, false, false) }
            if needsCertificate { return ([CWL("需要导入 MFi 证书")], nil, true, false) }

            // Idle-only copy replaces all ordinary rows, never startup/network
            // diagnostics or the certificate action. An explicit start resumes status.
            let idleMessages = [CWL("已停止"), CWL("准备就绪"), CWL("可以开始连接"), CWL("请选择接收端")]
            let idleMessage = self.statusLabel.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !self.running && !self.waitingForNetwork && (idleMessage.isEmpty || idleMessages.contains(idleMessage)) {
                return ([], nil, false, true)
            }

            // Canonical order: CarPlay, selected peer. Output parameters live in the card. A network wait
            // must not show a previous run's peer or output values.
            let suppressed = [CWL("已停止"), CWL("准备就绪"), CWL("可以开始连接"), CWL("需要导入 MFi 证书")]
            var lines: [String?] = [self.statusLabel.text].filter { value in value.map { !suppressed.contains($0) } ?? false }
            if self.running {
                lines.append(self.homeConnectionLine())
            }
            let address = self.outputMode == .browser && self.videoOutputSwitch.isOn && self.running
                ? self.browserURL : nil
            return (lines, address, false, false)
        }
    }

    private func makeDerPlayConnectionPanel() -> UIHostingController<DerPlayGlassDashboard> {
        derPlayShell.makeDashboard(on: self, actions: DerPlayHomeActions(
            importCertificate: { [weak self] in self?.revealSettings(certificate: true) },
            copyBrowserAddress: { [weak self] address in
                guard let self, self.running, self.outputMode == .browser,
                      self.videoOutputSwitch.isOn, self.browserURL == address else { return }
                self.derPlayShell.copyBrowserAccessAddress(address)
            }))
    }

    private func applySoftwareAppearance() {
        derPlayAppearance.applySoftwareAppearance(to: self, settings: settingsNavigation)
        connectionControlLayer?.refreshAppearance()
        if let navigation = settingsNavigation as? DerPlayGlassNavigationController, navigation.usesEmbeddedSettings {
            navigation.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance
        }
        profileNavigation?.overrideUserInterfaceStyle = DerPlayGlassPalette.embeddedMenuAppearance
    }

    private func setPlaybackActionTitle(_ title: String) {
        derPlayShell.setPlaybackActionTitle(title, button: startButton)
        if showsPendingRefresh { refreshHomePlaybackMaterial() }
    }

    @objc private func playbackTransparencyChanged() {
        refreshPlaybackGlassConfiguration()
        refreshHomePlaybackMaterial()
    }

    private func refreshPlaybackGlassConfiguration() {
        let glass = DerPlayGlassPalette.nativeButtonConfiguration(prominent: true)
        let useGlass = glass != nil
        guard startButton.configuration == nil || playbackUsesGlass != useGlass else { return }
        playbackUsesGlass = useGlass
        var configuration = glass ?? .filled()
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .white
        configuration.baseBackgroundColor = showsPendingRefresh ? DerPlayGlassPalette.refreshYellow : ((running || waitingForNetwork || connectionRefreshCanCancel) ? DerPlayGlassPalette.stopRed : DerPlayGlassPalette.startGreen)
        configuration.title = nil
        configuration.image = nil
        configuration.imagePadding = 0
        configuration.contentInsets = .zero
        startButton.configuration = configuration
        startButton.tintColor = configuration.baseBackgroundColor
    }

    private func refreshHomePlaybackMaterial() {
        guard isViewLoaded else { return }
        derPlayShell.refreshPlayback(button: startButton, layer: connectionControlLayer,
                                     running: running, waitingForNetwork: waitingForNetwork || connectionRefreshCanCancel, refreshPending: showsPendingRefresh)
        refreshHomeControlProgress()
    }

    // Read the existing display planner and actual sender telemetry; no session configuration mutation.
    private func configuredHomeOutputParameters() -> String? {
        // Remote iPad mode does not own the remote sender configuration.
        guard modeControl.selectedSegmentIndex != 2 else { return nil }
        let plan = planDisplay(for: targetScreen)
        var width = plan.width, height = plan.height, fps = plan.fps
        var codec = plan.codec.displayName
        // These output targets are already defined in the per-mode picture settings.
        // Do not confuse a larger CarPlay source raster with a fixed instrument output.
        if let profile = cfmotoProfile {
            (width, height, fps, codec) = (profile.width, profile.height, profile.fps, "H.264")
        } else if let mode = outputMode.ninebotMode {
            switch mode {
            case .fiveInch: (width, height, fps, codec) = (848, 480, 30, "H.264")
            case .sevenInch: (width, height, fps, codec) = (1024, 600, 25, "H.264")
            case .fourThreeInch: (width, height, fps, codec) = (480, 272, 10, "JPEG")
            }
        } else if outputMode == .tailing {
            (width, height, fps, codec) = (480, 272, 20, "JPEG")
        } else if outputMode == .tailingSeven {
            (width, height, fps, codec) = (1024, 600, 30, "H.264")
        } else if let profile = outputMode.zeehoProfile {
            let size = profile.panelSize
            if outputMode != .qjSaisai450 && outputMode != .zeehoSEPlus { width = size.width; height = size.height }
            fps = selectedZeehoFrameRate.rawValue
            codec = "H.264"
        } else if let profile = outputMode.motorcycleProfile, !profile.isGenericEasyConn && !profile.isAutomotiveEasyConn {
            fps = profile.fps
            if profile == .kove650 { (width, height, fps, codec) = (1280, 640, 25, "H.264") }
            else if profile == .shouqu { (width, height, fps, codec) = (480, 208, 5, "JPEG") }
            else if profile.transport == .erya || profile.transport == .yunmo || profile == .shouqu5JPEG { codec = "JPEG" }
        } else if outputMode == .carLife || outputMode == .carLinkDirect {
            codec = "H.264"
            if outputMode == .carLinkDirect { fps = min(fps, 30) }
        }
        return DerPlayHomeViewModel.outputParameters(width: width, height: height, codec: codec,
            fps: Double(fps), configured: true)
    }

    private func refreshHomeOutputLabel() {
        guard isViewLoaded, homeControlOutputLabel.superview != nil else { return }
        let line: String?
        let isConfigured = !currentHomeConnectionProgress().connected && homeOutputPicture?.format == nil
        if modeControl.selectedSegmentIndex == 2 {
            line = nil // No local sender observation in remote iPad mode.
        } else if isConfigured {
            line = configuredHomeOutputParameters()
        } else if let picture = homeOutputPicture, let format = picture.format {
            line = DerPlayHomeViewModel.outputParameters(width: format.width, height: format.height,
                codec: format.codec, fps: picture.fps, configured: false)
        } else {
            // Until a real sender sample arrives, never present the configuration as a measured output.
            line = nil
        }
        let text = line ?? "— × — · — · — FPS"
        if homeControlOutputLabel.text != text { homeControlOutputLabel.text = text }
    }

    private func refreshHomeControlProgress() {
        let title = connectionRefreshRecovery?.phase == .restoring || connectionRefreshRecovery?.phase == .originalStarting ? CWL("刷新失败，正在恢复原连接…") : pendingSettingsRefreshID != nil || connectionRefreshRecovery != nil ? CWL("正在刷新 CarPlay…") : !pendingConnectionSettings.isEmpty ? CWL("刷新 CarPlay 后修改生效") :
            (modeControl.selectedSegmentIndex == 2 ? CWL("连接到 iPad") : modeControl.selectedSegmentIndex == 0 ? CWL("CarPlay 接收屏") : outputMode == .browser && !videoOutputSwitch.isOn ? CWL("本机 CarPlay") : headUnitOutput.selectedTitle)
        let visibleTitle = connectionRefreshRecovery == nil && !showsPendingRefresh && modeControl.selectedSegmentIndex == 1 ? (displayedConnectionName ?? title) : title
        if homeControlModeLabel.text != visibleTitle { homeControlModeLabel.text = visibleTitle }
        refreshHomeOutputLabel()
        let state = currentHomeConnectionProgress()
        homeControlProgressView.set(progress: state.progress, connected: state.connected, animated: true)
        homeControlModeTapButton.accessibilityLabel = CWL("编辑当前连接") + " · " + (homeControlModeLabel.text ?? CWL("互联模式"))
        let connectionState = state.connected ? CWL("已连接") : (state.progress == 0 ? CWL("未连接") : CWL("连接中"))
        homeControlModeTapButton.accessibilityValue = [connectionState, homeControlOutputLabel.text].compactMap { $0 }.joined(separator: " · ")
    }

    private func currentHomeConnectionProgress() -> (progress: CGFloat, connected: Bool) {
        guard running || waitingForNetwork else { return (0, false) }
        if waitingForNetwork { return (0.22, false) }
        if outputMode == .browser && !videoOutputSwitch.isOn {
            return displayedVideo ? (1, true) : (0.46, false)
        }
        let status = homeConnectionLine() ?? ""
        // Progress is a presentation of observed phases, not a measured percentage.
        if status.contains(CWL("失败")) || status.contains(CWL("中断")) || status.contains(CWL("异常")) { return (0.22, false) }
        if status == CWL("正在等待接收端连接…") || status == CWL("正在等待车机连接…") || status == CWL("正在连接车机…") { return (0.46, false) }
        if running, let picture = homeOutputPicture, picture.format != nil, picture.fps != nil { return (1, true) }
        if status == CWL("车机已确认接收画面") { return (1, true) }
        if status == CWL("车机已连接，等待 CarPlay 画面…") || status == CWL("接收端已连接，等待 CarPlay 画面…") { return (0.74, false) }
        return (0.46, false)
    }

    private func startHomeBackdropObservation() {
        if homeBackdropTimer == nil {
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.refreshHomeBackdrop()
            }
            homeBackdropTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshHomeBackdrop(force: true)
    }

    private func clearNativeHomeArtwork() {
        artworkClearGeneration = UUID()
        nativeArtworkWireData = nil
        nativeArtworkData = nil
        nativeArtworkImage = nil
        refreshHomeBackdrop()
    }

    private func refreshHomeBackdrop(force: Bool = false) {
        guard UIApplication.shared.applicationState == .active else { return }
        let theme = homeTheme
        let useArtwork = homeMusicFollows && running && nativeArtworkImage != nil
        let data = useArtwork ? nativeArtworkData : (theme == "custom" ? customHomeBackdrop : nil)
        let renderTheme = useArtwork ? "artwork" : theme
        if !homeBackdropInitialized || renderedBackdropData != data || renderedHomeTheme != renderTheme {
            renderedHomeTheme = renderTheme
            homeBackdropInitialized = true
            renderedBackdropData = data
            let image = useArtwork ? nativeArtworkImage : data.flatMap { UIImage(data: $0) }
            log("Artwork backdrop v251: source=\(useArtwork ? "iap2" : (image == nil ? "default" : "custom")) bytes=\(data?.count ?? 0)")
            derPlayShell.updateBackdrop(image: image, colors: DerPlayGlassPalette.themeColors(renderTheme))
        }
        if force { derPlayShell.updateIdlePreviewArtwork(resolvedIdleHomePreviewImage()) }
    }

    private func resolvedIdleHomePreviewImage() -> UIImage? {
        if homeTheme == "custom", let data = customHomePreviewImage, let image = UIImage(data: data) { return image }
        return nil
    }

    // Bounded original artwork decode; never sample video frames.
    private static func decodeCarPlayArtwork(_ data: Data) -> UIImage? {
        guard !data.isEmpty, data.count <= IAP2ArtworkReceiver.maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.intValue > 0, h.intValue > 0, w.intValue <= 4096, h.intValue <= 4096,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    // MARK: CarPlay 画面

    private func dockPositionPage() -> SettingsPageController {
        let output = settingsOutputMode.rawValue
        let scope = settingsOutputChoice
        return DerPlayDockSettingsPage.make(output: output, night: { [weak self] in
            guard let self else { return false }
            return (self.navigationController?.traitCollection.userInterfaceStyle
                ?? self.viewIfLoaded?.window?.windowScene?.traitCollection.userInterfaceStyle ?? .light) == .dark
        },
        editable: { [weak self] in
            guard let self else { return false }
            return self.canEditNextConnectionSettings && self.modeControl.selectedSegmentIndex != 2 && self.settingsOutputChoice == scope && self.settingsOutputMode.rawValue == output
        }, selection: { [weak self] in self?.pendingDockPosition(output: output) ?? DerPlayDockPosition.saved(output: output) }, onChange: { [weak self] value in
            guard let self, self.settingsOutputChoice == scope, self.settingsOutputMode.rawValue == output, self.canEditNextConnectionSettings else { return }
            if self.usesPendingConnectionSettings {
                self.stageConnectionSetting("dock.\(output)", current: DerPlayDockPosition.saved(output: output), value: value) { $0.save(output: output) }
            } else { value.save(output: output); self.reloadVisibleSettings() }
        })
    }

    private func displaySettingsSections() -> [SettingsSection] {
        let outputMode = settingsOutputMode
        let importedVehicle = settingsImportedVehicle
        let cfmotoProfile: CfmotoProfile? = outputMode == .cfmoto5 ? .fiveInch : outputMode == .cfmoto62 ? .sixInch : nil
        let eylinkProfile: EylinkProfile? = outputMode == .zxmoto820r ? .zxmoto820r : nil
        let isLocalCarPlayOnly = modeControl.selectedSegmentIndex == 1 && settingsLocalOnly
        let usesLocalPhoneAutoGeometry = !settingsOutputDiffers && self.usesLocalPhoneAutoGeometry
        if let importedVehicle, importedVehicle.engine.usesDeclaredProtocol {
            let canvas = importedVehicle.declaredSourceCanvas
            return [SettingsSection(importedVehicle.displayName, [.info(CWL("车机画面"), "\(canvas.width)×\(canvas.height) · H.264")])]
        }
        let genericEasyConn = outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true
        if let profile = outputMode.motorcycleProfile, !genericEasyConn {
            var rows: [SettingsRow] = [.info(CWL("车机画面"), profile.detail)]
            if profile.isGenericEasyConn {
                rows.append(.control("初始 CarPlay 画布", icon: ConnectionItemIcon.canvas, legacyEasyConnCanvasMenu(for: outputMode)))
            }
            return [SettingsSection(profile.title, rows)]
        }
        if let cfmoto = cfmotoProfile {
            let name = outputMode == .cfmoto5 ? CWL("春风 5 寸") : CWL("春风 6.2 寸")
            return [
                SettingsSection(name, [.info(CWL("车机画面"), "\(cfmoto.width)×\(cfmoto.height) · H.264 · PXC(TCP) · \(cfmoto.fps) FPS")])
            ]
        }
        if let profile = outputMode.zeehoProfile {
            let size: String
            switch outputMode {
            case .qjSaisai450: size = "800×400"
            case .zeehoAE5i: size = "1024×600"
            case .zeehoAE3: size = "1600×770"
            case .zeehoAE4i, .zeehoAE6: size = CWL("跟随车机上报尺寸 · 最高 2048×968 · H.264")
            default: size = profile != .zeeho62 ? CWL("跟随车机上报尺寸") : profile.preferredSize.description
            }
            var rows: [SettingsRow] = [.info(CWL("车机画面"), size.contains("H.264") ? size : size + " · H.264")]
            if outputMode == .zeehoAE4i || outputMode == .zeehoAE6 || outputMode == .zeehoAE3 {
                rows.append(.control(CWL("车机目标帧率"), icon: ConnectionItemIcon.frameRate, pendingChoice(zeehoAE4iFrameRateControl)))
                rows.append(.control(CWL("编码码率"), icon: ("speedometer", .systemOrange), pendingChoice(zeehoAE4iBitrateControl)))
                rows.append(.control(CWL("编码档位"), icon: ("film", .systemIndigo), pendingChoice(zeehoAE4iEncodeProfileControl)))
            }
            if outputMode == .zeehoSEPlus {
                rows.append(.control(CWL("车机目标帧率"), icon: ConnectionItemIcon.frameRate, pendingChoice(zeehoSEPlusFrameRateControl)))
                rows.append(.control("CarPlay 画面", icon: ("aspectratio", .systemGreen), pendingChoice(zeehoSEPlusCanvasControl)))
                rows.append(.control("视频发送方式", icon: ("film", .systemIndigo), pendingChoice(zeehoSEPlusVideoModeControl)))
                rows.append(.info("当前发送方式", selectedZeehoVideoMode.title))
                rows.append(.info(CWL("使用说明"), "全宽适合本机 1600×770 车机。直传兼容性待实测，黑屏时改回兼容转码。25 FPS 时自动使用转码。锁屏时暂停手机预览，后台保持需开启。", icon: ConnectionItemIcon.guide))
            }
            if outputMode != .zeehoAE4i && outputMode != .zeehoAE6 && outputMode != .zeehoAE3 && outputMode != .zeehoSEPlus {
                rows.append(.info(CWL("车机目标帧率"), "\(selectedZeehoFrameRate.rawValue) FPS", icon: ConnectionItemIcon.frameRate))
            }
            return [SettingsSection(settingsOutputName, rows)]
        }
        if let mode = outputMode.ninebotMode {
            let format: String
            switch mode {
            case .fiveInch: format = CWL("848×480 · H.264 · 最高 30 FPS")
            case .sevenInch: format = CWL("1024×600 · H.264 · 最高 25 FPS")
            case .fourThreeInch: format = CWL("480×272 · JPEG · 最高 10 FPS")
            }
            return [
                SettingsSection(settingsOutputName, [
                    .info(CWL("车机画面"), format)
                ])
            ]
        }
        if outputMode == .tailingSeven {
            return [SettingsSection(outputMode.title, [.info(CWL("车机画面"), "1024×600 · H.264 · 30 FPS")])]
        }
        if outputMode == .tailing {
            return [
                SettingsSection(CWL("台铃 4.3 寸"), footer: CWL("选择台铃输出时自动使用匹配的画面参数；切回其他输出后恢复原设置。"), [
                    .info(CWL("车机画面"), CWL("480×272 · JPEG · 最高 20 FPS")),
                    .info(CWL("本机 CarPlay"), "960×544 · H.264 · 30 FPS", icon: ConnectionItemIcon.phone)
                ])
            ]
        }
        if let profile = eylinkProfile {
            return [SettingsSection(outputMode.title, [.info(CWL("初始 CarPlay 画布"), "\(profile.encodeWidth)×\(profile.encodeHeight) · H.264 · \(profile.fps) FPS", icon: ConnectionItemIcon.canvas)])]
        }
        if outputMode.isZXMoto {
            return [SettingsSection(outputMode.title, [.info(CWL("车机画面"), "800×400 · H.264 · 30 FPS")])]
        }
        var size: [SettingsRow] = []
        if genericEasyConn, let legacy = legacyGenericEasyConnRaster(for: outputMode) {
            size.append(.info("旧版固定画布", "\(legacy.width)×\(legacy.height)"))
            size.append(.action("使用通用画面设置", icon: ("arrow.uturn.backward", .systemBlue)) { [weak self] in
                guard let self, self.canEditNextConnectionSettings else { return }
                if self.usesPendingConnectionSettings {
                    let mode = self.settingsOutputMode
                    self.stageConnectionSetting("sharedRaster.\(mode.rawValue)", current: false, value: true) { [weak self] _ in
                        guard let self else { return }
                        self.retireLegacyGenericEasyConnRaster(for: mode)
                        self.displaySettingChanged()
                    }
                } else { self.sharedRasterSettingChanged() }
            })
        }
        var videoRows: [SettingsRow] = [.control(CWL("画质"), icon: ConnectionItemIcon.quality,
            pendingChoice(resolutionControl, commitOverride: { [weak self] _ in
                self?.retireLegacyGenericEasyConnRaster(for: outputMode)
                self?.displaySettingChanged()
            }))]
        if outputMode == .browser {
            videoRows.append(.control(CWL("编码"), icon: ConnectionItemIcon.codec, pendingChoice(codecControl)))
        } else {
            videoRows.append(.info(CWL("编码"), "H.264", icon: ConnectionItemIcon.codec))
        }
        if outputMode == .carLinkDirect {
            videoRows.append(.info(CWL("帧率"), CWL("最高 30 FPS"), icon: ConnectionItemIcon.frameRate))
        } else if genericEasyConn {
            let control = outputMode.motorcycleProfile?.isAutomotiveEasyConn == true
                ? automotiveFPSMenu() : pendingChoice(easyConnFPSControl)
            videoRows.append(.control(CWL("帧率"), icon: ConnectionItemIcon.frameRate, control))
        } else {
            videoRows.append(.control(CWL("帧率"), icon: ConnectionItemIcon.frameRate, pendingChoice(frameRateControl)))
        }
        var sections = [
            SettingsSection(videoRows),
            SettingsSection(footer: (isLocalCarPlayOnly
                ? (usesLocalPhoneAutoGeometry
                    ? CWL("本机模式：标清档使用本机屏幕实际像素尺寸；低清/高清按分辨率等级下调/上调一档，并保持本机屏幕比例。")
                    : CWL("本机模式：标清档使用当前本机画布预设；低清/高清按分辨率等级下调/上调一档，并保持画面比例。"))
                : usesLocalPhoneAutoGeometry ? CWL("本机屏幕自动匹配") : followsCarScreen
                ? (outputMode == .carLinkDirect ? CWL("CarLink 使用本机画布预设；标清档以原有预设为基准。") : CWL("标清：使用车机上报尺寸；低清/高清：在同一分辨率等级中下调/上调一档，并保持画面比例。尚无有效报告时，以 720P 备用画布为标清档基准。"))
                : CWL("标清档以当前基准分辨率为准；低清/高清上下调整一档并保持画面比例。2K/4K 会增加发热和带宽。"))
                + (!followsCarScreen && outputMode != .browser && outputMode != .carLife && !genericEasyConn ? CWL("\n此输出受 1920×1080 限制，较长的竖屏比例以实际尺寸为准。") : ""), size)
        ]
        if let editingLockedFooter { sections.append(SettingsSection(footer: editingLockedFooter, [])) }
        return sections
    }

    // Retain the existing per-instrument and SSID area-settings scope.
    private var motoplaySettingsKey: String? {
        outputMode.motorcycleProfile?.motoplaySettingsKey(ssid: ssidField.text ?? "")
    }

    /// R518 protocol editor on the existing upstream area store. Other original geometry
    /// capabilities require real renderer/protocol support before exposing editable controls.
    private func currentAreaEditSnapshot() -> DerPlayGeometryAdapter.EditSnapshot {
        let scope = outputMode.rawValue
        let plan = planDisplay(for: targetScreen)
        let live = DisplayViewArea.loadSettings(output: scope, instrument: motoplaySettingsKey)
        let settings = pendingConnectionSettings.value(pendingAreaKey(output: scope, instrument: motoplaySettingsKey), fallback: live)
        return .init(output: scope, width: plan.width, height: plan.height, saved: settings.area, protocolOverride: settings.protocolOverride, localSplit: settings.localSplit, instrument: motoplaySettingsKey)
    }

    fileprivate func viewAreaPage() -> SettingsPageController { viewAreaPage(calibrationOnly: false) }
    private func viewAreaPage(calibrationOnly: Bool) -> SettingsPageController {
        page(calibrationOnly ? CWL("实际画布校准") : CWL("自由画布")) { [unowned self] in
            if calibrationOnly && !canRestoreConnectionProfile {
                return [SettingsSection(footer: profileMessage(DerPlayProfileError.unavailable), [])]
            }
            let outputMode = settingsOutputMode
            let importedVehicle = settingsImportedVehicle
            var canvas: [SettingsRow] = []
            if !calibrationOnly {
                canvas = [
                    .page(CWL("Dock 栏"), icon: ("rectangle.bottomthird.inset.filled", .systemIndigo), detail: { [unowned self] in
                        CWL(self.pendingDockPosition(output: self.settingsOutputMode.rawValue).title)
                    }) { [unowned self] in self.dockPositionPage() }
                ]
                // Only offer editable geometry when the existing native planner consumes it.
                // Dedicated output profiles keep their fixed protocol dimensions.
                let shared = importedVehicle?.engine.usesDeclaredProtocol != true &&
                    (outputMode == .browser || outputMode == .carLife || outputMode == .carLinkDirect ||
                     outputMode.motorcycleProfile?.usesGenericEasyConnMedia == true)
                if shared {
                    canvas.append(.control(CWL("画面比例"), icon: ConnectionItemIcon.ratio, originalPictureRatioMenu()))
                } else {
                    canvas.append(.info(CWL("画面比例"), CWL("自动"), icon: ConnectionItemIcon.ratio))
                }
                if outputMode == .carLife {
                    canvas.append(.control(CWL("画面旋转"), icon: ConnectionItemIcon.rotation, pendingChoice(carLifeDirectionControl)))
                } else {
                    canvas.append(.info(CWL("画面旋转"), CWL("自动"), icon: ConnectionItemIcon.rotation))
                }
                if shared, UIDevice.current.userInterfaceIdiom == .pad, modeControl.selectedSegmentIndex != 2 {
                    canvas.append(.control(CWL("CarPlay 方向"), icon: ConnectionItemIcon.rotation, pendingChoice(orientationControl)))
                }
            }
            if settingsOutputDiffers {
                // The active peer's reported raster cannot be used to edit the next peer's area.
                let scope = outputMode.rawValue
                let instrument = outputMode.motorcycleProfile?.motoplaySettingsKey(ssid: pendingWiFiPreset?.ssid ?? ssidField.text ?? "")
                let saved = pendingConnectionSettings.value(pendingAreaKey(output: scope, instrument: instrument),
                    fallback: DisplayViewArea.loadSettings(output: scope, instrument: instrument))
                let state = saved.area.isFull && saved.protocolOverride == nil && saved.localSplit == nil ? CWL("自动") : CWL("已保存")
                return [SettingsSection(canvas), SettingsSection(CWL("协议参数"), footer: settingsNeedsLiveGeometryNotice, [
                    .info(CWL("配置状态"), state),
                    .info(CWL("左"), String(saved.area.left)), .info(CWL("右"), String(saved.area.right)),
                    .info(CWL("上"), String(saved.area.top)), .info(CWL("下"), String(saved.area.bottom))
                ])]
            }
            let preferences = calibrationOnly ? [] : [SettingsSection(footer: outputMode == .carLife ? nil : CWL("画面旋转沿用当前模式的原生画布策略；专用车机的固定画布不强制旋转。"), canvas)]
            return preferences + DerPlaySettingsCoordinator.region(self.currentAreaEditSnapshot(), isCurrent: { [weak self] snapshot in
                guard let self, !self.settingsOutputDiffers else { return false }
                if calibrationOnly && !self.canRestoreConnectionProfile { return false }
                return snapshot.accepts(current: self.currentAreaEditSnapshot(), editable: self.canEditNextConnectionSettings)
            }, isEditable: { [weak self] in
                guard let self, !calibrationOnly || self.canRestoreConnectionProfile else { return false }
                return self.canEditNextConnectionSettings && !self.settingsOutputDiffers
            }, present: { [weak self] alert in
                guard let self else { return }
                (self.settingsNavigation ?? self).present(alert, animated: true)
            }, save: { [weak self] settings in
                guard let self, self.canEditNextConnectionSettings, !self.settingsOutputDiffers,
                      !calibrationOnly || self.canRestoreConnectionProfile else { return }
                let output = self.outputMode.rawValue, instrument = self.motoplaySettingsKey
                if self.usesPendingConnectionSettings {
                    let current = DisplayViewArea.loadSettings(output: output, instrument: instrument)
                    self.stageConnectionSetting(self.pendingAreaKey(output: output, instrument: instrument), current: current, value: settings) { $0.save(output: output, instrument: instrument) }
                } else { settings.save(output: output, instrument: instrument); self.updateVideoAspect(); self.reloadVisibleSettings() }
            }, showError: { [weak self] title, message in self?.alert(title, message) })
        }
    }

    private func savedSwitch(_ key: String, defaultValue: Bool = false, changed: @escaping (Bool) -> Void) -> UISwitch {
        let control = UISwitch()
        control.isOn = UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue
        control.addAction(UIAction { [weak control] _ in
            guard let control else { return }
            UserDefaults.standard.set(control.isOn, forKey: key)
            changed(control.isOn)
        }, for: .valueChanged)
        return control
    }

    private func projectionActivitySettingsRow() -> [SettingsRow] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.2, *) {
            let enabled = savedSwitch(projectionActivityEnabledKey, defaultValue: projectionActivityDefaultEnabled) { [weak self] active in
                guard let self else { return }
                if active { self.refreshProjectionActivity(force: true) }
                else { self.endProjectionActivity(clearPhase: false) }
            }
            return [.control(CWL("灵动岛与实时活动"), icon: ("capsule.fill", .systemIndigo), enabled)]
        }
        #endif
        return []
    }

    private var supportsProjectionBatteryDisplay: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.2, *) { return true }
        #endif
        return false
    }

    private func projectionActivityBatterySections() -> [SettingsSection] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 16.2, *) {
            let batteryOutput = savedSwitch(projectionBatteryOutputKey, defaultValue: projectsBatteryToActivity) { [weak self] _ in
                self?.refreshProjectionActivity(force: true)
            }
            let rows = projectionBatteryFields.map { field in
                SettingsRow.control(field.title, icon: ("battery.100", .systemGreen),
                    savedSwitch("projectionActivityBMS." + field.rawValue) { [weak self] _ in
                        self?.refreshProjectionActivity(force: true)
                    })
            }
            return [SettingsSection(CWL("BMS 显示内容"), footer: CWL("未选项目时默认显示电量。开启 BMS 读取后，没有有效读数时会显示等待电池数据。"), [
                .control(CWL("在实时活动显示 BMS"), icon: ("battery.100", .systemGreen), batteryOutput)
            ] + rows)]
        }
        #endif
        return []
    }

    private func handlebarPreference(_ field: String) -> String {
        "handlebarBluetooth.\(outputMode.rawValue).\(field)"
    }

    private var hasLegacySingleTapMapping: Bool {
        let defaults = UserDefaults.standard
        if let raw = defaults.object(forKey: handlebarPreference("mapping")) as? Int {
            return raw == 1
        }
        return defaults.bool(forKey: handlebarPreference("singleTapActions"))
    }

    private var handlebarMapping: HandlebarBluetoothControl.Mapping {
        let defaults = UserDefaults.standard
        if let raw = defaults.object(forKey: handlebarPreference("mapping")) as? Int,
           let mapping = HandlebarBluetoothControl.Mapping(rawValue: raw) { return mapping }
        return hasLegacySingleTapMapping ? .custom : .navigation
    }

    private func customHandlebarActions() -> HandlebarBluetoothControl.Actions {
        let defaults = UserDefaults.standard
        var actions: HandlebarBluetoothControl.Actions = hasLegacySingleTapMapping ? .confirmBack : .navigation
        for gesture in HandlebarBluetoothControl.Gesture.allCases {
            if let raw = defaults.string(forKey: handlebarPreference("action." + gesture.rawValue)) {
                actions.values[gesture] = CarPlayControl(rawValue: raw)
            }
        }
        return actions
    }

    private var handlebarActions: HandlebarBluetoothControl.Actions {
        switch handlebarMapping {
        case .navigation: .navigation
        case .siriHome: .siriHome
        case .custom: customHandlebarActions()
        }
    }

    // Native inputs remain routed through the existing receiver callbacks. The
    // volume observer is a legacy dedicated-vehicle option, never a generic input.
    private var permitsLegacyHandlebar: Bool { permitsLegacyHandlebar(for: outputMode) }
    private func permitsLegacyHandlebar(for outputMode: HeadUnitOutput) -> Bool {
        switch outputMode {
        case .browser, .carLinkDirect, .carLife, .easyConnGeneric, .easyConnGenericLegacy, .easyConnGenericAuto, .automotiveEasyConn: return false
        default: return true
        }
    }

    private func refreshHandlebarBluetooth() {
        guard permitsLegacyHandlebar, running, modeControl.selectedSegmentIndex == 1, outputMode != .zeehoAE6 else {
            handlebarBluetooth.stop(); return
        }
        handlebarBluetooth.update(
            volume: UserDefaults.standard.bool(forKey: handlebarPreference("volume")),
            actions: handlebarActions,
            restoreVolume: UserDefaults.standard.object(forKey: handlebarPreference("restoreVolume")) as? Bool ?? true,
            host: view)
    }

    private func detachedHandlebarPage(_ token: UUID) -> SettingsPageController {
        page(CWL("车辆按键")) { [unowned self] in
            guard let draft = detachedConnectionDraft, draft.token == token else { return [] }
            let mode = detachedOutputContext(draft.snapshot).mode
            guard permitsLegacyHandlebar(for: mode) else { return [] }
            if mode == .zeehoAE6 {
                return [SettingsSection(footer: CWL("当前档位使用极核车机按键。上下键移动焦点，确认键选择，长按确认唤出 Siri。"), [])]
            }
            let prefix = "handlebarBluetooth.\(mode.rawValue)."
            let values = (try? draft.snapshot.decodedValues()) ?? [:]
            let raw = values[prefix + "mapping"] as? Int
            let legacy = raw.map { $0 == 1 } ?? (values[prefix + "singleTapActions"] as? Bool ?? false)
            let selected = raw.flatMap(HandlebarBluetoothControl.Mapping.init(rawValue:)) ?? (legacy ? .custom : .navigation)
            let choices = HandlebarBluetoothControl.Mapping.allCases
            let mapping = detachedChoice(draft, key: prefix + "mapping", items: choices.map(\.title), values: choices.map(\.rawValue), fallback: selected.rawValue) { snapshot in
                if legacy {
                    let actions = Dictionary(uniqueKeysWithValues: HandlebarBluetoothControl.Gesture.allCases.map { gesture in
                        (gesture.rawValue, HandlebarBluetoothControl.Actions.confirmBack.values[gesture]?.rawValue ?? "")
                    })
                    try snapshot.migrateLegacyHandlebarActions(prefix: prefix, actions: actions)
                }
            }
            var sections = [SettingsSection(profileModeTitle(for: draft.snapshot), footer: CWL("设置按档位保存。经典模式单击上下移动，双击确认或返回。Siri＋主页模式下，单击音量＋唤出 Siri，单击音量－回主页。"), [
                .control(CWL("音量键控制"), icon: ("speaker.wave.2", .systemBlue), detachedSwitch(draft, key: prefix + "volume", fallback: false)),
                .control(CWL("按键映射"), icon: ("checkmark.circle", .systemBlue), mapping),
                .control(CWL("音量自动拨回"), icon: ("arrow.uturn.backward.circle", .systemBlue), detachedSwitch(draft, key: prefix + "restoreVolume", fallback: true))
            ])]
            if selected == .custom {
                let available: [CarPlayControl?] = [nil] + CarPlayControl.allCases.map(Optional.some)
                let base = legacy ? HandlebarBluetoothControl.Actions.confirmBack : .navigation
                let rows = HandlebarBluetoothControl.Gesture.allCases.map { gesture -> SettingsRow in
                    let key = prefix + "action." + gesture.rawValue
                    let saved = values[key] as? String ?? base.values[gesture]?.rawValue ?? ""
                    let current = available.contains(where: { ($0?.rawValue ?? "") == saved }) ? saved : ""
                    return .control(gesture.title, detachedChoice(draft, key: key, items: available.map { $0?.title ?? CWL("不映射") }, values: available.map { $0?.rawValue ?? "" }, fallback: current))
                }
                sections.append(SettingsSection(CWL("自定义按键"), footer: CWL("双击设为不映射时，对应的单击立即执行。"), rows))
            }
            return sections
        }
    }

    private func handlebarSystemVolumeSection() -> SettingsSection {
        let slider = MPVolumeView()
        slider.showsRouteButton = false
        slider.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return SettingsSection(CWL("系统音量"), footer: CWL("启用自动拨回时沿用当前音量。若已到 0% 或 100%，向内调约两档，按键后回到该音量。需要手动调音量时，先关闭自动拨回。"), [.view(slider)])
    }

    private func handlebarDeviceVolumePage() -> SettingsPageController {
        page(CWL("系统音量")) { [unowned self] in
            guard canRestoreConnectionProfile, permitsLegacyHandlebar, outputMode != .zeehoAE6 else { return [] }
            return [handlebarSystemVolumeSection()]
        }
    }

    private func pendingHandlebarSections() -> [SettingsSection] {
        let mode = settingsOutputMode
        if mode == .zeehoAE6 {
            return [SettingsSection(footer: CWL("当前档位使用极核车机按键。上下键移动焦点，确认键选择，长按确认唤出 Siri。"), [])]
        }
        let prefix = "handlebarBluetooth.\(mode.rawValue)."
        let defaults = UserDefaults.standard
        let raw = defaults.object(forKey: prefix + "mapping") as? Int
        let legacy = raw.map { $0 == 1 } ?? defaults.bool(forKey: prefix + "singleTapActions")
        let saved = raw.flatMap(HandlebarBluetoothControl.Mapping.init(rawValue:)) ?? (legacy ? .custom : .navigation)
        let choices = HandlebarBluetoothControl.Mapping.allCases
        let key = prefix + "mapping"
        let mapping = pendingStoredMenu(key, current: saved.rawValue, items: choices.map(\.title), values: choices.map(\.rawValue)) { value in
            if legacy {
                for gesture in HandlebarBluetoothControl.Gesture.allCases {
                    let actionKey = prefix + "action." + gesture.rawValue
                    if defaults.object(forKey: actionKey) == nil {
                        defaults.set(HandlebarBluetoothControl.Actions.confirmBack.values[gesture]?.rawValue ?? "", forKey: actionKey)
                    }
                }
            }
            defaults.set(value, forKey: key)
        }
        var sections = [SettingsSection(settingsOutputName, footer: settingsNeedsLiveGeometryNotice, [
            .control(CWL("音量键控制"), icon: ("speaker.wave.2", .systemBlue), pendingStoredSwitch(prefix + "volume", defaultValue: false)),
            .control(CWL("按键映射"), icon: ("checkmark.circle", .systemBlue), mapping),
            .control(CWL("音量自动拨回"), icon: ("arrow.uturn.backward.circle", .systemBlue), pendingStoredSwitch(prefix + "restoreVolume", defaultValue: true))
        ])]
        if pendingConnectionSettings.value("nextPreference.\(key)", fallback: saved.rawValue) == HandlebarBluetoothControl.Mapping.custom.rawValue {
            let available: [CarPlayControl?] = [nil] + CarPlayControl.allCases.map(Optional.some)
            let base: HandlebarBluetoothControl.Actions = legacy ? .confirmBack : .navigation
            let rows = HandlebarBluetoothControl.Gesture.allCases.map { gesture in
                let key = prefix + "action." + gesture.rawValue
                let value = defaults.string(forKey: key) ?? base.values[gesture]?.rawValue ?? ""
                let current = available.contains(where: { ($0?.rawValue ?? "") == value }) ? value : ""
                return SettingsRow.control(gesture.title, pendingStoredMenu(key, current: current,
                    items: available.map { $0?.title ?? CWL("不映射") }, values: available.map { $0?.rawValue ?? "" }) {
                        defaults.set($0, forKey: key)
                    })
            }
            sections.append(SettingsSection(CWL("自定义按键"), rows))
        }
        return sections
    }
    private func handlebarPage() -> SettingsPageController {
        page(CWL("车辆按键")) { [unowned self] in
            if settingsOutputDiffers { return pendingHandlebarSections() }
            if outputMode == .zeehoAE6 {
                return [SettingsSection(footer: CWL("当前档位使用极核车机按键。上下键移动焦点，确认键选择，长按确认唤出 Siri。"), [])]
            }
            let volume = savedSwitch(handlebarPreference("volume")) { [weak self] _ in self?.refreshHandlebarBluetooth() }
            let restore = savedSwitch(handlebarPreference("restoreVolume"), defaultValue: true) { [weak self] _ in
                self?.refreshHandlebarBluetooth()
            }
            let choices = HandlebarBluetoothControl.Mapping.allCases
            let mappingKey = handlebarPreference("mapping")
            let mapping = ChoiceMenu(items: choices.map(\.title), wrapsTitle: true)
            mapping.selectedSegmentIndex = choices.firstIndex(of: handlebarMapping) ?? 0
            mapping.addAction(UIAction { [weak self, weak mapping] _ in
                guard let mapping, choices.indices.contains(mapping.selectedSegmentIndex) else { return }
                let defaults = UserDefaults.standard
                if let self, self.hasLegacySingleTapMapping {
                    for gesture in HandlebarBluetoothControl.Gesture.allCases {
                        let key = self.handlebarPreference("action." + gesture.rawValue)
                        if defaults.object(forKey: key) == nil {
                            let action = HandlebarBluetoothControl.Actions.confirmBack.values[gesture]
                            defaults.set(action?.rawValue ?? "", forKey: key)
                        }
                    }
                }
                defaults.set(choices[mapping.selectedSegmentIndex].rawValue, forKey: mappingKey)
                self?.refreshHandlebarBluetooth()
                self?.reloadVisibleSettings()
            }, for: .valueChanged)
            var sections = [SettingsSection(headUnitOutput.selectedTitle, footer: CWL("设置按档位保存。经典模式单击上下移动，双击确认或返回。Siri＋主页模式下，单击音量＋唤出 Siri，单击音量－回主页。"), [
                .control(CWL("音量键控制"), icon: ("speaker.wave.2", .systemBlue), volume),
                .control(CWL("按键映射"), icon: ("checkmark.circle", .systemBlue), mapping),
                .control(CWL("音量自动拨回"), icon: ("arrow.uturn.backward.circle", .systemBlue), restore)
            ])]
            if handlebarMapping == .custom {
                let available: [CarPlayControl?] = [nil] + CarPlayControl.allCases.map(Optional.some)
                let actions = customHandlebarActions()
                let rows = HandlebarBluetoothControl.Gesture.allCases.map { gesture in
                    let menu = ChoiceMenu(items: available.map { $0?.title ?? CWL("不映射") }, wrapsTitle: true)
                    menu.selectedSegmentIndex = available.firstIndex(of: actions.values[gesture]) ?? 0
                    let key = handlebarPreference("action." + gesture.rawValue)
                    menu.addAction(UIAction { [weak self, weak menu] _ in
                        guard let menu, available.indices.contains(menu.selectedSegmentIndex) else { return }
                        UserDefaults.standard.set(available[menu.selectedSegmentIndex]?.rawValue ?? "", forKey: key)
                        self?.refreshHandlebarBluetooth()
                    }, for: .valueChanged)
                    return SettingsRow.control(gesture.title, menu)
                }
                sections.append(SettingsSection(CWL("自定义按键"), footer: CWL("双击设为不映射时，对应的单击立即执行。"), rows))
            }
            sections.append(handlebarSystemVolumeSection())
            return sections
        }
    }

    fileprivate func vehiclePage() -> SettingsPageController {
        if modeControl.selectedSegmentIndex == 1 {
            if let draft = detachedConnectionDraft { return detachedVehiclePage(draft.token) }
            return connectionEditorPage()
        }
        return page(CWL("车辆设置")) { [unowned self] in
            var sections: [SettingsSection] = []
            if modeControl.selectedSegmentIndex != 2 {
                sections.append(SettingsSection(footer: CWL("车辆名称显示在 iPhone 的 CarPlay 车辆列表中。"), [
                    .field(CWL("车辆名称"), pendingField(nameField), placeholder: "DerPlay")
                ]))
            }
            var button: [SettingsRow] = []
            let scooter = modeControl.selectedSegmentIndex == 1 && settingsOutputMode.isDedicatedBMSMode && settingsOutputMode.usesInstrumentWiFi
            if let data = pendingVehicleIcon ?? defaultVehicleAppearanceArtwork(scooter: scooter) ?? defaultVehicleIcon(scooter: scooter), let image = UIImage(data: data) {
                let thumbnail = UIImageView(image: image.withRenderingMode(.alwaysOriginal))
                // R518: legible transparent OEM artwork without altering the transmitted PNG.
                thumbnail.backgroundColor = UIColor(white: 0.17, alpha: 1)
                thumbnail.contentMode = .scaleAspectFit
                thumbnail.layer.cornerCurve = .continuous
                thumbnail.layer.cornerRadius = 8
                thumbnail.clipsToBounds = true
                thumbnail.widthAnchor.constraint(equalToConstant: 32).isActive = true
                thumbnail.heightAnchor.constraint(equalToConstant: 32).isActive = true
                let preview = UILabel()
                preview.text = pendingVehicleIcon == nil ? CWL("当前图标 · 默认") : CWL("当前图标 · 自选图片")
                preview.font = .preferredFont(forTextStyle: .body)
                let row = UIStackView(arrangedSubviews: [thumbnail, preview])
                row.spacing = 12; row.alignment = .center
                button.append(.view(row))
            }
            if importingVehicleIcon {
                button.append(.info(CWL("正在读取照片…"), ""))
            } else if canEditNextConnectionSettings {
                button.append(.action(CWL("从照片选择图标"), icon: ("photo", .systemBlue)) { [unowned self] in
                    self.pickVehicleIcon()
                })
                if pendingVehicleIcon != nil {
                    button.append(.action(CWL("恢复默认图标"), icon: ("arrow.counterclockwise", .systemGray)) { [unowned self] in
                        guard self.canEditNextConnectionSettings else { return }
                        self.setNextVehicleIcon(nil)
                    })
                }
            }
            let footer = (running || waitingForNetwork) ? CWL("运行中修改车辆图标，刷新 CarPlay 后生效。") : CWL("图片会居中裁成正方形，下次启动 CarPlay 时生效。")
            sections.append(SettingsSection(CWL("CarPlay 车辆图标"), footer: footer, button))
            return sections
        }
    }

    private func pickVehicleIcon() {
        guard canEditNextConnectionSettings, !importingVehicleIcon else { return }
        photoImportPurpose = .vehicleIcon
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        (settingsNavigation ?? self).present(picker, animated: true)
    }

    private func homeBackgroundPage() -> SettingsPageController {
        page(CWL("主题")) { [unowned self] in
            let music = UISwitch()
            music.isOn = self.homeMusicFollows
            music.addAction(UIAction { [weak self, weak music] _ in
                guard let self, let music else { return }
                // Resolve the old automatic fallback before storing the new flag.
                UserDefaults.standard.set(self.homeTheme, forKey: Self.homeThemeKey)
                UserDefaults.standard.set(music.isOn, forKey: Self.homeMusicFollowsKey)
                self.refreshHomeBackdrop(force: true)
            }, for: .valueChanged)
            let autoRow = SettingsRow.control(CWL("自动·音乐随动"), icon: ("music.note", .systemBlue), music)
            var presets: [SettingsRow] = []
            for theme in DerPlayGlassPalette.themePresets {
                var row = SettingsRow.action(CWL(theme.title), icon: ("paintpalette", .systemPurple)) { [unowned self] in self.selectHomeTheme(theme.id) }
                row.checked = { [unowned self] in self.homeTheme == theme.id }
                // Use a static swatch matching the actual theme; one tap selects it.
                let size = CGSize(width: 44, height: 32)
                let gradient = CAGradientLayer()
                gradient.frame = CGRect(origin: .zero, size: size)
                gradient.cornerRadius = 8
                gradient.colors = DerPlayGlassPalette.themeColors(theme.id).map { $0.cgColor }
                gradient.locations = DerPlayGlassPalette.homeGradientLocations.map { NSNumber(value: Double($0)) }
                row.previewImage = UIGraphicsImageRenderer(size: size).image { context in
                    UIBezierPath(roundedRect: gradient.bounds, cornerRadius: 8).addClip()
                    gradient.render(in: context.cgContext)
                }.withRenderingMode(.alwaysOriginal)
                presets.append(row)
            }
            var rows: [SettingsRow] = []
            if importingHomeBackdrop {
                rows.append(.info(CWL("正在读取照片…"), ""))
            } else {
                if let data = customHomeBackdrop, let image = UIImage(data: data) {
                    var saved = SettingsRow.action(CWL("已保存的背景"), icon: ("photo", .systemBlue)) { [unowned self] in self.selectHomeTheme("custom") }
                    saved.checked = { [unowned self] in self.homeTheme == "custom" }
                    let preview = customHomePreviewImage.flatMap { UIImage(data: $0) } ?? image
                    let size = CGSize(width: 44, height: 32)
                    let scale = max(size.width / preview.size.width, size.height / preview.size.height)
                    let scaled = CGSize(width: preview.size.width * scale, height: preview.size.height * scale)
                    saved.previewImage = UIGraphicsImageRenderer(size: size).image { _ in
                        UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8).addClip()
                        preview.draw(in: CGRect(x: (size.width - scaled.width)/2, y: (size.height - scaled.height)/2, width: scaled.width, height: scaled.height))
                    }.withRenderingMode(.alwaysOriginal)
                    // Saved source and preview selection are independent; swipe to remove both.
                    saved.onDelete = { [unowned self] in self.removeCustomHomeTheme() }
                    rows.append(saved)
                    rows.append(.action(CWL("调整预览窗图片"), icon: ("crop", .systemBlue)) { [unowned self] in
                        self.presentHomePreviewCropEditor(for: image, previewSize: self.homePreviewCropReferenceSize())
                    })
                }
                rows.append(.action(CWL("选择背景图片"), icon: ("photo", .systemBlue)) { [unowned self] in self.pickHomeBackdrop() })
            }
            return [SettingsSection([autoRow]), SettingsSection(CWL("预设主题"), presets), SettingsSection(CWL("自定义主题"), rows)]
        }
    }

    private func homePreviewCropReferenceSize() -> CGSize {
        // Snapshot the actual home viewport before the picker/editor covers it.
        view.layoutIfNeeded()
        let row = derPlayShell.inlineVideoShadow.bounds.size
        let live = inlineVideoContainer.bounds.size
        func valid(_ size: CGSize) -> Bool {
            size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
        }
        if !inlineVideoContainer.isHidden, valid(live) { return live }
        if valid(row) { return row }
        // Defensive fallback for an unlaid-out viewport, using the same home layout model.
        let layout = homePreviewPresentation(ratio: homePreviewSourceAspect ?? displayAspectHeight)
        let size = CGSize(width: layout.rowWidth, height: layout.rowWidth * layout.rowAspect)
        if valid(size) { return size }
        let width = max(1, view.bounds.width - view.safeAreaInsets.left - view.safeAreaInsets.right - 32)
        return CGSize(width: width, height: width * displayAspectHeight)
    }

    private func presentHomePreviewCropEditor(for image: UIImage, previewSize: CGSize, newBackground: Data? = nil) {
        let defaults = UserDefaults.standard
        var initial: CGRect?
        if newBackground == nil {
            initial = DerPlayHomeCropGeometry.restored(defaults.array(forKey: Self.homePreviewSelectionKey) as? [Double])
            // Build289 saved a cropped PNG, but not its offset. Preserve its size
            // and start centered on legacy edits; never overwrite until confirmed.
            if initial == nil, let data = customHomePreviewImage, let old = UIImage(data: data)?.cgImage,
               let source = image.cgImage {
                let w = min(1, CGFloat(old.width)/CGFloat(source.width)), h = min(1, CGFloat(old.height)/CGFloat(source.height))
                initial = CGRect(x: (1-w)/2, y: (1-h)/2, width: w, height: h)
            }
        }
        let editor = DerPlayImageCropViewController(image: image, previewSize: previewSize, initialSelection: initial) { [weak self] cropped, rect in
            guard let self, let cropped, let rect, let png = cropped.pngData() else { return }
            self.saveHomePreview(png, selection: rect, newBackground: newBackground)
        }
        let nav = UINavigationController(rootViewController: editor)
        nav.modalPresentationStyle = .fullScreen
        (settingsNavigation ?? self).present(nav, animated: true)
    }

    private func pickHomeBackdrop() {
        guard !importingHomeBackdrop else { return }
        photoImportPurpose = .homeBackdrop(previewSize: homePreviewCropReferenceSize())
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        (settingsNavigation ?? self).present(picker, animated: true)
    }

    private static func homeBackdropPNG(at url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        let image = UIImage(cgImage: thumbnail)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = image.size
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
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

    private func detectDraftWiFiName(completion: @escaping (String?) -> Void) {
        guard canDetectWiFiName, wifiEditorEditable else { completion(nil); return }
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

    fileprivate func wifiPage() -> SettingsPageController {
        if modeControl.selectedSegmentIndex == 1 {
            if let draft = detachedConnectionDraft { return detachedNetworkPage(draft.token) }
            return connectionEditorPage()
        }
        return wifiListPage()
    }
    fileprivate func presetsPage() -> SettingsPageController { wifiPage() }

    // List owns preset selection; editors own independent drafts.
    private func wifiListPage(referenceOnly: Bool = false) -> SettingsPageController {
        let form = UUID()
        let controller = page(CWL("Wi-Fi 网络")) { [unowned self] in
            let editable = self.wifiEditorEditable && (!referenceOnly || self.connectionSettingsEditable)
            let rows = self.editableWiFiPresets.map { preset in
                var row = SettingsRow.action(preset.ssid, icon: ConnectionItemIcon.wifi) { [weak self] in
                    guard let self, self.canEditNextConnectionSettings, !self.wifiAddSavePending, !self.wifiJoinPending else { return }
                    if referenceOnly {
                        guard self.connectionSettingsEditable else { return }
                        self.settingsNavigation?.pushViewController(self.wifiEditorPage(preset: preset, referenceOnly: true), animated: true)
                        return
                    }
                    if self.usesPendingConnectionSettings {
                        self.stageConnectionSetting("wifiPreset", current: WiFiPresetStore.selected(), value: Optional(preset), priority: 110) { [weak self] value in
                            if let value { self?.applyWiFiPreset(value) }
                        }
                    } else { self.applyWiFiPreset(preset) }
                }
                row.checked = { [weak self] in self?.pendingWiFiPreset?.ssid == preset.ssid }
                row.subtitle = { [weak self] in
                    if self?.pendingWiFiEdits[preset.ssid] != nil { return CWL("待生效") }
                    return self?.pendingWiFiPreset?.ssid == preset.ssid ? CWL("已选用") : (preset.isOpen ? CWL("开放网络") : nil)
                }
                if editable {
                    row.onDetail = { [unowned self] in self.wifiEditorPage(preset: preset, referenceOnly: referenceOnly) }
                    // Existing deletion semantics are deliberately unchanged: no
                    // removal of active or pending credentials during playback.
                    if self.connectionSettingsEditable && !referenceOnly { row.onDelete = { [weak self] in self?.deleteWiFiPreset(preset.ssid) } }
                }
                return row.enabledWhen { [weak self] in self?.wifiEditorEditable == true && (!referenceOnly || self?.connectionSettingsEditable == true) }
            }
            var sections = [SettingsSection(CWL("已保存的网络"), footer: CWL("轻点选用，点击信息按钮编辑；运行期间添加或修改将在刷新后生效，停止后可删除。"), rows)]
            sections.append(SettingsSection([.page(CWL("添加 Wi-Fi"), icon: ("plus", .systemGreen)) { [unowned self] in
                self.wifiEditorPage(preset: nil, referenceOnly: referenceOnly)
            }.enabledWhen { editable }]))
            if !referenceOnly && self.modeControl.selectedSegmentIndex == 0 {
                sections.append(SettingsSection([.field(CWL("本机 IP 地址"), self.ipField)]))
            }
            return sections
        }
        controller.onAppear = { [weak self] in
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

    private func wifiEditorPage(preset: WiFiPreset?, referenceOnly: Bool = false) -> SettingsPageController {
        let name = UITextField(), password = UITextField(), channel = UITextField()
        let open = UISwitch()
        name.text = preset?.ssid ?? ""
        name.isEnabled = true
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
        var draftRevision = 0
        var manualReadPending = false
        let savedDraft = preset.flatMap { pendingWiFiEdits[$0.ssid] }
        if let savedDraft { password.text = savedDraft.password }
        var loading = preset != nil && !open.isOn && savedDraft == nil
        weak var editor: SettingsPageController?
        func commit() {
            guard let controller = editor, draftActive, !loading,
                  self.wifiEditorEditable, !referenceOnly || self.connectionSettingsEditable else { return }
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
            let updated = WiFiPreset(ssid: ssid, channel: validatedChannel, isOpen: isOpen)
            // SSID is the network identity. A changed name creates a new network
            // rather than deleting another network or invalidating saved profiles.
            if preset?.ssid != ssid, self.editableWiFiPresets.contains(where: { $0.ssid == ssid }) {
                self.alert(CWL("Wi-Fi 未保存"), CWL("此 Wi-Fi 已存在，请返回编辑该网络。")); return
            }
            let select = !referenceOnly && (preset == nil || self.pendingWiFiPreset?.ssid == preset?.ssid)
            if self.usesPendingConnectionSettings {
                self.stageWiFiEdit(updated, password: secret, select: select)
                if self.settingsNavigation?.topViewController === controller {
                    controller.navigationController?.popViewController(animated: true)
                }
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
                        WiFiPresetStore.upsert(ssid: ssid, channel: validatedChannel, isOpen: isOpen, selectAfterSave: select)
                        if select {
                            self.ssidField.text = ssid; self.passwordField.text = secret
                            self.channelField.text = String(validatedChannel)
                            self.openNetworkSwitch.isOn = isOpen; self.passwordLoadedForSSID = ssid
                        } else if referenceOnly, preset?.ssid == ssid, WiFiPresetStore.selected()?.ssid == ssid {
                            // Explicit maintenance of the selected shared record, not a draft selection.
                            self.applyWiFiPreset(updated)
                        }
                        self.passwordStatus.text = temporary ? WiFiCredentials.temporaryNotice : CWL("已保存 Wi-Fi 预设“{1}”", [ssid])
                        self.refreshNetworkSummary()
                        if let controller, self.settingsNavigation?.topViewController === controller {
                            controller.navigationController?.popViewController(animated: true)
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
            let editable = self.wifiEditorEditable && !loading && (!referenceOnly || self.connectionSettingsEditable)
            var fields: [SettingsRow] = [
                .field(CWL("Wi-Fi 名称"), name, icon: ConnectionItemIcon.wifi),
                .control(CWL("开放网络（无密码）"), open)
            ]
            if !open.isOn { fields.append(.field(CWL("密码"), password)); password.clearButtonMode = .never }
            fields.append(.field(CWL("兼容信道"), channel, placeholder: "36"))
            name.isEnabled = editable
            password.isEnabled = editable; channel.isEnabled = editable; open.isEnabled = editable
            if preset == nil && self.canDetectWiFiName {
                fields.insert(.action(CWL("读取当前 Wi-Fi"), icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [weak self] in
                    guard let self, let controller = editor, draftActive, !manualReadPending,
                          self.wifiEditorEditable else { return }
                    draftTouched = true // invalidate the automatic draft fetch
                    let revision = draftRevision
                    manualReadPending = true
                    self.detectDraftWiFiName { [weak self, weak controller] ssid in
                        manualReadPending = false
                        guard let self, let controller, self.settingsNavigation?.topViewController === controller,
                              draftActive, draftRevision == revision, self.wifiEditorEditable else { return }
                        guard let ssid, !ssid.isEmpty, ssid.utf8.count <= 32 else {
                            self.alert(CWL("读取当前 Wi-Fi"), CWL("无法读取 Wi-Fi 名称，请手动填写。")); return
                        }
                        guard name.text == ssid || (password.text ?? "").isEmpty else {
                            self.alert(CWL("读取当前 Wi-Fi"), "请先清空当前草稿密码，再读取其他网络名称。"); return
                        }
                        name.text = ssid
                        if let saved = self.editableWiFiPresets.first(where: { $0.ssid == ssid }) { channel.text = String(saved.channel) }
                        controller.reload()
                    }
                }.enabledWhen { editable && !manualReadPending }, at: 0)
            }
            let footer = preset == nil ? CWL("兼容信道通常保持 36。") : CWL("兼容信道通常保持 36。修改 Wi-Fi 名称将保存为新网络，原网络仍保留。")
            var sections = [SettingsSection(footer: footer, fields)]
            sections.append(SettingsSection([.action(preset == nil ? CWL("添加") : CWL("保存")) { commit() }.enabledWhen { editable }]))
            if let preset, self.connectionSettingsEditable {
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
            if loading { sections.append(SettingsSection([.info(CWL("密码"), CWL("请稍候"), icon: ConnectionItemIcon.field)])) }
            if self.passwordStatus.text?.isEmpty == false, self.activeWiFiForm == form {
                sections.append(SettingsSection([.note(self.passwordStatus)]))
            }
            return sections
        }
        editor = controller
        for field in [name, password, channel] {
            field.addAction(UIAction { _ in draftTouched = true; draftRevision += 1 }, for: .editingChanged)
            field.addAction(UIAction { _ in draftTouched = true; draftRevision += 1 }, for: .editingDidBegin)
        }
        open.addAction(UIAction { [weak controller] _ in
            draftTouched = true; draftRevision += 1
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
                    // Only prefill a new, untouched draft; a saved SSID is not a new network.
                    guard (name.text ?? "").isEmpty,
                          !self.editableWiFiPresets.contains(where: { $0.ssid == ssid }) else { return }
                    name.text = ssid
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

    // MARK: 输出方式

    private func batterySettingsRow() -> SettingsRow {
        .page("电池与 BMS", icon: ("battery.100", .systemGreen)) { [unowned self] in
            self.antBMS.settingsPage(extraDisplayRow: self.supportsProjectionBatteryDisplay ? self.projectionBatteryDisplayRow() : nil)
        }
    }

    private func projectionBatteryDisplayRow() -> SettingsRow {
        .page(CWL("BMS 显示内容"), icon: ("battery.100", .systemGreen)) { [unowned self] in
            self.page(CWL("BMS 显示内容")) { [unowned self] in self.projectionActivityBatterySections() }
        }
    }

    private var connectionOutputPageTitle: String {
        let outputMode = settingsOutputMode
        if outputMode == .browser { return CWL("浏览器设置") }
        if outputMode == .carLife || outputMode == .carLinkDirect || outputMode == .automotiveEasyConn {
            return CWL("车机设置")
        }
        return CWL("车机设置")
    }

    private func pendingModeOperationPage(_ title: String) -> SettingsPageController {
        page(title) { [unowned self] in
            [SettingsSection(settingsOutputName, footer: settingsNeedsLiveGeometryNotice, [])]
        }
    }
    private func pendingStoredAddress(_ key: String, fallback: String, title: String, placeholder: String? = nil) -> SettingsRow {
        let current = UserDefaults.standard.string(forKey: key) ?? fallback
        let draftKey = "nextAddress.\(key)"
        let field = UITextField()
        field.text = pendingConnectionSettings.value(draftKey, fallback: current)
        field.isEnabled = canStageConnectionSettings
        field.keyboardType = .numbersAndPunctuation
        field.returnKeyType = .done
        field.addTarget(field, action: #selector(UIResponder.resignFirstResponder), for: .editingDidEndOnExit)
        let toolbar = UIToolbar()
        toolbar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak field] _ in field?.resignFirstResponder() })]
        toolbar.sizeToFit(); field.inputAccessoryView = toolbar
        let scope = settingsOutputChoice
        field.addAction(UIAction { [weak self, weak field] _ in
            guard let self, let field, field.markedTextRange == nil, self.settingsOutputDiffers, self.settingsOutputChoice == scope else { return }
            self.stageConnectionSetting(draftKey, current: current, value: field.text ?? "", reload: false) {
                UserDefaults.standard.set($0, forKey: key)
            }
        }, for: [.editingChanged, .editingDidEnd])
        field.addAction(UIAction { [weak self] _ in DispatchQueue.main.async { self?.reloadVisibleSettings() } }, for: .editingDidEnd)
        return .field(title, field, placeholder: placeholder)
    }
    private func pendingStoredSwitch(_ key: String, defaultValue: Bool) -> UISwitch {
        let current = UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue
        let draftKey = "nextPreference.\(key)"
        let toggle = UISwitch()
        toggle.isOn = pendingConnectionSettings.value(draftKey, fallback: current)
        toggle.isEnabled = canStageConnectionSettings
        let scope = settingsOutputChoice
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle, self.settingsOutputDiffers, self.settingsOutputChoice == scope else { return }
            self.stageConnectionSetting(draftKey, current: current, value: toggle.isOn) { UserDefaults.standard.set($0, forKey: key) }
        }, for: .valueChanged)
        return toggle
    }
    private func pendingStoredMenu<T: Equatable>(_ key: String, current: T, items: [String], values: [T], apply: @escaping (T) -> Void) -> ChoiceMenu {
        let draftKey = "nextPreference.\(key)"
        let menu = ChoiceMenu(items: items, wrapsTitle: true)
        menu.selectedSegmentIndex = values.firstIndex(of: pendingConnectionSettings.value(draftKey, fallback: current)) ?? 0
        menu.isEnabled = canStageConnectionSettings
        let scope = settingsOutputChoice
        menu.addAction(UIAction { [weak self, weak menu] _ in
            guard let self, let menu, self.settingsOutputDiffers, self.settingsOutputChoice == scope,
                  values.indices.contains(menu.selectedSegmentIndex) else { return }
            self.stageConnectionSetting(draftKey, current: current, value: values[menu.selectedSegmentIndex], commit: apply)
        }, for: .valueChanged)
        return menu
    }
    private func pendingHeadUnitConnectionSections() -> [SettingsSection] {
        let mode = settingsOutputMode
        if let preset = settingsImportedVehicle {
            return [SettingsSection(preset.displayName, footer: settingsNeedsLiveGeometryNotice, [
                .info(CWL("车机 IP 地址"), preset.address, icon: ConnectionItemIcon.field)
            ])]
        }
        var rows: [SettingsRow] = []
        let address = CWL("车机 IP 地址")
        switch mode {
        case .browser:
            rows = [.field(CWL("HTTP 端口"), pendingField(videoOutputPortField)),
                    .control(CWL("浏览器性能"), icon: ("speedometer", .systemBlue), pendingChoice(performanceControl)),
                    .control(CWL("显示触摸点"), icon: ("hand.tap.fill", .systemOrange), pendingSwitch(showTouchesSwitch)),
                    .control(CWL("卡顿自动降级"), icon: ("arrow.clockwise", .systemGreen), pendingSwitch(autoRestartSwitch))]
        case .carLife: rows = [.field(address, pendingField(carLifeAddressField), placeholder: CWL("留空自动发现"))]
        case .carLinkDirect: rows = [.field(address, pendingField(carLinkHeadUnitAddressField), placeholder: CWL("留空使用 Wi-Fi 网关"))]
        case .ninebot, .ninebotSeven, .ninebot43:
            let suffix = mode == .ninebot ? ".5inch" : mode == .ninebotSeven ? ".7inch" : ""
            rows = [.field(address, pendingField(mode == .ninebot43 ? ninebot43AddressField : ninebotAddressField), placeholder: mode == .ninebot43 ? "192.168.169.1" : "192.168.1.1"),
                    .control(CWL("九号蓝牙自动唤醒"), icon: ("antenna.radiowaves.left.and.right", .systemBlue), pendingStoredSwitch(Self.ninebotVehicleAutoWakeKey + suffix, defaultValue: true)),
                    .guide(CWL("启动顺序"), icon: ("play.circle", .systemBlue), mode == .ninebot
                           ? CWL("连接车机 Wi-Fi，先启动本机 CarPlay。没有画面时，再到九号出行开启投屏导航。")
                           : CWL("加入车机 Wi-Fi 后，先在这里启动 CarPlay，再到九号出行开启投屏导航，并让九号出行留在后台。"))]
        case .tailing: rows = [.field(address, pendingField(tailingAddressField), placeholder: "192.168.1.1")]
        case .tailingSeven: rows = [.field(address, pendingField(tailingSevenAddressField), placeholder: CWL("留空自动发现"))]
        case .cfmoto5, .cfmoto62: rows = [.field(address, pendingField(cfmotoAddressField), placeholder: "留空尝试 .1")]
        case .zxmoto820r: rows = [.field(address, pendingField(eylinkAddressField), placeholder: "192.168.43.1")]
        case .zxmoto25, .zxmoto26:
            let key = "zxmoto.\(mode.rawValue)"
            rows = [pendingStoredAddress(key + ".address", fallback: mode.zxmotoPresetAddress ?? "", title: address),
                    pendingStoredAddress(key + ".port", fallback: "11111", title: CWL("镜像端口"))]
        default:
            if mode.zeehoProfile != nil {
                let field = mode == .qjSaisai450 ? qjZeehoAddressField : mode == .zeehoSEPlus ? zeehoSEPlusAddressField : zeehoAddressField
                let automatic = mode == .zeehoSEPlus ? zeehoSEPlusAutomaticSwitch : zeeho62AutomaticSwitch
                if mode != .qjSaisai450 && mode != .zeehoAE5i {
                    rows.append(.control("自动查找车机 IP", icon: ("network", .systemBlue), pendingSwitch(automatic)))
                }
                if mode == .zeehoAE5i || (mode != .qjSaisai450 && pendingConnectionSettings.value(pendingKey(automatic), fallback: automatic.isOn)) {
                    rows.append(.info("车机 IP", "连接时自动匹配，结果见日志", icon: ConnectionItemIcon.field))
                } else {
                    rows.append(.field(address, pendingField(field), placeholder: "192.168.0.1"))
                }
            } else if let profile = mode.motorcycleProfile {
                let key = "motorcycleIP-" + profile.rawValue
                if key == motorcycleLoadedAddressKey {
                    rows = [.field(address, pendingField(motorcycleAddressField), placeholder: profile.defaultAddress)]
                    if profile.usesEryaPorts {
                        rows += [.field(CWL("画面 TCP 端口"), pendingField(eryaVideoPortField)), .field(CWL("控制 TCP 端口"), pendingField(eryaControlPortField))]
                    }
                } else {
                    rows = [pendingStoredAddress(key, fallback: profile.defaultAddress, title: address, placeholder: CWL("留空自动查找"))]
                    if profile.usesEryaPorts {
                        rows += [pendingStoredAddress(key + "-videoPort", fallback: "11111", title: CWL("画面 TCP 端口")), pendingStoredAddress(key + "-controlPort", fallback: "11113", title: CWL("控制 TCP 端口"))]
                    }
                }
            }
        }
        if mode == .automotiveEasyConn {
            rows.append(.control("车机 Wi-Fi 自动启动（实验）", icon: ("bolt.circle", .systemBlue),
                pendingStoredMenu(AutomotiveEasyConnAdapter.autoStartKey, current: automotiveAutoStartEnabled,
                                  items: ["关闭", "仅已绑定车机（前台）"], values: [false, true]) { [weak self] value in
                    UserDefaults.standard.set(value, forKey: AutomotiveEasyConnAdapter.autoStartKey)
                    self?.deviceAutoStart.invalidate()
                    self?.deviceAutoStart.clearAutomotiveSuppression()
                    self?.ensureInstrumentAutoStartTimer()
                }))
        }
        var sections = [SettingsSection(settingsOutputName, footer: settingsNeedsLiveGeometryNotice, rows)]
        if mode.cfmoto || (mode.zeehoProfile != nil && mode != .qjSaisai450) || mode == .tailing || mode.ninebotMode != nil || mode == .shouqu || mode.motorcycleProfile?.autoStartPxcProfile != nil {
            sections.append(instrumentAutoStartSection(control: pendingSwitch(connectionAutoStartSwitch)))
        }
        return sections
    }
    fileprivate func headUnitPage() -> SettingsPageController {
        if modeControl.selectedSegmentIndex == 1 {
            if let draft = detachedConnectionDraft { return detachedOutputPage(draft.token) }
            return connectionEditorPage()
        }
        return page(connectionOutputPageTitle) { [unowned self] in
            if settingsOutputDiffers { return pendingHeadUnitConnectionSections() }
            var sections = headUnitConnectionSections()
            if supportsInstrumentAutoStart {
                sections.append(instrumentAutoStartSection(control: connectionAutoStartSwitch))
            }
            return sections
        }
    }

    private func reloadVehiclePresets() {
        let selected = importedVehicle?.id
        do {
            vehiclePresets = try vehiclePresetStore.load()
        } catch {
            log("车型预设读取失败：\(error.localizedDescription)")
        }
        let builtInCount = HeadUnitOutput.menuOrder.count
        headUnitOutput.replaceItems(HeadUnitOutput.menuOrder.map(\.title) + vehiclePresets.map(\.preset.displayName))
        var groups: [ChoiceMenu.Group] = []
        var packageIndexes: [String: Int] = [:]
        for (index, entry) in vehiclePresets.enumerated() {
            let menuIndex = builtInCount + index
            if let title = entry.groupName {
                let groupKey = (entry.source?.lowercased() ?? "") + "#" + entry.assetID
                if let groupIndex = packageIndexes[groupKey] {
                    let group = groups[groupIndex]
                    groups[groupIndex] = .init(title: group.title, indices: group.indices + [menuIndex])
                } else {
                    packageIndexes[groupKey] = groups.count
                    groups.append(.init(title: title, indices: [menuIndex]))
                }
            } else {
                groups.append(.init(title: "", indices: [menuIndex]))
            }
        }
        headUnitOutput.leadingGroups = groups
        if let selected {
            headUnitOutput.selectedSegmentIndex = vehiclePresets.firstIndex(where: { $0.id == selected })
                .map { HeadUnitOutput.menuOrder.count + $0 } ?? HeadUnitOutput.browser.menuIndex
        }
    }

    private func vehiclePresetsPage() -> SettingsPageController {
        page(CWL("车型预设")) { [unowned self] in
            guard connectionSettingsEditable else { return [SettingsSection(footer: editingLockedFooter, [])] }
            var actions: [SettingsRow] = [
                .control(CWL("自动更新车型预设"), automaticVehiclePresetUpdate),
                .action(CWL("从文件导入"), icon: ("folder", .systemBlue)) { [weak self] in
                    guard let self, self.connectionSettingsEditable else { return }
                    let type = UTType(exportedAs: "com.xmz28.carwithin.vehicle-preset", conformingTo: .json)
                    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [type], asCopy: true)
                    picker.delegate = self
                    self.vehiclePresetPicker = picker
                    (self.settingsNavigation?.topViewController ?? self).present(picker, animated: true)
                },
                .action(CWL("输入 GitHub 链接"), icon: ("link", .systemBlue)) { [weak self] in
                    self?.promptForVehiclePresetLink()
                }
            ]
            #if !targetEnvironment(macCatalyst)
            if DataScannerViewController.isSupported {
                actions.append(.action(CWL("扫描预设二维码"), icon: ("qrcode.viewfinder", .systemBlue)) { [weak self] in
                    self?.scanVehiclePresetLink()
                })
            }
            #endif
            let rows: [SettingsRow] = vehiclePresets.map { entry in
                var row = SettingsRow.action(entry.preset.displayName) { [weak self] in
                    self?.manageVehiclePreset(entry)
                }
                row.subtitle = {
                    [entry.groupName, "v\(entry.preset.revision)", entry.source ?? CWL("本地文件")]
                        .compactMap { $0 }.joined(separator: " · ")
                }
                row.onDelete = { [weak self] in self?.deleteVehiclePreset(entry.id) }
                return row
            }
            return [SettingsSection(actions), SettingsSection(CWL("已导入车型"), rows)]
        }
    }

    private func manageVehiclePreset(_ entry: VehiclePresetStore.Entry) {
        guard connectionSettingsEditable else { return }
        let prompt = UIAlertController(title: entry.preset.displayName,
                                       message: entry.source ?? CWL("本地文件"), preferredStyle: .alert)
        if let source = entry.source {
            prompt.addAction(UIAlertAction(title: CWL("检查预设更新"), style: .default) { [weak self] _ in
                self?.downloadVehiclePreset(source, updating: entry)
            })
        }
        prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        (settingsNavigation?.topViewController ?? self).present(prompt, animated: true)
    }

    private func deleteVehiclePreset(_ id: String) {
        guard connectionSettingsEditable else { return }
        do {
            try vehiclePresetStore.remove(id)
            reloadVehiclePresets()
            headUnitOutputChanged()
        } catch { alert(CWL("删除失败"), error.localizedDescription) }
    }

    private func importVehiclePresetFile(_ url: URL) {
        guard connectionSettingsEditable else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            guard url.pathExtension.lowercased() == "cwprofile" else { throw VehiclePreset.Failure.invalid }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: VehiclePreset.maximumBytes + 1) ?? Data()
            confirmVehiclePreset(try VehiclePresetPackage.decode(data), source: nil)
        } catch { alert(CWL("无法导入"), error.localizedDescription) }
    }

    private func promptForVehiclePresetLink() {
        guard connectionSettingsEditable else { return }
        let prompt = UIAlertController(title: CWL("输入 GitHub 链接"), message: nil, preferredStyle: .alert)
        prompt.addTextField { $0.placeholder = "github.com/owner/repo"; $0.keyboardType = .URL; $0.autocapitalizationType = .none }
        prompt.addAction(UIAlertAction(title: CWL("继续"), style: .default) { [weak self, weak prompt] _ in
            if let link = prompt?.textFields?.first?.text { self?.downloadVehiclePreset(link) }
        })
        prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        (settingsNavigation?.topViewController ?? self).present(prompt, animated: true)
    }

    #if !targetEnvironment(macCatalyst)
    private func scanVehiclePresetLink() {
        guard connectionSettingsEditable else { return }
        Task { @MainActor [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, self.connectionSettingsEditable else { return }
            guard granted, DataScannerViewController.isAvailable else {
                self.alert(CWL("相机不可用"), CWL("可以直接输入 GitHub 链接。"))
                return
            }
            let scanner = InstrumentQRScannerViewController(onLink: { [weak self] in
                self?.downloadVehiclePreset($0)
            }, onUnavailable: { [weak self] in
                self?.alert(CWL("相机不可用"), CWL("可以直接输入 GitHub 链接。"))
            })
            (self.settingsNavigation?.topViewController ?? self).present(UINavigationController(rootViewController: scanner), animated: true)
        }
    }
    #endif

    private func downloadVehiclePreset(_ link: String, updating entry: VehiclePresetStore.Entry? = nil) {
        guard connectionSettingsEditable else { return }
        Task { @MainActor [weak self] in
            do {
                let candidates = try await VehiclePresetDownload.candidates(link, matching: entry?.assetID)
                guard let self, self.connectionSettingsEditable else { return }
                guard let first = candidates.first else {
                    self.alert(CWL("无法下载预设"), CWL("该仓库的正式发布中没有可用的车型预设。"))
                    return
                }
                if candidates.count == 1 {
                    self.downloadVehiclePreset(first, updating: entry)
                } else {
                    let picker = UIAlertController(title: CWL("选择车型预设"), message: nil, preferredStyle: .alert)
                    for candidate in candidates {
                        picker.addAction(UIAlertAction(title: candidate.asset.name, style: .default) { [weak self] _ in
                            self?.downloadVehiclePreset(candidate)
                        })
                    }
                    picker.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
                    (self.settingsNavigation?.topViewController ?? self).present(picker, animated: true)
                }
            } catch { self?.alert(CWL("无法下载预设"), error.localizedDescription) }
        }
    }

    private func downloadVehiclePreset(_ candidate: VehiclePresetDownload.Candidate, updating entry: VehiclePresetStore.Entry? = nil) {
        guard connectionSettingsEditable else { return }
        Task { @MainActor [weak self] in
            do {
                let package = try await VehiclePresetDownload.download(candidate)
                guard let self, self.connectionSettingsEditable else { return }
                if let entry {
                    guard let next = package.profiles.first(where: { $0.id == entry.id }) else {
                        throw VehiclePreset.Failure.incompatible
                    }
                    if next.revision <= entry.preset.revision {
                        self.alert(CWL("车型预设"), CWL("当前预设已是最新版本。"))
                        return
                    }
                }
                self.confirmVehiclePreset(package, source: candidate.source, updating: entry.map { [$0.id] })
            } catch { self?.alert(CWL("无法下载预设"), error.localizedDescription) }
        }
    }

    private func confirmVehiclePreset(_ package: VehiclePresetPackage, source: String?, updating ids: Set<String>? = nil) {
        guard connectionSettingsEditable else { return }
        let profiles = package.profiles.filter { ids?.contains($0.id) ?? true }
        let sources = Set(profiles.compactMap { source ?? $0.updateRepository })
        let lines = profiles.map { preset in
            let controlProtocol = preset.protocolRules?.udpControl == true ? "UDP" : "TCP"
            let address = [preset.address, preset.controlPort.map { "\(controlProtocol) \($0)" }, preset.videoPort.map { "UDP \($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
            return "\(preset.displayName) · v\(preset.revision)\n\(preset.engine.rawValue) · \(address)"
        }
        let details = lines + (sources.isEmpty ? [CWL("本地文件")] : sources.sorted())
        let prompt = UIAlertController(title: package.title, message: details.joined(separator: "\n"), preferredStyle: .alert)
        prompt.addAction(UIAlertAction(title: ids == nil ? CWL("导入") : CWL("更新"), style: .default) { [weak self] _ in
            guard let self, self.connectionSettingsEditable else { return }
            do {
                try self.vehiclePresetStore.install(package, source: source, updating: ids)
                self.reloadVehiclePresets()
                self.headUnitOutputChanged()
            } catch { self.alert(CWL("无法导入"), error.localizedDescription) }
        })
        prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        (settingsNavigation?.topViewController ?? self).present(prompt, animated: true)
    }

    @objc private func vehiclePresetUpdateSwitchChanged() {
        guard connectionSettingsEditable else {
            automaticVehiclePresetUpdate.isOn = UserDefaults.standard.object(forKey: Self.vehiclePresetAutoUpdateKey) as? Bool ?? true
            return
        }
        UserDefaults.standard.set(automaticVehiclePresetUpdate.isOn, forKey: Self.vehiclePresetAutoUpdateKey)
        if automaticVehiclePresetUpdate.isOn {
            checkForVehiclePresetUpdates()
        } else {
            vehiclePresetUpdateTask?.cancel()
        }
    }

    private func checkForVehiclePresetUpdates() {
        guard automaticVehiclePresetUpdate.isOn, connectionSettingsEditable,
              UIApplication.shared.applicationState == .active, vehiclePresetUpdateTask == nil else { return }
        let defaults = UserDefaults.standard
        let dates = defaults.dictionary(forKey: Self.vehiclePresetCheckDatesKey) as? [String: Date] ?? [:]
        let entries = vehiclePresets.filter { $0.source != nil }
        guard !entries.isEmpty else { return }
        vehiclePresetUpdateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.vehiclePresetUpdateTask = nil }
            var checked = dates
            var changed = false
            for entry in entries {
                guard !Task.isCancelled, self.automaticVehiclePresetUpdate.isOn,
                      self.connectionSettingsEditable,
                      UIApplication.shared.applicationState == .active else { break }
                guard let source = entry.source else { continue }
                let key = source.lowercased() + "#" + entry.assetID
                guard checked[key].map({ Date().timeIntervalSince($0) >= 86_400 }) ?? true else { continue }
                do {
                    let candidates = try await VehiclePresetDownload.candidates(source, matching: entry.assetID)
                    if let candidate = candidates.first {
                        let package = try await VehiclePresetDownload.download(candidate)
                        guard !Task.isCancelled, self.automaticVehiclePresetUpdate.isOn,
                              self.connectionSettingsEditable,
                              UIApplication.shared.applicationState == .active else { break }
                        let ids = Set(self.vehiclePresets.filter {
                            $0.assetID == entry.assetID && $0.source?.lowercased() == source.lowercased()
                        }.map(\.id))
                        changed = try self.vehiclePresetStore.install(package, source: candidate.source, updating: ids, automatically: true) || changed
                    }
                    checked[key] = Date()
                } catch {
                    if !Task.isCancelled {
                        checked[key] = Date().addingTimeInterval(-82_800)
                        self.log("车型预设自动更新失败：\(error.localizedDescription)")
                    }
                }
            }
            defaults.set(checked, forKey: Self.vehiclePresetCheckDatesKey)
            if changed, self.connectionSettingsEditable {
                self.reloadVehiclePresets()
                self.headUnitOutputChanged()
            }
        }
    }

    private func deviceOutputOperationsPage() -> SettingsPageController {
        page(connectionOutputPageTitle) { [unowned self] in
            // Keep the operational page available during its own test/scan;
            // each real operation retains its original device-specific guards.
            // Ordinary connection parameters are edited only in the draft.
            let sections = headUnitConnectionSections(includePreferences: false)
            return [SettingsSection(footer: CWL("连接参数请在连接设置中编辑；此处仅管理当前实际设备。"), [])] + sections
        }
    }

    private func connectionPreferenceRows(_ include: Bool, _ rows: @autoclosure () -> [SettingsRow]) -> [SettingsRow] {
        include ? rows() : []
    }

    private func headUnitConnectionSections(includePreferences: Bool = true) -> [SettingsSection] {
        if let importedVehicle {
            return [SettingsSection(importedVehicle.displayName, [
                .info(CWL("车机 IP 地址"), importedVehicle.address, icon: ConnectionItemIcon.field),
                .note(importedVehicle.engine.usesDeclaredProtocol ? tailingStatus : ninebotStatus)
            ])]
        }
        switch outputMode {
        case .declaredProtocol: return []
        case .browser: return browserOutputSections(includePreferences: includePreferences)
        case .carLife: return carLifeOutputSections(includePreferences: includePreferences)
        case .carLinkDirect: return carLinkDirectSections(includePreferences: includePreferences)
        case .tailing: return tailingOutputSections(includePreferences: includePreferences)
        case .tailingSeven:
            return [SettingsSection(outputMode.title, footer: CWL("先加入车机 Wi-Fi，启动 CarPlay，再从车机手动进入投屏页面。留空时尝试当前网段的 .1；需要时填写车机实际地址。"), connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(tailingSevenAddressField), placeholder: CWL("留空自动发现"))]) + [
                .note(tailingStatus)
            ])]
        case .zxmoto820r:
            return [SettingsSection(outputMode.title, footer: "iPhone 加入 ZXMOTO 车机 Wi-Fi（热点名一般是 iteAP 或 ZXMOTO-…），在车机打开投屏导航后启动 CarPlay。820R 走 EYLink 协议：镜像走 TCP 11111（BSD socket 直连，失败会打印 errno），控制 TCP 11113；网关默认取手机 IP 网段的 .1（常见 192.168.21.1 或 192.168.43.1）。车机 OK 实测镜像窗口 800×368 @ 30 FPS；CarPlay 画布按 1600×736 声明后精确缩小 0.5，画面铺满无黑边。500RR 请改用「张雪 500RR（25）/（26）」预设（ZxMoto 实现）。BLE 扫码握手暂未实现，若手动连接无画面请提交日志。锁屏续投需在 iOS 的 CarPlay 设置中开启「锁定时允许 CarPlay」。", connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(eylinkAddressField), placeholder: "192.168.43.1")]) + [
                .action(CWL("重置 EYLink 连接"), icon: ("arrow.clockwise", .systemOrange)) { [unowned self] in
                    self.receiver.reconnectEylinkLink()
                    self.updateEylinkStatus(CWL("已手动重置 EYLink 链路，正在重连…"))
                },
                .note(eylinkStatus)
            ])]
        case .zxmoto25, .zxmoto26:
            return [SettingsSection(outputMode.title,
                footer: CWL("25款500RR 预设 192.168.13.1，26款500RR 预设 192.168.21.1，可手动修改。"), connectionPreferenceRows(includePreferences, [
                .field(CWL("车机 IP 地址"), pendingField(zxmotoAddressField), placeholder: "192.168.21.1"),
                .field(CWL("镜像端口"), pendingField(zxmotoPortField), placeholder: "11111")
            ]) + [.note(zxmotoStatus)])]
        case .zeeho, .zeehoAE4i, .zeehoAE6, .zeehoAE5i, .zeehoSEPlus, .zeehoAE2, .zeehoAE3, .qjSaisai450:
            let name: String
            switch outputMode {
            case .zeehoAE2: name = "极核 AE2 Pro 5 寸"
            case .zeehoSEPlus: name = "极核 AE4 SE+ 升级版 5/5.5 寸"
            case .qjSaisai450: name = outputMode.title
            case .zeehoAE4i: name = CWL("极核 AE4i Pro+ 6.2 寸（2048×968）")
            case .zeehoAE6: name = CWL("极核 AE6 Pro 6.2 寸（2048×968）")
            case .zeehoAE5i: name = "极核 AE5i/AE5i Pro 6.2 寸（1024×600）"
            case .zeehoAE3: name = CWL("极核 AE3 / AE3i 5 寸（1600×770）")
            default: name = "极核 AE4 MAX2+ 6.2 寸"
            }
            var rows: [SettingsRow] = []
            if includePreferences && outputMode != .zeehoAE5i && outputMode != .qjSaisai450 {
                rows.append(.control("自动查找车机 IP", icon: ("network", .systemBlue), pendingSwitch(outputMode == .zeehoSEPlus ? zeehoSEPlusAutomaticSwitch : zeeho62AutomaticSwitch)))
            }
            if outputMode != .qjSaisai450 {
                if outputMode != .zeehoAE5i && !running && !waitingForNetwork {
                    rows.append(.action(CWL("扫描车机（Bonjour）"), icon: ("dot.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                        self.scanZeehoDashes()
                    })
                }
                if let caps = UserDefaults.standard.string(forKey: ZeehoCapabilities.defaultsKey), !caps.isEmpty {
                    rows.append(.info(CWL("上次极核车机能力"), caps))
                }
            }
            if pendingConnectionSettings.value(pendingKey(outputMode == .zeehoSEPlus ? zeehoSEPlusAutomaticSwitch : zeeho62AutomaticSwitch), fallback: usesAutomaticZeehoAddress) {
                rows.append(.info("车机 IP", "连接时自动匹配，结果见日志", icon: ConnectionItemIcon.field))
            } else if includePreferences {
                rows.append(.field(CWL("车机 IP 地址"), pendingField(activeZeehoAddressField), placeholder: "192.168.0.1"))
            }
            rows.append(.note(zeehoStatus))
            if outputMode == .qjSaisai450 {
                return [SettingsSection(name, footer: CWL("先打开车机互联页面，让 iPhone 加入车机 Wi-Fi，再启动 CarPlay。"), rows)]
            }
            return [SettingsSection(name, footer: CWL("先在 DerPlay 点“启动本机 CarPlay”。若车机没出画，保持 DerPlay 运行，再去极核 APP 打开车机投屏导航。车机出画后立刻切回或划掉极核 APP。声音由 iPhone 或蓝牙输出。"), rows)]
        case .cfmoto5, .cfmoto62:
            return [SettingsSection(headUnitOutput.selectedTitle, footer: "iPhone 加入春风车机 Wi-Fi 并开启车机投屏，TCP 10920/10921/10922，探测 10930。留空 IP 时尝试同网段 .1，失败请填写实际车机 IP。", connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(cfmotoAddressField), placeholder: "留空尝试 .1")]) + [.note(cfmotoStatus)] + instrumentQRRows())]
        case .ninebot, .ninebotSeven, .ninebot43:
            let fiveInch = outputMode == .ninebot
            let startup = ninebotInstructions
            let keepOfficialApp = fiveInch
                ? CWL("没有画面时，保持 DerPlay 运行，再到九号出行开启投屏导航。车机出画后，可尝试从多任务界面划掉九号出行；若车机随之退出投屏，则该型号需要保留官方会话。")
                : CWL("九号出行必须保留在后台，不能从多任务界面划掉。")
            var instructions: [SettingsRow] = []
            if UIDevice.current.userInterfaceIdiom == .phone {
                instructions.append(.page(CWL("连接车辆蓝牙时打开 App"), icon: ("bolt.circle", .systemBlue)) { [unowned self] in
                    self.bikeLaunchAutomationPage()
                })
            }
            if offersNinebotVehicleAutoWake {
                if includePreferences {
                    instructions.append(.control(CWL("九号蓝牙自动唤醒"), icon: ("antenna.radiowaves.left.and.right", .systemBlue), ninebotVehicleAutoWakeSwitch))
                }
                if supportsNinebotVehicle {
                    instructions.append(.guide(CWL("配对说明"), icon: ("scooter", .systemBlue),
                        Self.ninebotVehicleInstructions + "\n" + CWL("切回九号出行可能覆盖活动密钥，届时可按提示重新配对。")))
                }
            }
            if !supportsNinebotVehicle || ninebotVehicle?.garage.selected == nil {
                instructions.append(.guide(CWL("启动顺序"), icon: ("play.circle", .systemBlue), startup))
                instructions.append(.guide(fiveInch ? CWL("没有画面时") : CWL("九号出行需保留后台"),
                                           icon: ("info.circle", .systemBlue), keepOfficialApp))
            }
            if fiveInch {
                instructions.append(.guide(CWL("端口被占用"), icon: ("exclamationmark.triangle", .systemOrange),
                    CWL("若提示 UDP 5012 被占用，先停止 DerPlay，退出九号出行投屏导航及其他投屏 App，再按上面的顺序重试。")))
            }
            if outputMode == .ninebot43, let report = NinebotOutput.lastProjectionReport {
                instructions.append(.guide(CWL("最近一次 4.3 寸投屏记录"), icon: ("doc.text", .systemGray), report))
            }
            return [
                SettingsSection(headUnitOutput.selectedTitle, connectionPreferenceRows(includePreferences, [
                    .field(CWL("车机 IP 地址"), pendingField(activeNinebotAddressField), placeholder: outputMode == .ninebot43 ? "192.168.169.1" : "192.168.1.1")
                ]) + [.note(ninebotStatus)]),
                SettingsSection(CWL("使用说明"), instructions)
            ]
        default:
            guard let profile = outputMode.motorcycleProfile else { return [] }
            var rows: [SettingsRow] = connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(motorcycleAddressField), placeholder: profile.defaultAddress.isEmpty ? CWL("留空自动查找") : profile.defaultAddress)]) + [.note(motorcycleStatus)]
            if profile.isAutomotiveEasyConn {
                rows.append(.action(automotiveTestActive ? "停止车机测试图案" : "独立连接车机并发送测试图案", icon: ("display", .systemBlue)) { [weak self] in self?.toggleVogeTestPattern() }.enabledWhen { [weak self] in
                    guard let self else { return false }; return self.automotiveTestActive || self.connectionSettingsEditable && !self.wifiJoinPending && !self.wifiAddSavePending
                })
                rows.append(.guide("无线亿连连接顺序", icon: ("info.circle", .systemBlue), "停车测试：车机打开无线亿连，iPhone 加入车机 Wi-Fi，或手动开启 iPhone 个人热点并让车机加入；允许本地网络。车机 IP 留空由 EasyConn 自动发现，也可填写已确认的设备 IP。可先独立发送测试图案，无需 MFi；看到图案后停止测试，再启动 CarPlay。声音走 iPhone 或蓝牙。"))
                rows.append(.guide("汽车亿连快捷指令", icon: ("bolt.circle", .systemBlue), "可在快捷指令查询实时 CarPlay / 汽车亿连状态；通过「连接汽车亿连测试图案」「停止汽车亿连测试图案」独立验证车机通道，或使用原有「启动本机 CarPlay」。状态查询不打开 App；控制动作沿用前台授权流程。"))
                if includePreferences {
                    rows.append(.control("车机 Wi-Fi 自动启动（实验）", icon: ("bolt.circle", .systemBlue), automotiveAutoStartMenu()))
                }
                rows.append(.action("匹配当前车机 Wi-Fi", icon: ConnectionItemIcon.wifi) { [weak self] in self?.matchAutomotiveNetwork() }.enabledWhen { [weak self] in self?.connectionSettingsEditable == true })
                if UIDevice.current.userInterfaceIdiom == .phone {
                    rows.append(.page("连接车辆蓝牙时打开 App", icon: ("bolt.circle", .systemBlue)) { [unowned self] in self.bikeLaunchAutomationPage() })
                }
                rows.append(.page("汽车发送记录", icon: ("clock.arrow.circlepath", .systemBlue)) { [unowned self] in self.automotiveSentProfilesPage() })
                rows.append(.action("加入车机 Wi-Fi", icon: ConnectionItemIcon.wifi, detail: { [weak self] in self?.ssidField.text }) { [weak self] in self?.confirmAutomotiveWiFiJoin() }.enabledWhen { [weak self] in
                    guard let self else { return false }; return self.connectionSettingsEditable && !self.wifiJoinPending
                })
            }
            if outputMode == .sundiroNS125LA {
                rows.append(.action(CWL("恢复车机投屏页"), icon: ("display", .systemBlue)) { [weak self] in
                    self?.restoreHondaMirror()
                }.enabledWhen { [weak self] in self?.running == true && self?.outputMode == .sundiroNS125LA })
            }
            if includePreferences && profile.usesEryaPorts {
                rows.append(.field(CWL("画面 TCP 端口"), pendingField(eryaVideoPortField), placeholder: "11111"))
                rows.append(.field(CWL("控制 TCP 端口"), pendingField(eryaControlPortField), placeholder: "11113"))
            }
            rows += instrumentQRRows()
            if profile.transport == .thinkerRide {
                let name = UserDefaults.standard.string(forKey: motorcycleBluetoothKey + "-name") ?? CWL("尚未选择")
                rows.append(.info(CWL("车机蓝牙"), name))
                rows.append(.action(CWL("扫描并选择车机蓝牙"), icon: ("antenna.radiowaves.left.and.right", .systemBlue)) { [unowned self] in
                    self.scanMotorcycleBluetooth()
                })
            }
            return [SettingsSection(profile.title, footer: profile.instructions, rows)]
        }
    }

    private func restoreHondaMirror() {
        guard running, outputMode == .sundiroNS125LA else { return }
        receiver.requestHondaMirrorPage { [weak self] sent in
            guard let self, self.running, self.outputMode == .sundiroNS125LA else { return }
            self.log(sent ? CWL("已请求恢复车机投屏页") : CWL("暂时无法恢复车机投屏页，请确认连接后重试"))
        }
    }

    private func bikeLaunchAutomationPage() -> SettingsPageController {
        page(CWL("连接车辆蓝牙时打开 App")) { [unowned self] in
            [SettingsSection(footer: CWL("iPhone 锁定时，系统可能要求先解锁。需要自动投屏时，请在车机设置中启用「检测到车机后自动启动」。"), [
                .guide(CWL("选择车辆蓝牙"), icon: ("antenna.radiowaves.left.and.right", .systemBlue),
                       CWL("在「快捷指令」的「自动化」中轻点 +，选择「蓝牙」，再选择自己的车辆和连接时触发。")),
                .guide(CWL("添加打开 App 的操作"), icon: ("app", .systemIndigo),
                       CWL("在 iOS 17 或更高版本上选择「立即运行」。添加「打开 DerPlay」操作并保存。在 iOS 16 上，连接后轻点通知确认运行。")),
                .guide(CWL("找不到车辆蓝牙时"), icon: ConnectionItemIcon.wifi,
                       CWL("可将触发条件改为「无线局域网」，选定车辆 Wi-Fi，再添加 DerPlay 的「启动本机 CarPlay」。动作会沿用 App 当前选中的输出档位。")),
                .externalLink(CWL("打开快捷指令"), icon: ("arrow.up.forward.app", .systemIndigo)) { [weak self] in
                    self?.openShortcutsForBikeLaunch()
                }
            ])]
        }
    }

    private func openShortcutsForBikeLaunch() {
        guard let navigation = settingsNavigation else { return }
        UIApplication.shared.open(URL(string: "shortcuts://")!) { [weak self, weak navigation] opened in
            guard let self, let navigation, self.settingsNavigation === navigation else { return }
            if opened {
                // A subsequent foreground launch can now run the usual dashboard detection.
                if navigation.parent === self { self.closeConnectionLayer() }
                else {
                    navigation.dismiss(animated: false) { [weak self] in
                        guard let self, self.settingsNavigation === navigation else { return }
                        self.settingsNavigation = nil
                        self.settingsDismissed()
                    }
                }
            } else {
                self.alert(CWL("无法打开快捷指令"), CWL("请在 iPhone 上安装或打开 Apple 的「快捷指令」，然后在「自动化」中添加车辆。"))
            }
        }
    }

    private func prepareExternalOutput(configuration: ReceiverConfiguration) {
        if outputMode == .browser && videoOutputSwitch.isOn { browserViewersLabel.text = CWL("等待浏览器连接…") }
        if configuration.eylinkProfile != nil { updateEylinkStatus(CWL("正在连接车机…")) }
        if configuration.zeehoAddress != nil { updateZeehoStatus(CWL("正在连接极核车机…")) }
        if configuration.motorcycleProfile != nil {
            updateMotorcycleStatus(outputMode == .automotiveEasyConn ? CWL("正在连接亿连设备…") : CWL("正在连接摩托车车机…"))
        }
        if configuration.cfmotoProfile != nil { updateCfmotoStatus("正在推流到春风车机…") }
        if configuration.ninebotAddress != nil { updateNinebotStatus(CWL("正在连接九号车机…")) }
        if configuration.tailingAddress != nil || configuration.tailingSevenAddress != nil { updateTailingStatus(CWL("正在连接台铃车机…")) }
        if configuration.declaredProtocolOutput != nil { updateTailingStatus(CWL("正在连接车机…")) }
        if configuration.zxmotoAddress != nil { updateZxMotoStatus(CWL("正在连接 ZxMoto 车机…")) }
        if configuration.carLinkHeadUnitAddress != nil { updateCarLinkStatus(CWL("正在连接 CarLink 车机…")) }
        if configuration.carLifeEnabled {
            updateCarLifeStatus(CWL("正在等待车机连接…"))
        }
    }

    @objc private func audioRouteChanged(_ notification: Notification) {
        let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
        let previous = (notification.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription)?.outputs.map { $0.portType.rawValue }.joined(separator: ",") ?? "unknown"
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.log("F04 route change: reason=\(reason.map { String($0) } ?? "unknown") previous=\(previous)")
            self.logScreenCaptureDiagnostics("audioRouteChanged")
            self.refreshHandlebarBluetooth()
            self.log("当前声音路由：\(self.audioRouteDescription)")
            self.reloadVisibleSettings()
        }
    }

    private func tailingOutputSections(includePreferences: Bool = true) -> [SettingsSection] {
        [
            SettingsSection(CWL("台铃 4.3 寸"), footer: CWL("适用于 TL-DASH-V2 车机。iPhone 加入车机 Wi-Fi，在「Wi-Fi 与网络」填写该网络信息；开启车机投屏后启动 CarPlay。请先退出其他投屏 App。"), connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(tailingAddressField), placeholder: "192.168.1.1")])),
            SettingsSection(footer: CWL("车机输出固定为 480×272、JPEG，最高 20 FPS。本机 CarPlay 使用 H.264、960×544、30 FPS。声音由 iPhone／蓝牙输出；车机不回传触控。"), [.note(tailingStatus)])
        ]
    }

    private func carLifeOutputSections(includePreferences: Bool = true) -> [SettingsSection] {
        [
            SettingsSection("CarLife", footer: CWL("车机与 iPhone 连同一个 Wi-Fi，打开车机上的 CarLife 后启动 CarPlay。H.264。本机自动尺寸/帧率先等待已认证车机 INIT。方向默认为车机请求；若车机横屏仍报告竖屏宽高，可停止后选择横屏，再连接。此选择仅设置原生画布，不是车机实际方向上报。"), connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(carLifeAddressField), placeholder: CWL("留空自动发现"))])),
            SettingsSection(CWL("连接状态"), footer: CWL("CarLife 传输画面和触控。原生音频开启时使用已协商的 CarPlay 音频通道，关闭时由 iPhone 系统音频路由负责。"), [.note(carLifeStatus)])
        ]
    }

    private func carLinkDirectSections(includePreferences: Bool = true) -> [SettingsSection] {
        [
            SettingsSection(HeadUnitOutput.carLinkDirect.title, footer: CWL("使用车机热点时可以留空。共用路由器时请填写车机 IP。自动取得的网关地址仅用于尝试连接。"), connectionPreferenceRows(includePreferences, [.field(CWL("车机 IP 地址"), pendingField(carLinkHeadUnitAddressField), placeholder: CWL("留空使用 Wi-Fi 网关"))]) + [
                .info(manualCarLinkAddress.isEmpty ? CWL("Wi-Fi 网关（自动）") : CWL("连接地址"),
                       carLinkAddress.isEmpty ? CWL("未取得 IPv4 地址") : carLinkAddress, icon: ConnectionItemIcon.field)
            ]),
            SettingsSection(CWL("连接状态"), footer: CWL("画面和触控通过 CarLink 传输。声音由 iPhone 或车机蓝牙播放。") + "\n\nPowered by OpenXPlay.", [.note(carLinkStatus)])
        ]
    }

    private func presentCarLinkPairing(_ request: CarLinkDirect.PairingRequest, id: UUID) {
        guard running, outputMode == .carLinkDirect else { return }
        let title = request == .pin ? CWL("输入 CarLink 配对码") : CWL("替换 CarLink 配对")
        let message = request == .pin ? CWL("输入车机屏幕上显示的六位数字。") : CWL("车机请求替换此前保存的配对。请核对车机后再确认。")
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let confirm = UIAlertAction(title: CWL("确认"), style: .default) { [weak self, weak alert] _ in
            let value = request == .pin ? (alert?.textFields?.first?.text ?? "") : "approve"
            self?.receiver.replyToCarLinkPairing(value, request: id)
        }
        if request == .pin {
            confirm.isEnabled = false
            alert.addTextField { field in
                field.keyboardType = .numberPad
                field.isSecureTextEntry = true
                field.addAction(UIAction { [weak field, weak confirm] _ in
                    let bytes = field?.text?.utf8 ?? "".utf8
                    confirm?.isEnabled = bytes.count == 6 && bytes.allSatisfy { (48...57).contains($0) }
                }, for: .editingChanged)
            }
        }
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel) { [weak self] _ in
            self?.receiver.replyToCarLinkPairing("", request: id)
        })
        alert.addAction(confirm)
        var presenter: UIViewController = settingsNavigation ?? self
        while let presented = presenter.presentedViewController { presenter = presented }
        carLinkPairingAlert = alert
        presenter.present(alert, animated: true)
    }

    private func browserOutputSections(includePreferences: Bool = true) -> [SettingsSection] {
        guard videoOutputSwitch.isOn else { return [] }
        var httpRows: [SettingsRow] = connectionPreferenceRows(includePreferences, [.field(CWL("HTTP 端口"), pendingField(videoOutputPortField))]) + [browserAddressRow(secure: false)]
        httpRows.append(.action(CWL("刷新地址"), icon: ("arrow.clockwise", .systemBlue)) { [unowned self] in
                self.refreshNetworkAddresses()
                self.reloadVisibleSettings()
            })
        httpRows.append(.action(CWL("在本机浏览器打开")) { [unowned self] in
            guard self.running, let url = self.localBrowserURL else {
                self.alert(CWL("请先启动 CarPlay"), CWL("启动后就可以在本机浏览器查看画面。"))
                return
            }
            UIApplication.shared.open(url)
        })
        var sections = [SettingsSection(CWL("HTTP · 兼容模式"), httpRows)]
        if includePreferences {
            sections.append(SettingsSection(CWL("高级"), footer: CWL("浏览器性能默认自动。低延迟频繁跳帧时会回到兼容模式。") + "\n" + CWL("浏览器画面持续卡顿时，自动以更轻的画面重启 CarPlay（先降到 30 FPS，再降到 720P），每次连接最多两次。"), [
                .control(CWL("浏览器性能"), icon: ("speedometer", .systemBlue), pendingChoice(performanceControl)),
                .control(CWL("显示触摸点"), icon: ("hand.tap.fill", .systemOrange), pendingSwitch(showTouchesSwitch)),
                .control(CWL("卡顿自动降级"), icon: ("arrow.clockwise", .systemGreen), pendingSwitch(autoRestartSwitch))
            ]))
        }
        sections.append(SettingsSection([.page(CWL("浏览器播放统计"), icon: ("chart.bar.xaxis", .systemBlue)) { [unowned self] in self.browserPlayerStatsPage() }]))
        return sections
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
        guard modeControl.selectedSegmentIndex != 1, connectionSettingsEditable else { httpsMode.selectedSegmentIndex = HTTPSConfiguration.mode.rawValue; return }
        HTTPSConfiguration.mode = HTTPSConfiguration.Mode(rawValue: httpsMode.selectedSegmentIndex) ?? .local
        refreshVideoOutputSummary(); reloadVisibleSettings()
    }

    @objc private func saveHTTPSFields() {
        guard modeControl.selectedSegmentIndex != 1, connectionSettingsEditable else { return }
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
        if modeControl.selectedSegmentIndex == 1 { return httpsCredentialPage() }
        if settingsOutputDiffers {
            return page(CWL("HTTPS 设置")) { [unowned self] in
                [SettingsSection(CWL("地址与证书"), footer: settingsNeedsLiveGeometryNotice, [
                    .info(CWL("地址方案"), httpsMode.selectedTitle, icon: ("globe", .systemTeal)),
                    .field(CWL("HTTPS 端口"), pendingField(secureVideoOutputPortField)),
                    .page(CWL("证书安装说明"), icon: ("doc.text", .systemBlue)) { [unowned self] in self.httpsHelpPage() }
                ])]
            }
        }
        let controller = page(CWL("HTTPS 设置")) { [unowned self] in
            self.httpsMode.isEnabled = self.connectionSettingsEditable
            self.httpsDomainField.isEnabled = self.connectionSettingsEditable
            self.httpsTokenField.isEnabled = self.connectionSettingsEditable
            var sections = [SettingsSection(CWL("地址与证书"), footer: self.editingLockedFooter ?? CWL("本地 IP 和 sslip.io 使用这台设备的本地根证书。DuckDNS 可使用自行申请的公开 CA 证书。"), [
                .control(CWL("地址方案"), icon: ("globe", .systemTeal), self.httpsMode),
                .field(CWL("HTTPS 端口"), self.pendingField(self.secureVideoOutputPortField)), self.browserAddressRow(secure: true),
                .action(CWL("复制证书配置地址")) { [unowned self] in
                    guard self.running, self.videoOutputSwitch.isOn, let address = self.browserURL else {
                        self.alert(CWL("无法复制地址"), CWL("请先启动 CarPlay 并连接 Wi-Fi。")); return
                    }
                    UIPasteboard.general.string = address + "/https-setup"
                }
            ])]
            switch HTTPSConfiguration.mode {
            case .local:
                sections.append(SettingsSection(footer: CWL("在接收设备的 HTTP 页面点「配置 HTTPS」，安装并信任本机根证书。"), [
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

    // Sender credentials are shared device resources, not connection preferences.
    // Use a separate field without the legacy editingDidEnd/onLeave writebacks.
    private func httpsCredentialPage() -> SettingsPageController {
        guard canRestoreConnectionProfile else {
            return page(CWL("HTTPS 设置")) { [unowned self] in [SettingsSection(footer: self.profileMessage(DerPlayProfileError.unavailable), [])] }
        }
        let credentialDomain = HTTPSConfiguration.domain
        let token = UITextField()
        token.isSecureTextEntry = true
        token.placeholder = "Token"
        token.text = (try? HTTPSConfiguration.secret("duckToken")).flatMap { String(data: $0, encoding: .utf8) }
        return page(CWL("HTTPS 设置")) { [unowned self] in
            guard modeControl.selectedSegmentIndex == 1, canRestoreConnectionProfile else {
                return [SettingsSection(footer: profileMessage(DerPlayProfileError.unavailable), [])]
            }
            var sections = [SettingsSection(CWL("地址与证书"), footer: CWL("连接参数请在连接设置中编辑；此处仅管理当前实际设备。"), [
                .info(CWL("地址方案"), httpsMode.selectedTitle, icon: ("globe", .systemTeal)),
                .info(CWL("HTTPS 端口"), secureBrowserPort.map(String.init) ?? "—"),
                browserAddressRow(secure: true),
                .page(CWL("证书安装说明"), icon: ("doc.text", .systemBlue)) { [unowned self] in self.httpsHelpPage() }
            ])]
            if HTTPSConfiguration.mode == .duckDNS {
                sections.append(SettingsSection("DuckDNS", footer: CWL("凭证、配对及实时画布校准属于独立设备管理，不随草稿保存或应用。"), [
                    .info(CWL("域名"), HTTPSConfiguration.domain),
                    .externalLink(CWL("注册或管理域名"), icon: ("link", .systemBlue)) { UIApplication.shared.open(URL(string: "https://www.duckdns.org")!) },
                    .field("Token", token),
                    .action(CWL("保存")) { [weak self, weak token] in
                        guard let self, let token, self.canRestoreConnectionProfile, self.modeControl.selectedSegmentIndex == 1,
                              HTTPSConfiguration.mode == .duckDNS, HTTPSConfiguration.domain == credentialDomain else { return }
                        token.resignFirstResponder()
                        do {
                            try HTTPSConfiguration.saveSecret(Data((token.text ?? "").utf8), name: "duckToken")
                            self.httpsStatus.text = CWL("配置已保存，停止并重新启动 CarPlay 后使用新证书或地址。")
                        } catch { self.httpsStatus.text = CWL("无法安全保存 Token，请重试。") }
                    },
                    .action(CWL("更新到当前 IP")) { [weak self] in self?.updateDuckDNS() },
                    .action(CWL("导入 P12 证书")) { [weak self] in self?.chooseHTTPSCertificate() },
                    .info(CWL("证书文件"), (try? HTTPSConfiguration.secret("certificate")) == nil ? CWL("尚未导入") : CWL("已保存，启动时校验"))
                ]))
            }
            sections.append(SettingsSection([.note(httpsStatus), .note(portStatus)]))
            return sections
        }
    }

    private func updateDuckDNS() {
        guard connectionSettingsEditable, let address = browserAddress else { httpsStatus.text = CWL("请先停止 CarPlay，并连接 Wi-Fi。"); return }
        if modeControl.selectedSegmentIndex == 1 {
            guard canRestoreConnectionProfile, HTTPSConfiguration.mode == .duckDNS else { return }
        } else {
            saveHTTPSFields()
            guard HTTPSConfiguration.normalizedDomain(httpsDomainField.text ?? "") != nil else { return }
        }
        guard HTTPSConfiguration.normalizedDomain(HTTPSConfiguration.domain) != nil else { return }
        httpsStatus.text = CWL("正在更新解析…")
        Task { [weak self] in
            do { try await HTTPSConfiguration.updateDNS(address: address); self?.httpsStatus.text = CWL("解析已更新到 {1}，DNS 缓存生效可能需要稍等。", [String(describing: address)]) }
            catch { self?.httpsStatus.text = error.localizedDescription }
        }
    }

    private func chooseHTTPSCertificate() {
        guard connectionSettingsEditable else { return }
        if modeControl.selectedSegmentIndex == 1 {
            guard canRestoreConnectionProfile, HTTPSConfiguration.mode == .duckDNS else { return }
        } else {
            saveHTTPSFields()
            guard HTTPSConfiguration.normalizedDomain(httpsDomainField.text ?? "") != nil else { httpsStatus.text = CWL("请先填写有效域名。"); return }
        }
        guard HTTPSConfiguration.normalizedDomain(HTTPSConfiguration.domain) != nil else { httpsStatus.text = CWL("请先填写有效域名。"); return }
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

    private func fullscreenGeometryEvidencePage() -> SettingsPageController {
        page("画面结构诊断") { [unowned self] in
            [SettingsSection([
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
                }
            ])]
        }
    }

    private func reportCurrentAudioEvidence() {
        guard running, let startupID = localStartupID else { return }
        if isLocalCarPlayOnly, !carPlayAudioChannelEnabled {
            log("Audio evidence: music/navigation/Siri/call/microphone use native system route; no DerPlay audio SETUP claim")
            return
        }
        guard let mode = genericAudioEvidenceMode else { return }
        if !carPlayAudioChannelEnabled {
            log("Audio evidence: native system route selected; DerPlay audio channel disabled")
            return
        }
        receiver.readAudioEvidence(mode: mode) { [weak self] streams, channels in
            guard let self, self.running, self.localStartupID == startupID else { return }
            let channelText = channels.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
            switch mode {
            case .browser:
                if self.isLocalCarPlayOnly {
                    let route = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
                    self.log("Local native audio route: \(route)")
                } else {
                    self.log("Browser destination current channels: \(self.reportedBrowserDisplay?.audioCurrentChannels.map(String.init) ?? "unknown")")
                }
            case .carLife:
                self.log("CarLife queued PCM channel configuration: \(channelText.isEmpty ? "unknown" : channelText)")
            case .genericEasyConn:
                self.log("EasyConn acknowledged local PCM channel configuration: \(channelText.isEmpty ? "unknown" : channelText)")
            }
            if streams.isEmpty { self.log("Audio evidence: no accepted native audio stream currently available") }
            for stream in streams {
                self.log("Audio SETUP \(stream.stream) \(stream.category) \(stream.codec) \(stream.sampleRate)Hz/\(stream.channels)ch output=\(stream.outputRoute) inputRequested=\(stream.inputRequested) initialInput=\(stream.initialInputRoute) localMicSubmission=\(stream.submittedMicrophoneSource ?? "unknown")")
                if let observed = stream.observedOutput {
                    self.log("Audio current submission: stream=\(stream.stream) stage=\(observed.stage) format=\(observed.representation) rate=\(observed.sampleRate.map { String($0) } ?? "unknown") channels=\(observed.channels.map(String.init) ?? "unknown") bits=\(observed.bitsPerChannel.map(String.init) ?? "unknown") interleaved=\(observed.interleaved.map { String($0) } ?? "unknown") shapeMatchesSETUP=\(stream.outputMatchesSetupShape.map { String($0) } ?? "unknown"); remote playback unverified")
                }
            }
        }
    }

    fileprivate func logPage() -> SettingsPageController {
        let controller = page(CWL("日志")) { [unowned self] in
            let debugEnabled = LocalDiagnosticLog.isDebugModeEnabled
            let footer = debugEnabled
                ? CWL("最近 200 条。调试模式已开启，可以查看和分享已存储的日志。")
                : CWL("最近 200 条。调试模式已关闭，诊断日志仍可导出。")
            var sections = [
                SettingsSection(footer: footer, [.view(logView)]),
                SettingsSection([.page("iAP2 结构诊断", icon: ("waveform", .systemBlue)) { [unowned self] in self.mediaEvidencePage() },
                                 .page("画面结构诊断", icon: ("rectangle.dashed", .systemBlue)) { [unowned self] in self.fullscreenGeometryEvidencePage() },
                                 .page(CWL("调试模式"), icon: ("ant.fill", .systemOrange), detail: {
                    LocalDiagnosticLog.isDebugModeEnabled ? CWL("已开启") : CWL("已关闭")
                }) { [unowned self] in
                    self.debugModePage()
                }, .action(CWL("复制最近日志"), icon: ("doc.on.doc.fill", .systemBlue)) { [unowned self] in
                    self.copyLog(); self.alert(CWL("已复制"), CWL("日志已复制到剪贴板。"))
                }, .action(CWL("导出最近日志"), icon: ("square.and.arrow.up", .systemBlue)) { [unowned self] in
                    self.exportOrShareSessionLogs()
                }
                ])
            ]
            if supportsNinebotVehicle {
                sections.append(SettingsSection([
                    .page(CWL("九号蓝牙日志"), icon: ("antenna.radiowaves.left.and.right", .systemBlue), detail: { [unowned self] in
                        guard let logs = self.ninebotVehicle?.debugLogs, !logs.isEmpty else { return nil }
                        return "\(logs.count)"
                    }) { [unowned self] in self.ninebotVehicleLogPage() }
                ]))
            }
            return sections
        }
        logView.constraints.filter { $0.firstAttribute == .height }.forEach { $0.constant = 380 }
        controller.onAppear = { [unowned self] in
            self.reportCurrentAudioEvidence()
            self.logView.text = self.lines.joined(separator: "\n")
            if !self.logView.text.isEmpty { self.logView.scrollRangeToVisible(NSRange(location: self.logView.text.utf16.count - 1, length: 1)) }
        }
        return controller
    }

    fileprivate func debugModePage() -> SettingsPageController {
        page(CWL("调试模式")) { [unowned self] in
            let sizeDetail: () -> String? = {
                DiagnosticLogStore.formatByteCount(LocalDiagnosticLog.storageSummary().totalBytes)
            }
            let fileDetail: () -> String? = {
                let count = LocalDiagnosticLog.storageSummary().fileCount
                return count > 0 ? CWL("{1} 个文件", [String(count)]) : CWL("暂无文件")
            }
            return [
                SettingsSection(
                    footer: CWL("开启后最多保留 4 天的日志，每天最多 4 MB，达到上限时保留较新的记录。关闭后继续保留简短的诊断日志。"),
                    [
                        .control(CWL("调试模式"), icon: ("ant.fill", .systemOrange), self.debugModeSwitch)
                    ]
                ),
                SettingsSection(
                    CWL("日志存储"),
                    footer: CWL("清理将删除已保留在存储中的全部日志文件。"),
                    [
                        SettingsRow(title: CWL("日志存储占用"), detail: sizeDetail, kind: .info),
                        .page(CWL("查看日志"), icon: ("doc.text.magnifyingglass", .systemBlue), detail: fileDetail) {
                            DebugLogViewerController()
                        },
                        .action(CWL("分享日志"), icon: ("square.and.arrow.up", .systemBlue)) { [unowned self] in
                            self.shareStoredLogs()
                        },
                        .action(CWL("一键清理日志"), icon: ("trash.fill", .systemRed), destructive: true) { [unowned self] in
                            self.clearStoredLogs()
                        }
                    ]
                )
            ]
        }
    }

    @objc private func debugModeChanged() {
        let enabled = debugModeSwitch.isOn
        LocalDiagnosticLog.isDebugModeEnabled = enabled
        if enabled {
            log(CWL("调试模式已开启，正在保留更多诊断日志")) { [weak self] in
                (self?.settingsNavigation?.topViewController as? SettingsPageController)?.refreshDetails()
            }
        } else {
            log(CWL("调试模式已关闭，继续保留简短的诊断日志"))
            (settingsNavigation?.topViewController as? SettingsPageController)?.refreshDetails()
        }
    }

    private func shareStoredLogs() {
        LocalDiagnosticLog.export { [weak self] url in
            guard let self else { return }
            guard let url else {
                self.alert(CWL("暂无已存储的日志"), CWL("请先开启「调试模式」并运行后再分享，或在「日志」页面复制当前会话日志。"))
                return
            }
            self.presentShareSheet(for: url)
        }
    }

    private func exportOrShareSessionLogs() {
        if outputMode.motorcycleProfile?.motoplayInitialCanvas != nil {
            let plan = (running ? liveDisplay : nil) ?? planDisplay(for: targetScreen)
            log("\(outputMode.title) · 诊断摘要 · 源画布 \(plan.width)×\(plan.height) · \(motorcycleStatus.text ?? "")") { [weak self] in
                self?.shareExportedSessionLogs()
            }
        } else { shareExportedSessionLogs() }
    }

    private func shareExportedSessionLogs() {
        LocalDiagnosticLog.export { [weak self] url in
            guard let self else { return }
            if let url {
                self.presentShareSheet(for: url)
                return
            }
            LocalDiagnosticLog.exportTransientLines(self.lines) { [weak self] transientURL in
                guard let self else { return }
                guard let transientURL else {
                    self.alert(CWL("暂无日志"), CWL("当前没有可导出的日志。"))
                    return
                }
                self.presentShareSheet(for: transientURL)
            }
        }
    }

    private func presentShareSheet(for url: URL) {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController { presenter = next }
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1
        )
        presenter.present(sheet, animated: true)
    }

    private func clearStoredLogs() {
        LocalDiagnosticLog.clear { [weak self] in
            guard let self else { return }
            self.reloadVisibleSettings()
            self.alert(CWL("已清理"), CWL("已清空全部存储日志。"))
        }
    }

    private func instrumentAutoStartSection(control: UISwitch) -> SettingsSection {
        SettingsSection(CWL("车机自动启动（实验）"), footer: CWL("默认关闭。支持的档位会在车机设置显示此开关。加入车机 Wi-Fi 后，退出设置并保持 App 在前台。收到车机应答后会自动启动。手动停止后，可重新打开开关以在同一网络重试。"), [
            .control(CWL("检测到车机后自动启动"), icon: ("bolt.car.fill", .systemOrange), control)
        ])
    }

    private func aboutDeviceSection() -> SettingsSection {
        var system = utsname(); uname(&system)
        let model = withUnsafeBytes(of: &system.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        return SettingsSection([
            .page(CWL("项目反馈"), icon: ("envelope", .systemOrange)) { ContributionsViewController() },
            .page(CWL("日志"), icon: ("doc.text.fill", .systemGray)) { [unowned self] in self.logPage() },
            .info(CWL("设备"), "\(model) · iOS \(UIDevice.current.systemVersion)", icon: ("iphone", .systemGray)),
            .info(CWL("MFi 证书"), identity != nil ? CWL("已载入") : CWL("未载入"), icon: ("checkmark.shield", .systemGreen))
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
        scheduleDashboardRefresh()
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
                SettingsSection(nil, footer: nil, centered: true, self.aboutDeviceSection().rows + self.aboutLinks())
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
        version.text = Self.runtimeBuildIdentity.components(separatedBy: " · Git ").first
        version.numberOfLines = 0
        version.lineBreakMode = .byCharWrapping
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
        } else if controller === vehiclePresetPicker { vehiclePresetPicker = nil }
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
        if controller === vehiclePresetPicker {
            vehiclePresetPicker = nil
            guard let url = urls.first else { return }
            let presentImport: () -> Void = { [weak self] in self?.importVehiclePresetFile(url) }
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true, completion: presentImport)
            } else {
                DispatchQueue.main.async(execute: presentImport)
            }
            return
        }
        guard let url = urls.first, connectionSettingsEditable,
              modeControl.selectedSegmentIndex != 1 || (canRestoreConnectionProfile && HTTPSConfiguration.mode == .duckDNS) else { return }
        let certificateDomain = HTTPSConfiguration.domain
        let certificateMode = modeControl.selectedSegmentIndex
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024,
              let data = try? Data(contentsOf: url) else { alert(CWL("无法导入"), CWL("请选择不超过 512 KB 的 P12 证书。")); return }
        let prompt = UIAlertController(title: CWL("证书密码"), message: CWL("密码与证书仅保存在本机 Keychain。"), preferredStyle: .alert)
        prompt.addTextField { $0.isSecureTextEntry = true; $0.placeholder = CWL("P12 密码，可为空") }
        prompt.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        prompt.addAction(UIAlertAction(title: CWL("导入"), style: .default) { [weak self, weak prompt] _ in
            guard let self, self.connectionSettingsEditable, self.modeControl.selectedSegmentIndex == certificateMode,
                  HTTPSConfiguration.domain == certificateDomain,
                  certificateMode != 1 || (self.canRestoreConnectionProfile && HTTPSConfiguration.mode == .duckDNS) else { return }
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
            let detachedOnly = detachedConnectionDraft != nil || connectionDraftUnavailable
            settingsNavigation = nil
            connectionEditor = nil
            leaveConnectionDraft()
            if detachedOnly { refreshConnectionProfilePresentation() } else { settingsDismissed() }
        }
    }
}

extension ReceiverViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let purpose = photoImportPurpose
        photoImportPurpose = nil
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true)
            return
        }
        let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        picker.dismiss(animated: true) { [weak self] in
            guard let self else { return }
            switch purpose {
            case .homeBackdrop(let previewSize):
                self.importHomeBackdrop(from: provider, typeIdentifier: identifier, previewSize: previewSize)
            case .draftVehicleIcon(let token):
                self.importVehicleIcon(from: provider, typeIdentifier: identifier, draftToken: token)
            case .vehicleIcon:
                self.importVehicleIcon(from: provider, typeIdentifier: identifier)
            case .none: return
            }
        }
    }

    private func importVehicleIcon(from provider: NSItemProvider, typeIdentifier: String, draftToken: UUID? = nil) {
        importingVehicleIcon = true
        reloadVisibleSettings()
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] url, _ in
            let png = url.flatMap(Self.vehicleIconPNG(at:))
            DispatchQueue.main.async {
                guard let self else { return }
                self.importingVehicleIcon = false
                defer { self.reloadVisibleSettings() }
                guard let png else {
                    self.alert(CWL("无法读取图片"), CWL("请选择另一张照片再试。"))
                    return
                }
                if let draftToken {
                    self.editDetachedConnection(draftToken) { try $0.setDraftPreference(Self.customVehicleIconKey, png) }
                } else { self.setNextVehicleIcon(png) }
            }
        }
    }

    private func importHomeBackdrop(from provider: NSItemProvider, typeIdentifier: String, previewSize: CGSize) {
        importingHomeBackdrop = true
        reloadVisibleSettings()
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { [weak self] url, _ in
            let png = url.flatMap(Self.homeBackdropPNG(at:))
            DispatchQueue.main.async {
                guard let self else { return }
                self.importingHomeBackdrop = false
                defer { self.reloadVisibleSettings() }
                guard let png, let image = UIImage(data: png) else {
                    self.alert(CWL("无法读取图片"), CWL("请选择另一张照片再试。"))
                    return
                }
                // Do not commit a new source or reuse the old crop until confirmed.
                self.presentHomePreviewCropEditor(for: image, previewSize: previewSize, newBackground: png)
            }
        }
    }
}

#if !targetEnvironment(macCatalyst)
private final class InstrumentQRScannerViewController: UIViewController, DataScannerViewControllerDelegate {
    private let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                    isGuidanceEnabled: true)
    private let handler: (String) -> (() -> Void)?
    private let scannerTitle: String
    private let onUnavailable: () -> Void
    private var finished = false

    init(onRead: @escaping (EasyConnInstrumentQR) -> Void, onUnavailable: @escaping () -> Void) {
        self.handler = { text in
            guard let qr = EasyConnInstrumentQR(text: text) else { return nil }
            return { onRead(qr) }
        }
        self.scannerTitle = CWL("扫码车机二维码（实验）")
        self.onUnavailable = onUnavailable
        super.init(nibName: nil, bundle: nil)
    }

    init(onLink: @escaping (String) -> Void, onUnavailable: @escaping () -> Void) {
        self.handler = { text in
            guard URL(string: text)?.host?.lowercased() == "github.com" || text.lowercased().hasPrefix("github.com/") else { return nil }
            return { onLink(text) }
        }
        self.scannerTitle = CWL("扫描预设二维码")
        self.onUnavailable = onUnavailable
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = scannerTitle
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        scanner.delegate = self
        addChild(scanner)
        view.addSubview(scanner.view)
        scanner.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scanner.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scanner.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scanner.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scanner.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        scanner.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !finished else { return }
        do { try scanner.startScanning() }
        catch { finish(onUnavailable) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        scanner.stopScanning()
        super.viewWillDisappear(animated)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        for item in addedItems {
            guard case .barcode(let barcode) = item, let text = barcode.payloadStringValue,
                  let action = handler(text) else { continue }
            finish(action)
            return
        }
    }

    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        finish(onUnavailable)
    }

    @objc private func cancel() { finish() }

    private func finish(_ completion: (() -> Void)? = nil) {
        guard !finished else { return }
        finished = true
        scanner.stopScanning()
        dismiss(animated: true, completion: completion)
    }
}
#endif

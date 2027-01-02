import AVFoundation
import CoreImage
import CoreMedia
import CoreText
import Foundation
import Metal
import VideoToolbox
#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if canImport(DerPlayEasyConnCore)
import DerPlayEasyConnCore
#endif

/// 春风车机（HUName 形如 CFMOTO-xxxxxx）的输出规格。
/// 车机原生像素：5 寸 800×386，6.2 寸 1024×515；H.264 4:2:0 要求偶数，
/// 1024×515 按 1024×516 编码，协议里回给车机的就是实际编码尺寸。
///
/// 2026-11-26 改动（对齐极核 AE2 Pro 逻辑，见 TailingDisplayProfile.zeehoAE2）：
/// 5 寸不再写死 30 FPS / 3.5 Mbit/s，改成默认 25 FPS / 2.5 Mbit/s，
/// 实际帧率、码率跟车机协商结果走：码率 = 2_500_000 * fps / 25。
/// 尺寸也不再按 16 对齐（800×386 会被压成 800×384），
/// 改成只保证偶数（800×386 保持 800×386，1024×515 编成 1024×516）。
struct CfmotoProfile: Equatable {
    let width: Int
    let height: Int
    let fps: Int
    let bitrate: Int
    let label: String

    var discoversEasyConn = false
    var pxcVariant: PxcConnection.Variant = .standard
    var acknowledgesChannelAuth = false
    var acknowledgesInstrumentLog = false
    var requiresFreshVideoAfterCodecFailure = false
    /// 覆盖探测/身份回包里的 packageName（部分亿连车机只认特定包名）。
    var packageOverride: String? = nil
    /// Non-nil only for DerPlay generic PXC; original presets keep their exact policy.
    var negotiatedFPSLimit: Int? = nil
    var genericAutomaticFPS = false
    var automaticBikeProfile = false
    /// Use the vendored OpenCfMoto PXC session engine instead of the duplicate native PXC path.
    var usesEasyConnCore = false
    var automotiveAdapter: AutomotiveEasyConnAdapter? = nil
    var usesAdvancedEasyConnProfile = false
    /// Pinned upstream exception for the 2025 552X legacy capture path only.
    var overridesLegacyCaptureSize = false
    var legacyCaptureCanvas: ProjectionCanvas? {
        guard overridesLegacyCaptureSize, pxcVariant == .easyConnLegacy else { return nil }
        return ProjectionCanvas(width: pxcWidth, height: pxcHeight)
    }
    var usesExperimentalDiscovery: Bool { usesEasyConnCore || negotiatedFPSLimit != nil || automotiveAdapter != nil }

    func genericMediaPolicy(peerFPS: Int) -> (fps: Int, bitrate: Int)? {
        guard let limit = negotiatedFPSLimit else { return nil }
        let fps = min(limit == 60 ? 60 : 30, max(1, peerFPS))
        return (fps, max(1_000_000, min(6_000_000, Self.bitrate(for: fps))))
    }

    static let fiveInch = CfmotoProfile(width: 800, height: 386, fps: 25, bitrate: 2_500_000, label: "春风 5 寸")
    static let sixInch = CfmotoProfile(width: 1024, height: 515, fps: 30, bitrate: 4_500_000, label: "春风 6.2 寸")

    var encodeWidth: Int { width - width % 2 }
    var encodeHeight: Int { height % 2 == 0 ? height : height + 1 }
    var sourceFPS: Int { max(30, fps) }
    var title: String { "\(width)×\(height)" }

    /// 极核 AE2 逻辑：只保证偶数，不按 16 对齐。
    /// 800×386 → 800×386，1024×515 → 1024×516。
    var pxcWidth: Int { width & ~1 }
    var pxcHeight: Int { height % 2 == 0 ? height : height + 1 }

    /// 极核码率公式：2.5 Mbit/s @25 FPS，按协商帧率线性换算。
    static func bitrate(for fps: Int) -> Int { 2_500_000 * max(1, fps) / 25 }
}

/// Direct compressed-frame path used only by the generic OpenCfMoto PXC presets.
/// Existing named vehicle profiles keep their original decoder/encoder pipeline.
private struct GenericEasyConnH264Relay {
    enum Result { case queued, waiting, incompatible(String) }

    private let width: Int
    private let height: Int
    private let fps: Int
    private let bitrate: Int
    private let usePeerRateEvidence: Bool
    private let nativeOnly: Bool
    // Only positive peer requests and explicit manual policy constrain generic native relay.
    let nativeRateLimit: Int?
    private var buffer = ZeehoRelayBuffer(maximumFrames: 6, maximumBytes: 8 * 1024 * 1024)
    private var bufferedFrames = 0
    private var validated = false
    private var rateWindowStart: TimeInterval?
    private var rateWindowFrames = 0
    private var rateWindowBytes = 0
    private var overBudgetWindows = 0

    init(width: Int, height: Int, fps: Int, bitrate: Int, explicitlyRequestedFPS: Int? = nil, usePeerRateEvidence: Bool = false, manualFPSLimit: Int? = nil, nativeOnly: Bool = false) {
        self.width = width; self.height = height
        self.fps = max(1, fps); self.bitrate = max(1, bitrate)
        self.usePeerRateEvidence = usePeerRateEvidence
        self.nativeOnly = nativeOnly
        self.nativeRateLimit = [explicitlyRequestedFPS, manualFPSLimit].compactMap { $0 }.filter { $0 > 0 }.min()
    }

    var hasFrame: Bool { bufferedFrames > 0 }
    var waitingForKeyframe: Bool { buffer.waitingForKeyframe }

    mutating func resynchronize() {
        buffer.reset()
        bufferedFrames = 0
        if usePeerRateEvidence {
            rateWindowStart = nil; rateWindowFrames = 0; rateWindowBytes = 0; overBudgetWindows = 0
        }
    }

    mutating func append(_ accessUnit: Data, parameters: inout VideoParameterSets,
                         now: TimeInterval,
                         directSubmit: ((Data, Bool) -> Bool)? = nil,
                         retireDirectReferences: (() -> Void)? = nil,
                         nalRanges: [Range<Int>]? = nil) -> Result {
        do {
            let previous = parameters
            // Only the explicitly generic peer-evidence path borrows NAL slices.
            // Named/legacy profiles retain their original standalone-unit parser.
            let units: [Data]
            if usePeerRateEvidence {
                let ranges = try AnnexB.unitRanges(in: accessUnit, reusing: nalRanges)
                units = try ranges.map { range in
                    if VideoCodec.h264.parameterSet(firstByte: accessUnit[range.lowerBound]) != nil {
                        return try AnnexB.unit(range, in: accessUnit)
                    }
                    return accessUnit[range]
                }
            } else {
                units = try AnnexB.units(in: accessUnit)
            }
            var picture: [Data] = []
            for unit in units {
                if VideoCodec.h264.parameterSet(unit) != nil {
                    _ = parameters.absorb(unit)
                } else {
                    picture.append(unit)
                }
            }
            if previous != parameters {
                retireDirectReferences?()
                resynchronize(); validated = false
                rateWindowStart = nil; rateWindowFrames = 0; rateWindowBytes = 0; overBudgetWindows = 0
            }
            guard parameters.isComplete else { return .waiting }

            if !validated {
                guard let sps = parameters.sps, sps.count >= 4,
                      sps.byte(1) == 66 || (usePeerRateEvidence && [77, 100].contains(sps.byte(1))) else {
                    return .incompatible("源 H.264 Profile 不在当前路径支持范围")
                }
                guard Self.matchesCanvas(parameters, width: width, height: height) else {
                    return .incompatible("源 H.264 尺寸与车机协商画布不一致")
                }
                validated = true
            }

            let types = picture.compactMap { VideoCodec.h264.nalType($0) }
            guard types.contains(where: { $0 == 1 || $0 == 5 }) else { return .waiting }
            guard !types.contains(where: { [2, 3, 4, 14, 19, 20, 21].contains(Int($0)) }) else {
                return .incompatible("源 H.264 包含当前直通路径不支持的分区/扩展图像")
            }

            let keyframe = types.contains(5)
            var frame = Data()
            for unit in (keyframe ? parameters.ordered : []) + picture {
                frame.append(contentsOf: [0, 0, 0, 1])
                frame.append(unit)
            }

            // With no explicit native limit, this private one-second rate window
            // cannot reject a generic frame. Existing transport telemetry still measures FPS.
            if !nativeOnly && (!usePeerRateEvidence || nativeRateLimit != nil) {
                if rateWindowStart == nil { rateWindowStart = now }
                rateWindowFrames += 1
                rateWindowBytes += frame.count
                if let start = rateWindowStart, now - start >= 1 {
                    let elapsed = max(0.001, now - start)
                    let measuredFPS = Double(rateWindowFrames) / elapsed
                    let measuredBitrate = Double(rateWindowBytes) * 8 / elapsed
                    // The generic encoder budget is not evidence of a receiver's decode limit.
                    // Generic native relay uses only real peer FPS and explicit manual
                    // policy. Encoder targets apply only to fallback encoding.
                    let overBudget: Bool
                    if usePeerRateEvidence {
                        overBudget = nativeRateLimit.map { measuredFPS > Double($0) * 1.15 } ?? false
                    } else {
                        overBudget = measuredFPS > Double(fps) * 1.15 || measuredBitrate > Double(bitrate) * 1.15
                    }
                    overBudgetWindows = overBudget ? overBudgetWindows + 1 : 0
                    rateWindowStart = now; rateWindowFrames = 0; rateWindowBytes = 0
                    if overBudgetWindows >= 2 {
                        return .incompatible(String(format: "源媒体超过当前直通限制（%.1f FPS / %.2f Mbps）", measuredFPS, measuredBitrate / 1_000_000))
                    }
                }
            }

            // Generic native data goes straight to the protocol-owned GOP FIFO.
            // The old local FIFO is used only by the legacy compatibility path.
            if let directSubmit { return directSubmit(frame, keyframe) ? .queued : .waiting }

            let discardedBefore = buffer.discardedGroups
            let waiting = buffer.append(frame, keyframe: keyframe)
            if buffer.discardedGroups != discardedBefore {
                bufferedFrames = 0
                // A generic FIFO overflow retires the compressed dependency group.
                // It is not receiver decoder incompatibility; keep the bounded
                // queue and recover through the existing IDR request path.
            }
            if !waiting { bufferedFrames += 1 }
            if !usePeerRateEvidence && buffer.discardedGroups >= 2 {
                return .incompatible("PXC 有界队列持续溢出，回退兼容编码")
            }
            return waiting ? .waiting : .queued
        } catch {
            return .incompatible("H.264 访问单元解析失败：\(error.localizedDescription)")
        }
    }

    mutating func pop() -> Data? {
        guard let frame = buffer.pop() else { bufferedFrames = 0; return nil }
        bufferedFrames = max(0, bufferedFrames - 1)
        return frame
    }

    private static func matchesCanvas(_ parameters: VideoParameterSets, width: Int, height: Int) -> Bool {
        guard let size = parameters.h264PresentationDimensions() else { return false }
        return Int(size.width.rounded()) == width && Int(size.height.rounded()) == height
    }
}

/// PXC output. Named vehicle profiles retain their original decode/scale/encode path;
/// generic OpenCfMoto presets first try a validated compressed-frame relay.
/// 握手、身份、SN 校验、媒体配置全部由 PxcConnection 负责。
final class CfmotoOutput {
    private let queue: DispatchQueue
    private var session: Session?
    private let makeInputFlow: () -> any ProjectionOutputFlow

    init(name: String = "cfmoto", makeInputFlow: @escaping () -> any ProjectionOutputFlow) {
        self.makeInputFlow = makeInputFlow
        queue = DispatchQueue(label: "DerPlay.\(name)", qos: .userInitiated)
    }

    deinit { stop() }

    func start(localAddress: String, targetAddress: String, ssid: String? = nil, phone: TailingPhoneInfo, profile: CfmotoProfile,
               onState: @escaping (String) -> Void, onLog: @escaping (String) -> Void,
               requestKeyframe: @escaping () -> Void,
               nativeCanvasSelection: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)? = nil,
               onGiveUp: (() -> Void)? = nil,
               onReconnected: ((String) -> Void)? = nil, testPattern: Bool = false,
               onAutomotiveTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)? = nil,
               onEasyConnTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)? = nil,
               onAutomotiveButton: ((String, @escaping () -> Bool) -> Void)? = nil,
               onAutomotiveState: ((AutomotiveEasyConnAdapter.ProjectionState) -> Void)? = nil,
               onNegotiatedCanvas: ((ProjectionVideoFormat) -> Void)? = nil,
               onGenericNegotiation: ((ProjectionVideoFormat, @escaping () -> Bool) -> Void)? = nil,
               onGenericH264Request: ((Bool?, @escaping () -> Bool) -> Void)? = nil) {
        stop()
        let next = Session(queue: queue, inputFlow: makeInputFlow(), localAddress: localAddress, targetAddress: targetAddress, ssid: ssid,
                           phone: phone, profile: profile, testPattern: testPattern,
                           onState: onState, onLog: onLog, requestKeyframe: requestKeyframe, nativeCanvasSelection: nativeCanvasSelection, onGiveUp: onGiveUp,
                           onReconnected: onReconnected, onAutomotiveTouches: onAutomotiveTouches,
                           onEasyConnTouches: onEasyConnTouches, onAutomotiveButton: onAutomotiveButton,
                           onAutomotiveState: onAutomotiveState, onNegotiatedCanvas: onNegotiatedCanvas, onGenericNegotiation: onGenericNegotiation, onGenericH264Request: onGenericH264Request)
        session = next
        next.start()
    }

    func append(_ data: Data, codec: VideoCodec, keyframe: Bool, nalRanges: [Range<Int>]? = nil) {
        guard codec == .h264 else { session?.dropUnsupportedVideo(); return }
        session?.append(data, keyframe: keyframe, nalRanges: nalRanges)
    }

    // Called on the receiver owner queue for the generic EasyConn audio entries.
    func confirmedGenericAudioChannels() -> [Int: Int] {
        session?.confirmedGenericAudioChannels() ?? [:]
    }

    func wifiAudioOutput(isCurrent: @escaping @Sendable () -> Bool) -> ((AVAudioPCMBuffer) -> Void)? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        let source = UUID()
        return { [weak session] buffer in
            session?.offerWiFiAudio(buffer, source: source, isCurrent: isCurrent)
        }
    }

    /// Created on the receiver owner queue; offers are confined to the native
    /// audio render queue. The shared generation is queried from PXC writers.
    func scopedGenericProgramAudioOutput(isCurrent: @escaping @Sendable () -> Bool)
        -> ((AVAudioPCMBuffer, ReceiverAudioSetupLifetime) -> Void)? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        var generation = ReceiverAudioProgramGeneration()
        return { [weak session] buffer, lifetime in
            guard let session, isCurrent(), lifetime.isCurrent else { return }
            if !generation.admit(lifetime) {
                generation = ReceiverAudioProgramGeneration()
                guard generation.admit(lifetime) else { return }
            }
            let current = generation
            session.offerWiFiAudio(buffer, source: current.id, isCurrent: {
                isCurrent() && current.isCurrent
            })
        }
    }

    func genericAudioRetirementSink() -> (() -> Void)? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        return { [weak session] in session?.retireInvalidWiFiAudio() }
    }

    func wifiCallOutput(isCurrent: @escaping @Sendable () -> Bool,
                        setupCurrent: @escaping @Sendable () -> Bool = { true }) -> ((AVAudioPCMBuffer?) -> Void)? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        let source = UUID()
        return { [weak session] buffer in
            let dataCurrent: @Sendable () -> Bool = { isCurrent() && setupCurrent() }
            session?.offerWiFiAudio(buffer, source: source, telephony: true,
                                    isCurrent: buffer == nil ? isCurrent : dataCurrent)
        }
    }

    // Called only on the receiver owner queue, and only for generic EasyConn.
    func reportedGenericCarMicrophoneAdmission() -> Bool? {
        session?.reportedGenericCarMicrophoneAdmission()
    }

    /// The acknowledged REQ16 canvas is available before the native CarPlay source starts.
    /// It is distinct from the Android compatibility fallback in mediaSize.
    func peerGenericVideoReport() -> ProjectionVideoFormat? {
        session?.peerGenericVideoReport()
    }

    func wifiCallMicrophone(rate: Int, isCurrent: @escaping @Sendable () -> Bool) -> ReceiverVehicleCallMic? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        // Only generic EasyConn uses this early capability selection. The actual
        // recording start still rechecks the current session and peer declaration.
        guard session.admitsGenericCarMicrophone else { return nil }
        return { [weak session] receive, unavailable in
            guard let session,
                  let cancel = session.startCarRecording(rate: rate, receive: receive,
                                                         unavailable: unavailable, isCurrent: isCurrent) else {
                unavailable()
                return {}
            }
            return cancel
        }
    }

    func wifiNavigationOutput(isCurrent: @escaping @Sendable () -> Bool,
                              setupCurrent: @escaping @Sendable () -> Bool = { true }) -> ((AVAudioPCMBuffer?, UInt64) -> Void)? {
        guard let session, session.supportsExperimentalWiFiAudio else { return nil }
        let source = UUID()
        return { [weak session] buffer, _ in
            let dataCurrent: @Sendable () -> Bool = { isCurrent() && setupCurrent() }
            session?.offerWiFiAudio(buffer, source: source, navigation: true,
                                    isCurrent: buffer == nil ? isCurrent : dataCurrent)
        }
    }

    // Receiver owner queue only; Session publishes the snapshot under its lock.
    var projectionReady: Bool { session?.projectionReady == true }
    func outputPictureSnapshot() -> OutputPictureSnapshot? { session?.outputPictureSnapshot() }
    func projectionReadinessCheck() -> () -> Bool {
        let current = session
        return { [weak current] in current?.projectionReady == true }
    }

    func requestMirrorPage(completion: @escaping (Bool) -> Void) {
        guard let session else { completion(false); return }
        session.requestMirrorPage(completion: completion)
    }

    func stop() {
        guard let previous = session else { return }
        session = nil
        previous.cancel()
        queue.async { previous.close() }
    }

    private final class Session: @unchecked Sendable {
        let queue: DispatchQueue
        let profile: CfmotoProfile
        let onState: (String) -> Void
        let onLog: (String) -> Void
        let requestKeyframe: () -> Void
        let onGiveUp: (() -> Void)?
        let onReconnected: ((String) -> Void)?
        let onGenericH264Request: ((Bool?, @escaping () -> Bool) -> Void)?
        let onGenericNegotiation: ((ProjectionVideoFormat, @escaping () -> Bool) -> Void)?
        let nativeCanvasSelection: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)?
        private var nativeRejection: String? // worker queue only; no automatic transcoding
        let onNegotiatedCanvas: ((ProjectionVideoFormat) -> Void)?
        let onAutomotiveTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)?
        let onEasyConnTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)?
        let onAutomotiveButton: ((String, @escaping () -> Bool) -> Void)?
        private let onAutomotiveState: ((AutomotiveEasyConnAdapter.ProjectionState) -> Void)?
        private var lastAutomotiveState: AutomotiveEasyConnAdapter.ProjectionState? // worker only
        private var automotiveAttempt: UUID? // protected by lock
        private var connectionAttempt: UUID? // protected by lock; all protocol engines
        private let easyConnInputQueue = DispatchQueue(label: "DerPlay.easyconn.input", qos: .userInteractive)
        private var easyConnTouchSource: ProjectionCanvas? // protected by lock
        private var automotiveTouches = AutomotiveEasyConnAdapter.TouchTracker()
        private var automotiveSourceSize: (Int, Int)?
        private let lock = NSLock()
        private var cancelled = false
        private var negotiatedProjection = false
        var projectionReady: Bool { lock.withLock { !cancelled && negotiatedProjection } }
        func outputPictureSnapshot() -> OutputPictureSnapshot? {
            let current = lock.withLock { !cancelled ? connection : nil }
            return current?.outputPictureSnapshot()
        }
        private var acceptingFrames = true
        private var inputFlow: any ProjectionOutputFlow
        private var receivedFrames = 0
        private var automotiveInputGate = AutomotiveEasyConnAdapter.InputGate() // protected by lock
        private var automotiveDecodedGeneration: Int? // output queue only
        private var automotiveRelay: AutomotiveH264Relay? // output queue only
        private var automotiveRelayKeyframeAt = -Double.infinity
        private var automotiveRelayWaitingSince: TimeInterval?
        private var automotiveAppliedRevision = -1
        private var automotiveCongestion = AutomotiveEasyConnAdapter.CongestionPolicy()
        private var automotiveTargetBitrate = 0
        private var automotiveFrameIsCurrent: Bool {
            guard profile.automotiveAdapter != nil, !testPattern else { return true }
            return lock.withLock { !automotiveInputGate.waiting && automotiveDecodedGeneration == automotiveInputGate.generation }
        }
        private var decoded: CVPixelBuffer?
        private var decodeError: Error?
        private var encoded: Result<H264EncodedFrame, Error>?

        private let localAddress: String
        private let targetAddress: String
        private let ssid: String?
        private let phone: TailingPhoneInfo
        private var encodeWidth: Int
        private var encodeHeight: Int
        /// 极核逻辑：帧率、码率不写死，跟车机协商结果走。
        /// 协商前用 profile 的默认值（5 寸 25 FPS / 2.5 Mbit/s），协商后用车机报的 fps 换算。
        private var effectiveFps: Int
        private var effectiveBitrate: Int
        private var connection: PxcConnection?
        private var decoder: TailingH264Decoder?
        private var encoder: H264Encoder?
        private var scaledBuffer: CVPixelBuffer?
        private var scaledBufferSize = (0, 0)
        private let testPattern: Bool
        private var testPatternBuffer: CVPixelBuffer?
        private var parameters = VideoParameterSets(codec: .h264)
        private var waitingForIDR = true
        /// Non-nil only for generic OpenCfMoto PXC; never enabled for named vehicle profiles.
        private var genericPxcRelay: GenericEasyConnH264Relay?
        private var genericPxcRelayReported = false
        private var genericPxcKeyframeRequestedAt = -Double.infinity
        private var lastEasyConnTouchGeometry: String? // input queue only
        private var latest: CVPixelBuffer?
        // Generic fallback only: the image belongs to one acknowledged media revision.
        private var latestGenericRevision: Int?
        private var usesFreshVideoRecovery: Bool {
            profile.pxcVariant == .ns150gx25 || profile.requiresFreshVideoAfterCodecFailure
        }
        private var pendingUFRFrames: [CVPixelBuffer] = []
        private lazy var compositor: CIContext = {
            if profile.negotiatedFPSLimit != nil, profile.usesEasyConnCore, let device = MTLCreateSystemDefaultDevice() {
                onLog("亿连通用：兼容转码缩放使用 Metal")
                return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
            }
            return CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
        }()
        private let videoDiagnostics = ProjectionVideoDiagnostics()
        private var latestDecodedAt: TimeInterval?
        private var tracksVideo: Bool { !testPattern && (profile.usesEasyConnCore || profile.automotiveAdapter != nil) }
        private var lastKeyframe = -Double.infinity
        private var lastCodecFailure = -Double.infinity
        private var status = ""

        init(queue: DispatchQueue, inputFlow: any ProjectionOutputFlow, localAddress: String, targetAddress: String, ssid: String?, phone: TailingPhoneInfo,
             profile: CfmotoProfile, testPattern: Bool, onState: @escaping (String) -> Void, onLog: @escaping (String) -> Void,
             requestKeyframe: @escaping () -> Void,
             nativeCanvasSelection: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)?, onGiveUp: (() -> Void)?,
             onReconnected: ((String) -> Void)?, onAutomotiveTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)?,
             onEasyConnTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)?, onAutomotiveButton: ((String, @escaping () -> Bool) -> Void)?,
             onAutomotiveState: ((AutomotiveEasyConnAdapter.ProjectionState) -> Void)?,
             onNegotiatedCanvas: ((ProjectionVideoFormat) -> Void)?,
             onGenericNegotiation: ((ProjectionVideoFormat, @escaping () -> Bool) -> Void)?,
             onGenericH264Request: ((Bool?, @escaping () -> Bool) -> Void)?) {
            self.queue = queue
            self.inputFlow = inputFlow
            self.localAddress = localAddress
            self.targetAddress = targetAddress
            self.ssid = ssid
            self.phone = phone
            self.profile = profile
            self.testPattern = testPattern
            self.encodeWidth = profile.pxcWidth
            self.encodeHeight = profile.pxcHeight
            self.effectiveFps = profile.fps
            self.effectiveBitrate = profile.bitrate
            self.onState = onState
            self.onLog = onLog
            self.requestKeyframe = requestKeyframe
            self.nativeCanvasSelection = nativeCanvasSelection
            self.onGiveUp = onGiveUp
            self.onReconnected = onReconnected
            self.onGenericH264Request = onGenericH264Request
            self.onGenericNegotiation = onGenericNegotiation
            self.onNegotiatedCanvas = onNegotiatedCanvas
            self.onAutomotiveTouches = onAutomotiveTouches
            self.onEasyConnTouches = onEasyConnTouches
            self.onAutomotiveButton = onAutomotiveButton
            self.onAutomotiveState = onAutomotiveState
        }

        func start() {
            let isVoge250RR = profile.pxcVariant == .voge250RR
            let isNWT150 = profile.pxcVariant == .nwt150Pro2025
            report("正在连接\(profile.label)车机…")
            if onNegotiatedCanvas != nil { onLog("\(profile.label) · 已取得本机 Wi-Fi IPv4，开始连接车机") }
            if profile.usesEasyConnCore {
                onLog("亿连 PXC：OpenCfMoto 自动设备配置；Bonjour、网关和同网段发现")
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var retryAttempt = 0
                let retryDelays = isVoge250RR ? [3.0, 5.0, 10.0, 30.0] : [1.5, 3.0, 5.0]
                var disconnectedSince: TimeInterval?
                // Retained legacy endpoint iteration is unreachable from the active unified
                // EasyConn profile; OpenCfMoto owns discovery and reconnect for that route.
                let usesFordCandidates = profile.automotiveAdapter?.handshake == .fordPlain
                var fordCandidates: [EasyConnDiscovery.Endpoint] = []
                var fordCandidateLocalIP: String?
                var preferredFordEndpoint: EasyConnDiscovery.Endpoint?
                let identityProvider: () throws -> TailingIdentity =
                    profile.pxcVariant == .ns150la ? NS150LAIdentity.load : TailingIdentity.load
                if profile.pxcVariant == .easyConnLegacy, !waitForFirstVideoFrame() {
                    queue.async { [self] in close() }
                    return
                }
                while active {
                    publishAutomotiveState(.connecting)
                    var attemptAddress = localAddress
                    if profile.pxcVariant == .easyConnLegacy, let since = disconnectedSince {
                        if reconnectExpired(since: since) { break }
                        guard ReceiverConfiguration.wifiIPv4Address() == localAddress else {
                            report("等待车机 Wi-Fi 恢复…")
                            sleepWhileActive(retryDelays[1])
                            continue
                        }
                    }
                    if let since = disconnectedSince, profile.pxcVariant.usesWakeProbe || onReconnected != nil || isNWT150 || profile.usesExperimentalDiscovery {
                        if reconnectExpired(since: since) { break }
                        let current = (profile.automotiveAdapter != nil || profile.usesEasyConnCore)
                            ? ReceiverConfiguration.automotiveNetworkAddress(target: targetAddress.isEmpty ? nil : targetAddress)
                            : ReceiverConfiguration.wifiIPv4Address()
                        let retryAddress = profile.pxcVariant.usesWakeProbe
                            ? PxcConnection.ns150laRetryAddress(initial: localAddress, current: current)
                            : current.flatMap { TailingDiscovery.isOnSameSubnet(localIP: $0, peerIP: localAddress) ? $0 : nil }
                        guard let retryAddress else {
                            report("等待重新连接车机 Wi-Fi…")
                            sleepWhileActive(retryDelays[0])
                            continue
                        }
                        attemptAddress = retryAddress
                    }
                    if isVoge250RR {
                        guard let current = PxcConnection.ns150laRetryAddress(
                            initial: localAddress, current: ReceiverConfiguration.wifiIPv4Address()) else {
                            report("等待重新连接车机 Wi-Fi…")
                            sleepWhileActive(retryDelays[0])
                            continue
                        }
                        attemptAddress = current
                    }
                    var fordEndpoint: EasyConnDiscovery.Endpoint?
                    if usesFordCandidates {
                        if fordCandidateLocalIP != attemptAddress {
                            fordCandidates.removeAll(); preferredFordEndpoint = nil
                            fordCandidateLocalIP = attemptAddress
                        }
                        if fordCandidates.isEmpty {
                            report("正在搜索汽车亿连连接候选…")
                            fordCandidates = EasyConnDiscovery.findFordCandidates(localIP: attemptAddress,
                                expected: targetAddress.isEmpty ? nil : targetAddress,
                                cancelled: { !self.active })
                            if let port = AutomotiveEasyConnAdapter.savedInvitationPort(for: targetAddress),
                               !fordCandidates.contains(where: { $0.address == targetAddress && $0.port == port }),
                               targetAddress != attemptAddress,
                               TailingDiscovery.isOnSameSubnet(localIP: attemptAddress, peerIP: targetAddress) {
                                fordCandidates.insert(.init(address: targetAddress, port: port, package: ""), at: 0)
                            }
                            if let preferred = preferredFordEndpoint,
                               let index = fordCandidates.firstIndex(where: { $0.address == preferred.address && $0.port == preferred.port }) {
                                let candidate = fordCandidates.remove(at: index)
                                fordCandidates.insert(candidate, at: 0)
                            }
                        }
                        guard active else { break }
                        guard !fordCandidates.isEmpty else {
                            let now = ProcessInfo.processInfo.systemUptime
                            if disconnectedSince == nil { disconnectedSince = now }
                            if let since = disconnectedSince, reconnectExpired(since: since, now: now) { break }
                            report("未发现汽车亿连候选，等待车机 Wi-Fi…")
                            sleepWhileActive(retryDelays[0]); continue
                        }
                        fordEndpoint = fordCandidates.removeFirst()
                        if let endpoint = fordEndpoint { onLog("汽车亿连：尝试 \(endpoint.address):\(endpoint.port)，剩余候选 \(fordCandidates.count)") }
                    }
                    let attempt = UUID()
                    // Raw generic relay has a real NO_FRAME response and a first-live-frame
                    // watchdog in the protocol engine. Never substitute a locally encoded
                    // startup picture for the native CarPlay picture on that path.
                    let coreOwnsGenericPulls = profile.usesEasyConnCore && onGenericNegotiation != nil && !testPattern
                    let startupPicture: (@Sendable (Int, Int) -> Data?)?
                    if profile.usesEasyConnCore && profile.automaticBikeProfile && !testPattern && !coreOwnsGenericPulls {
                        startupPicture = { width, height in Self.encodeStartupPicture(width: width, height: height) }
                    } else {
                        startupPicture = nil
                    }
                    let conn = PxcConnection(localIP: attemptAddress, targetIP: targetAddress, ssid: ssid,
                                             phone: phone, dashboard: profile.label,
                                             identityProvider: identityProvider,
                                             discoversEasyConn: profile.discoversEasyConn,
                                             variant: profile.pxcVariant,
                                             acknowledgesChannelAuth: profile.acknowledgesChannelAuth,
                                             acknowledgesInstrumentLog: profile.acknowledgesInstrumentLog,
                                             packageOverride: profile.packageOverride,
                                             heartbeatInterval: profile.automotiveAdapter?.handshake == .fordPlain ? 4.0 : 2.0,
                                             restrictDiscoveryToLocalSubnet: profile.usesExperimentalDiscovery,
                                             automaticBikeProfile: profile.automaticBikeProfile,
                                             usesEasyConnCore: profile.usesEasyConnCore,
                                             legacyCaptureCanvas: profile.legacyCaptureCanvas,
                                             usesAdvancedEasyConnProfile: profile.usesAdvancedEasyConnProfile,
                                             remembersGenericCanvas: onNegotiatedCanvas == nil,
                                             rawGenericCanvas: onGenericNegotiation != nil,
                                             nativeCanvasSelection: nativeCanvasSelection,
                                             reportsH264Request: onGenericH264Request != nil,
                                             automotiveAdapter: profile.automotiveAdapter,
                                             fordEndpoint: fordEndpoint,
                                             openCfMotoStartupPicture: startupPicture,
                                             onEasyConnTouches: { [weak self] contacts, canvas in
                                                 self?.enqueueOpenCfMotoTouches(contacts, canvas: canvas, attempt: attempt)
                                             }, onAutomotiveTouch: { [weak self] event, size in
                                                 guard let self else { return }
                                                 let receivedAt = DispatchTime.now().uptimeNanoseconds
                                                 self.queue.async { [weak self] in
                                                     guard let self, self.isCurrentAutomotiveAttempt(attempt) else { return }
                                                     let capture = ProjectionTouchCapture(receivedAt: receivedAt,
                                                         transportQueue: DispatchTime.now().uptimeNanoseconds - receivedAt,
                                                         isSynthetic: event == nil)
                                                     self.handleAutomotiveTouch(event, size: size, capture: capture)
                                                 }
                                             }, onAutomotiveButton: { [weak self] action, revision in
                                                 guard let self else { return }
                                                 self.queue.async { [weak self] in
                                                     guard let self, self.isCurrentAutomotiveAttempt(attempt, revision: revision),
                                                           self.automotiveSourceSize != nil, self.automotiveFrameIsCurrent else { return }
                                                     self.onAutomotiveButton?(action, { [weak self] in self?.isCurrentAutomotiveAttempt(attempt, revision: revision) == true })
                                                 }
                                             }, onEasyConnSteering: { [weak self] action in
                                                 self?.queue.async { [weak self] in
                                                     guard let self, self.isCurrentConnection(attempt) else { return }
                                                     self.onAutomotiveButton?(action, { [weak self] in self?.isCurrentConnection(attempt) == true })
                                                 }
                                             }, log: onLog)
                    guard installConnection(conn, attempt: attempt) else { break }
                    do {
                        try conn.start()
                        guard active else { break }
                        if profile.usesEasyConnCore { publishAutomotiveState(.negotiated) }
                        let negotiated = conn.negotiatedVideoFormat
                        if let negotiated { onNegotiatedCanvas?(negotiated) }
                        if let report = conn.peerVideoReport, isCurrentConnection(attempt) {
                            onGenericH264Request?(conn.negotiatedH264Request, { [weak self] in self?.isCurrentConnection(attempt) == true })
                            onGenericNegotiation?(report, { [weak self] in self?.isCurrentConnection(attempt) == true })
                        }
                        let size = negotiated ?? conn.mediaSize
                        let recovered = disconnectedSince != nil && (onReconnected != nil || isNWT150 || profile.usesExperimentalDiscovery)
                        if profile.automotiveAdapter != nil {
                            publishAutomotiveState(.negotiated)
                            try pumpAutomotive(conn, recovered: recovered, address: attemptAddress) {
                                publishAutomotiveState(.transmitting)
                                retryAttempt = 0; disconnectedSince = nil
                                if let endpoint = fordEndpoint {
                                    preferredFordEndpoint = endpoint
                                    // A successful stream keeps its endpoint on reconnect;
                                    // stale alternatives are rediscovered on the next failure.
                                    fordCandidates.removeAll()
                                }
                            }
                            clearConnection(conn); conn.close()
                            break
                        }
                        queue.sync {
                            if recovered {
                                latest = nil
                                updateEasyConnTouchSource(nil)
                                waitingForIDR = true
                            }
                            encodeWidth = size.width
                            encodeHeight = size.height
                            // 极核逻辑：用车机报的 fps，码率按 2.5 Mbit/s @25 FPS 线性换算。
                            // 例：车机报 25 → 2.5 Mbit/s，报 30 → 3.0 Mbit/s。
                            if let policy = profile.genericMediaPolicy(peerFPS: size.fps) {
                                effectiveFps = policy.fps
                                effectiveBitrate = policy.bitrate
                            } else {
                                effectiveFps = profile.pxcVariant == .easyConnLegacy ? 30 : ((profile == .fiveInch || isVoge250RR) ? size.fps : profile.fps)
                                effectiveBitrate = profile.pxcVariant == .easyConnLegacy ? 6_000_000 : (profile == .fiveInch ? CfmotoProfile.bitrate(for: size.fps) : profile.bitrate)
                            }
                            encoder?.invalidate()
                            encoder = nil
                            lastKeyframe = -.infinity
                            if profile.usesEasyConnCore && profile.automotiveAdapter == nil && !testPattern {
                                // Re-request a fresh IDR after the PXC canvas is known. A direct
                                // stream is used only when source size/profile/rate fit the dash.
                                genericPxcRelay = GenericEasyConnH264Relay(width: size.width, height: size.height,
                                    fps: effectiveFps, bitrate: effectiveBitrate,
                                    explicitlyRequestedFPS: conn.explicitlyRequestedFPS,
                                    usePeerRateEvidence: onGenericNegotiation != nil,
                                    manualFPSLimit: onGenericNegotiation != nil && !profile.genericAutomaticFPS ? profile.negotiatedFPSLimit : nil,
                                    nativeOnly: nativeCanvasSelection != nil)
                                genericPxcRelayReported = false
                                nativeRejection = nil
                                genericPxcKeyframeRequestedAt = -.infinity
                                decoder?.invalidate(); decoder = nil
                                latest = nil
                                updateEasyConnTouchSource(nil)
                                parameters = VideoParameterSets(codec: .h264)
                                waitingForIDR = true
                            } else {
                                genericPxcRelay = nil
                                genericPxcRelayReported = false
                            }
                        }
                        if profile.usesEasyConnCore && profile.automotiveAdapter == nil && !testPattern {
                            if coreOwnsGenericPulls {
                                if let revision = conn.directNativeRevision, conn.requestDirectKeyframeIfNeeded(revision: revision) { requestKeyframe() }
                            } else { requestKeyframe() }
                            onLog("H.264 直通策略=\(onGenericNegotiation != nil ? "通用原生 Baseline/Main/High（非车机能力报告）" : "专用兼容 Baseline")；保留画布、码流和实际请求保护；车机明确 FPS=\(conn.explicitlyRequestedFPS.map(String.init) ?? "unknown")")
                            if coreOwnsGenericPulls {
                                let cap = queue.sync { genericPxcRelay?.nativeRateLimit }
                                onLog("\(profile.label)协商尺寸 \(size.width)×\(size.height)；peerRequestedFPS=\(conn.explicitlyRequestedFPS.map(String.init) ?? "unknown")；nativeRelayReferenceFPS=\(cap.map(String.init) ?? "none")；fallbackEncoderFPS=\(effectiveFps) fallbackEncoderBps=\(effectiveBitrate)（仅兼容编码目标）")
                            } else {
                                onLog("\(profile.label)协商尺寸 \(size.width)×\(size.height)@\(size.fps)，兼容编码目标 \(effectiveFps) FPS / \(String(format: "%.1f", Double(effectiveBitrate) / 1_000_000)) Mbit/s")
                            }
                        } else {
                            onLog("\(profile.label)协商尺寸 \(size.width)×\(size.height)@\(size.fps)，编码 \(effectiveFps) FPS / \(String(format: "%.1f", Double(effectiveBitrate) / 1_000_000)) Mbit/s")
                        }
                        if onNegotiatedCanvas != nil { report(CWL("控制已连接，等待车机拉帧…")) }
                        else { report(testPattern ? CWL("车机已连接，正在准备测试图案…") : "车机已连接，等待 CarPlay 画面…") }
                        if recovered {
                            onLog("\(profile.label)已重新握手（本机 Wi-Fi \(attemptAddress)），等待新画面")
                            onReconnected?(attemptAddress)
                            if isNWT150 || profile.usesExperimentalDiscovery { requestKeyframe() }
                        }
                        if isVoge250RR {
                            try pumpVoge250RR(conn)
                            break
                        }
                        var first = true
                        var activeMediaRevision: Int?
                        var reportedFirstWrite = false
                        var nextFrame = ProcessInfo.processInfo.systemUptime
                        let respondsToEveryPull = profile.pxcVariant.respondsToEveryPull
                        let usesPacedFrameReplies = usesFreshVideoRecovery
                        let interval = 1.0 / Double(effectiveFps)
                        while active {
                            try conn.checkHealth()
                            if onNegotiatedCanvas != nil, !reportedFirstWrite, conn.hasWrittenLegacyVideo {
                                reportedFirstWrite = true
                                report(CWL("正在向车机发帧 · {1}", ["\(encodeWidth)×\(encodeHeight) · H.264"]))
                            }
                            // Native frames are submitted on arrival, not copied by a second
                            // pull-driven producer. Retain this worker for connection supervision
                            // and the unchanged compatibility encoder if a real mismatch occurs.
                            if coreOwnsGenericPulls && queue.sync(execute: { genericPxcRelay != nil }) {
                                let revision = try conn.waitForH264Request()
                                activeMediaRevision = revision
                                if queue.sync(execute: { nativeRejection == nil }), conn.requestDirectKeyframeIfNeeded(revision: revision) { requestKeyframe() }
                                if conn.hasWrittenDirectVideo {
                                    retryAttempt = 0; disconnectedSince = nil
                                    if !reportedFirstWrite {
                                        reportedFirstWrite = true
                                        publishAutomotiveState(.transmitting)
                                        report("正在投屏 · \(encodeWidth)×\(encodeHeight) · H.264")
                                    }
                                }
                                continue
                            }
                            // A real media reset can occur while no new decoded picture exists.
                            // Handle it before the existing ready/pace check, not after encoding.
                            if coreOwnsGenericPulls, let revision = conn.directNativeRevision, revision != activeMediaRevision {
                                let replacing = activeMediaRevision != nil
                                queue.sync {
                                    if latestGenericRevision != revision {
                                        latest = nil; latestDecodedAt = nil; latestGenericRevision = nil
                                    }
                                    lastKeyframe = -.infinity
                                }
                                activeMediaRevision = revision
                                first = true
                                if replacing { requestKeyframe() }
                            }
                            var pullRevision: Int?
                            if respondsToEveryPull { pullRevision = try conn.waitForH264Request() }
                            let (ready, nativeRelay) = queue.sync { () -> (Bool, Bool) in
                                if testPattern && profile.usesEasyConnCore { return (true, false) }
                                if let genericPxcRelay { return (genericPxcRelay.hasFrame, onGenericNegotiation != nil) }
                                return (profile.pxcVariant == .ufr150vvl ? !pendingUFRFrames.isEmpty : latest != nil, false)
                            }
                            if usesPacedFrameReplies {
                                if !ready {
                                    try conn.sendEmptyFrame()
                                    continue
                                }
                                while active {
                                    try conn.checkHealth()
                                    let remaining = nextFrame - ProcessInfo.processInfo.systemUptime
                                    if remaining <= 0 { break }
                                    Thread.sleep(forTimeInterval: min(remaining, 0.02))
                                }
                                guard active else { break }
                                let now = ProcessInfo.processInfo.systemUptime
                                nextFrame = (now - nextFrame > interval) ? (now + interval) : (nextFrame + interval)
                            } else {
                                // A validated compressed relay is already paced by the source and peer pulls.
                                // Do not add a second sender interval to each pull; preserve transcode pacing.
                                let remaining = nativeRelay ? 0 : nextFrame - ProcessInfo.processInfo.systemUptime
                                if !ready || remaining > 0 {
                                    if respondsToEveryPull { try conn.sendEmptyFrame() }
                                    else { Thread.sleep(forTimeInterval: ready ? min(remaining, 0.04) : (nativeRelay ? 0.005 : 0.05)) }
                                    continue
                                }
                                if !respondsToEveryPull { pullRevision = try conn.waitForH264Request() }
                                nextFrame = ProcessInfo.processInfo.systemUptime + interval
                            }
                            guard active else { break }
                            let revision = profile.usesEasyConnCore ? pullRevision : nil
                            if let revision, revision != activeMediaRevision {
                                // The generic fallback handles its current revision above. A reset
                                // racing this pull must not relabel an old picture as current.
                                if coreOwnsGenericPulls { continue }
                                if activeMediaRevision != nil {
                                    queue.sync { genericPxcRelay?.resynchronize(); lastKeyframe = -.infinity }
                                    if !testPattern { requestKeyframe() }
                                }
                                activeMediaRevision = revision
                                first = true
                            }
                            let result = queue.sync { () -> H264EncodedFrame? in
                                guard active else { return nil }
                                if coreOwnsGenericPulls {
                                    guard let revision, conn.directNativeRevision == revision else { return nil }
                                }
                                return nextEncodedFrame(at: ProcessInfo.processInfo.systemUptime, forceKeyframe: first, genericRevision: revision)
                            }
                            guard let result else {
                                // The generic core owns the actual 114 reply, including its bounded
                                // NO_FRAME wait. A retired/empty producer queue is not a socket
                                // failure. Do not hold the worker for a second recovery deadline.
                                // First-frame and real connection failure recovery remain in the core.
                                if coreOwnsGenericPulls { continue }
                                if respondsToEveryPull { try conn.sendEmptyFrame(); continue }
                                // 车机已经拉帧，这里保留请求，最多等 3 秒以容忍锁屏重建期间的编码恢复与关键帧到达。
                                var recovered: H264EncodedFrame?
                                for _ in 0..<(nativeRelay ? 300 : 60) where active && recovered == nil {
                                    try conn.checkHealth()
                                    Thread.sleep(forTimeInterval: nativeRelay ? 0.01 : 0.05)
                                    recovered = queue.sync {
                                        nextEncodedFrame(at: ProcessInfo.processInfo.systemUptime, forceKeyframe: true, genericRevision: revision)
                                    }
                                }
                                guard let recovered else { throw TailingError.timeout("等待 H.264 编码画面") }
                                guard try conn.submitH264(recovered.data, keyframe: recovered.isKeyframe, openCfMotoRevision: revision) else {
                                    if !testPattern { requestKeyframe() }
                                    continue
                                }
                                retryAttempt = 0; disconnectedSince = nil
                                if first { publishAutomotiveState(.transmitting) }
                                first = false
                                if !reportedFirstWrite { reportVideoSubmitted() }
                                continue
                            }
                            guard try conn.submitH264(result.data, keyframe: result.isKeyframe, openCfMotoRevision: revision) else {
                                first = true
                                if !testPattern { requestKeyframe() }
                                continue
                            }
                            retryAttempt = 0; disconnectedSince = nil
                            if first { publishAutomotiveState(.transmitting) }
                            first = false
                            if !reportedFirstWrite { reportVideoSubmitted() }
                        }
                    } catch {
                        if active {
                            // A retired plain-handshake challenge is not transient.
                            // Stop rather than repeatedly requesting an incompatible handshake.
                            if profile.automotiveAdapter != nil,
                               error is FordPlainProtocol.ConnectionError {
                                publishAutomotiveState(.disconnected)
                                clearConnection(conn)
                                conn.close()
                                onLog(error.localizedDescription)
                                report(error.localizedDescription)
                                onGiveUp?()
                                break
                            }
                            if profile.discoversEasyConn && !profile.usesExperimentalDiscovery && !profile.pxcVariant.respondsToEveryPull
                                && profile.pxcVariant != .easyConnLegacy && profile.pxcVariant != .cfmoto800MTX && !isNWT150 {
                                onLog("\(profile.label)输出失败：\(error.localizedDescription)")
                                break
                            }
                            publishAutomotiveState(.connecting)
                            let now = ProcessInfo.processInfo.systemUptime
                            if disconnectedSince == nil { disconnectedSince = now }
                            clearConnection(conn)
                            conn.close()
                            if !isVoge250RR, let since = disconnectedSince, reconnectExpired(since: since, now: now) { break }
                            let delay = usesFordCandidates && !fordCandidates.isEmpty ? 0.25 : retryDelays[min(retryAttempt, retryDelays.count - 1)]
                            retryAttempt += 1
                            if onNegotiatedCanvas != nil { onLog("\(profile.label) · 失败前阶段：\(status)") }
                            onLog("\(profile.label)输出中断（\(error.localizedDescription)），\(String(format: "%.1f", delay)) 秒后自动重连（第 \(retryAttempt) 次）")
                            report("\(profile.label)断开，正在重连…")
                            sleepWhileActive(delay)
                            continue
                        }
                    }
                    clearConnection(conn)
                    conn.close()
                }
                publishAutomotiveState(.disconnected)
                closeCurrentConnection()
                queue.async { [self] in close() }
            }
        }

        // Do not open the dashboard pull queue until a decoded CarPlay frame is available.
        private func waitForFirstVideoFrame() -> Bool {
            let deadline = ProcessInfo.processInfo.systemUptime + 45
            report("等待 iPhone 建立视频流…")
            requestKeyframe()
            while active {
                if queue.sync(execute: { latest != nil }) { return active }
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    onLog("\(profile.label)：45 秒内未收到可解码的 CarPlay 首帧，尚未连接车机")
                    report("CarPlay 未提供可用画面，请重新启动")
                    onGiveUp?()
                    return false
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return false
        }

        private func pumpVoge250RR(_ conn: PxcConnection) throws {
            var generation = -1
            var nextFrame = -Double.infinity
            var first = true
            var needsKeyframe = true
            var missingFrameSince: TimeInterval?
            var stats = VogeVideoStats()
            let interval = 1.0 / Double(effectiveFps)
            while active {
                let current = try conn.waitForH264Request()
                if current != generation {
                    generation = current
                    nextFrame = -.infinity
                    first = true
                    needsKeyframe = true
                    missingFrameSince = nil
                    stats = VogeVideoStats()
                    queue.sync {
                        latest = nil
                        waitingForIDR = true
                        encoder?.invalidate()
                        encoder = nil
                        lastKeyframe = -.infinity
                    }
                    if !testPattern { requestKeyframe() }
                }
                while active, conn.streamGeneration == generation {
                    try conn.checkHealth()
                    let now = ProcessInfo.processInfo.systemUptime
                    if let since = missingFrameSince, now - since >= 5 {
                        throw TailingError.timeout("等待无极 250RR 的 H.264 画面")
                    }
                    if now < nextFrame {
                        // A lone pull can wait for the next frame. When the dashboard
                        // pipelines pulls, acknowledge the surplus without replaying H.264.
                        if conn.hasQueuedVogePull(generation: generation) {
                            if try conn.sendVogeVideo(nil, generation: generation) { stats.emptyReplies += 1 }
                            break
                        }
                        Thread.sleep(forTimeInterval: min(nextFrame - now, 0.01))
                        continue
                    }
                    // Pace from the start of encoding, so encoding and TCP writes do not
                    // add to the frame interval. Do not send catch-up bursts after a delay.
                    let encodeStarted = ProcessInfo.processInfo.systemUptime
                    let frame = queue.sync { () -> H264EncodedFrame? in
                        let image = testPattern ? renderTestPattern(at: encodeStarted) : latest
                        guard let image else { return nil }
                        return encode(image, at: encodeStarted, forceKeyframe: needsKeyframe || encodeStarted - lastKeyframe >= 0.5)
                    }
                    guard active, conn.streamGeneration == generation else { break }
                    guard let frame, !needsKeyframe || (frame.isKeyframe && H264AnnexB.containsNAL(type: 5, in: frame.data)) else {
                        needsKeyframe = true
                        if missingFrameSince == nil { missingFrameSince = encodeStarted }
                        stats.retries += 1
                        if conn.hasQueuedVogePull(generation: generation) {
                            if try conn.sendVogeVideo(nil, generation: generation) { stats.emptyReplies += 1 }
                            break
                        }
                        Thread.sleep(forTimeInterval: 0.01)
                        continue
                    }
                    let writeStarted = ProcessInfo.processInfo.systemUptime
                    guard try conn.sendVogeVideo(frame.data, keyframe: frame.isKeyframe, generation: generation) else { break }
                    needsKeyframe = false
                    missingFrameSince = nil
                    let sent = ProcessInfo.processInfo.systemUptime
                    nextFrame = encodeStarted + interval
                    if let summary = stats.record(frame, at: sent, encodeTime: writeStarted - encodeStarted, writeTime: sent - writeStarted) {
                        onLog(summary)
                    }
                    if first {
                        first = false
                        if testPattern { onLog("无极 250RR 测试图案：已发送首个 H.264 关键帧（\(encodeWidth)×\(encodeHeight)）") }
                        report(testPattern ? CWL("测试图案发送中 · {1}×{2}", [String(encodeWidth), String(encodeHeight)])
                                           : "正在投屏 · \(encodeWidth)×\(encodeHeight) · H.264")
                    }
                    break
                }
            }
        }

        private struct VogeVideoStats {
            private var start: TimeInterval?
            private var frames = 0
            private var bytes = 0
            private var largestFrame = 0
            private var maxEncode: TimeInterval = 0
            private var maxWrite: TimeInterval = 0
            var retries = 0
            var emptyReplies = 0

            mutating func record(_ frame: H264EncodedFrame, at now: TimeInterval,
                                 encodeTime: TimeInterval, writeTime: TimeInterval) -> String? {
                let start = self.start ?? now
                self.start = start
                frames += 1
                bytes += frame.data.count
                largestFrame = max(largestFrame, frame.data.count)
                maxEncode = max(maxEncode, encodeTime)
                maxWrite = max(maxWrite, writeTime)
                let elapsed = now - start
                guard elapsed >= 5 else { return nil }
                let summary = String(format: "无极 250RR 视频 %.1f FPS / %.2f Mbit/s，最大帧 %.1f KiB，最长编码 %.0f ms / 写入 %.0f ms，等待新帧 %d 次，空响应 %d",
                                     Double(frames) / elapsed, Double(bytes) * 8 / elapsed / 1_000_000,
                                     Double(largestFrame) / 1024, maxEncode * 1000, maxWrite * 1000, retries, emptyReplies)
                self = VogeVideoStats(start: now)
                return summary
            }
        }

        private func renderTestPattern(at time: TimeInterval) -> CVPixelBuffer? {
            let width = encodeWidth, height = encodeHeight
            if testPatternBuffer.map({ CVPixelBufferGetWidth($0) != width || CVPixelBufferGetHeight($0) != height }) ?? true {
                var buffer: CVPixelBuffer?
                let result = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
                guard result == kCVReturnSuccess else { return nil }
                testPatternBuffer = buffer
            }
            guard let buffer = testPatternBuffer else { return nil }
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let strip = bounds.height * 0.2
            let colors: [CIColor] = [CIColor(red: 1, green: 0, blue: 0),
                                     CIColor(red: 0, green: 1, blue: 0),
                                     CIColor(red: 0, green: 0, blue: 1)]
            var pattern = CIImage(color: .black).cropped(to: bounds)
            for (index, color) in colors.enumerated() {
                let band = CGRect(x: CGFloat(index) * bounds.width / 3, y: strip,
                                  width: bounds.width / 3, height: bounds.height - strip)
                pattern = CIImage(color: color).cropped(to: band).composited(over: pattern)
            }
            let progress = CGFloat(time.truncatingRemainder(dividingBy: 2) / 2)
            let marker = CGRect(x: progress * bounds.width * 0.9, y: 0, width: bounds.width * 0.1, height: strip)
            pattern = CIImage(color: .white).cropped(to: marker).composited(over: pattern)
            compositor.render(pattern, to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
            return buffer
        }

        private var active: Bool { lock.withLock { !cancelled } }

        private func reconnectExpired(since: TimeInterval, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
            guard now - since >= 180 else { return false }
            onLog("\(profile.label)连续 3 分钟无法连接车机，已自动停止以节省后台资源")
            report("\(profile.label)持续连接失败，已自动停止")
            onGiveUp?()
            return true
        }

        private func isCurrentConnection(_ token: UUID) -> Bool {
            lock.withLock { !cancelled && connectionAttempt == token }
        }

        private func isCurrentAutomotiveAttempt(_ token: UUID, revision: Int? = nil) -> Bool {
            if let revision {
                guard let current = lock.withLock({ !cancelled && automotiveAttempt == token ? connection : nil }),
                      current.automotiveMediaSnapshot.revision == revision else { return false }
            }
            return lock.withLock { !cancelled && automotiveAttempt == token }
        }

        func requestMirrorPage(completion: @escaping (Bool) -> Void) {
            guard let conn = lock.withLock({ !cancelled ? connection : nil }) else { completion(false); return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self, weak conn] in
                guard let self, let conn, self.lock.withLock({ !self.cancelled && self.connection === conn }) else { completion(false); return }
                do {
                    guard try conn.requestMirrorPage() else { completion(false); return }
                    self.queue.async {
                        guard self.lock.withLock({ !self.cancelled && self.connection === conn }) else {
                            completion(false); return
                        }
                        self.lastKeyframe = -.infinity
                        self.requestKeyframe()
                        completion(true)
                    }
                } catch {
                    self.onLog("本田手动恢复投屏页失败：\(error.localizedDescription)")
                    completion(false)
                }
            }
        }

        private func installConnection(_ next: PxcConnection, attempt: UUID) -> Bool {
            let previous: PxcConnection? = lock.withLock {
                guard !cancelled else { return nil }
                let old = connection
                retireEasyConnTouchesLocked()
                connection = next
                connectionAttempt = attempt
                automotiveAttempt = profile.automotiveAdapter == nil ? nil : attempt
                return old
            }
            previous?.close()
            return active
        }

        private func clearConnection(_ target: PxcConnection) {
            lock.withLock {
                if connection === target {
                    retireEasyConnTouchesLocked()
                    connection = nil; automotiveAttempt = nil; connectionAttempt = nil
                }
            }
            // The closing connection's queued release may now be stale. Explicitly
            // release its held touch before the next attempt can be installed.
            if profile.automotiveAdapter != nil {
                queue.sync { releaseAutomotiveTouch(); automotiveSourceSize = nil; automotiveRelay = nil; automotiveDecodedGeneration = nil }
            }
            if profile.usesEasyConnCore && profile.automotiveAdapter == nil {
                queue.sync { genericPxcRelay = nil; genericPxcRelayReported = false; latest = nil; latestGenericRevision = nil; latestDecodedAt = nil; waitingForIDR = true }
            }
        }

        private func closeCurrentConnection() {
            let current = lock.withLock { () -> PxcConnection? in
                let old = connection
                retireEasyConnTouchesLocked()
                connection = nil
                automotiveAttempt = nil
                connectionAttempt = nil
                return old
            }
            current?.close()
        }

        private func sleepWhileActive(_ seconds: TimeInterval) {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while active {
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                if remaining <= 0 { break }
                Thread.sleep(forTimeInterval: min(remaining, 0.05))
            }
        }

        func cancel() {
            let current = lock.withLock { () -> PxcConnection? in
                cancelled = true
                let old = connection
                retireEasyConnTouchesLocked()
                connection = nil
                automotiveAttempt = nil
                connectionAttempt = nil
                return old
            }
            current?.close()
        }

        func dropUnsupportedVideo() {
            if tracksVideo { videoDiagnostics.drop(.unsupportedCodec) }
        }

        func append(_ data: Data, keyframe: Bool, nalRanges: [Range<Int>]? = nil) {
            let arrivedAt = ProcessInfo.processInfo.systemUptime
            var firstFrame = false
            let directNative = profile.usesEasyConnCore && profile.automotiveAdapter == nil && onGenericNegotiation != nil && !testPattern
            let (accepted, needsKeyframe, resetDecoder, generation): (Bool, Bool, Bool, Int?) = lock.withLock {
                guard !cancelled, acceptingFrames else { return (false, false, false, nil) }
                if tracksVideo {
                    videoDiagnostics.ingress(bytes: data.count, at: arrivedAt)
                    videoDiagnostics.backlog(frames: inputFlow.queued)
                }
                receivedFrames += 1
                if receivedFrames == 1 { firstFrame = true }
                if profile.automotiveAdapter != nil {
                    let decision = automotiveInputGate.admit(queued: inputFlow.queued, keyframe: keyframe,
                        now: ProcessInfo.processInfo.systemUptime)
                    if decision.accept { inputFlow.recordExternalAdmission() }
                    return (decision.accept, decision.requestKeyframe, decision.resetDecoder, decision.generation)
                }
                switch inputFlow.admit(isKeyFrame: keyframe) {
                case .deliver: return (true, false, false, nil)
                case .skip: return (false, false, false, nil)
                case .requestKeyFrame: return (false, true, false, nil)
                @unknown default: return (false, false, false, nil)
                }
            }
            if firstFrame { onLog("\(profile.label) 已收到 CarPlay 视频帧（首帧 \(data.count) 字节，关键帧=\(keyframe)）") }
            if needsKeyframe {
                requestKeyframe()
                if profile.automotiveAdapter != nil {
                    queue.async { [weak self] in
                        guard let self, !self.automotiveFrameIsCurrent else { return }
                        self.releaseAutomotiveTouch(); self.automotiveSourceSize = nil
                    }
                }
            }
            guard accepted else {
                if tracksVideo { videoDiagnostics.drop(.inputBacklog) }
                // The receiver's global retry is completed on source IDR arrival,
                // even if this handoff rejects it. A genuinely lost IDR, unlike a
                // subsequent P-frame or empty pull, needs a new recovery request.
                if directNative, keyframe, !needsKeyframe,
                   lock.withLock({ !cancelled && acceptingFrames && connection != nil }) {
                    requestKeyframe()
                }
                return
            }
            // Capture connection and media epoch at ingress, before the asynchronous
            // adaptation handoff. Do not retag a frame after a new 112/reconnect.
            let directConnection = directNative ? lock.withLock { connection } : nil
            let directRevision = directConnection?.directNativeRevision
            queue.async { [self] in
                defer { lock.withLock { inputFlow.consumed() } }
                let started = ProcessInfo.processInfo.systemUptime
                if tracksVideo { videoDiagnostics.record(.queue, seconds: started - arrivedAt) }
                defer { reportVideoDiagnostics() }
                guard lock.withLock({ !cancelled && acceptingFrames && (generation == nil || generation == automotiveInputGate.generation) }) else {
                    if tracksVideo { videoDiagnostics.drop(.retiredFrame) }
                    return
                }
                // The fallback decoder must obey the same ingress ownership as direct relay.
                if directNative {
                    guard let conn = directConnection, let revision = directRevision,
                          lock.withLock({ connection === conn }), conn.directNativeRevision == revision else {
                        if tracksVideo { videoDiagnostics.drop(.retiredFrame) }
                        return
                    }
                }
                if resetDecoder {
                    decoder?.invalidate(); decoder = nil
                    automotiveRelay?.reset()
                    lock.withLock { decoded = nil; decodeError = nil }
                    waitingForIDR = true
                    discardStaleFrame()
                    automotiveDecodedGeneration = nil
                    onLog("汽车亿连解码队列恢复：丢弃过期画面，从新关键帧重建")
                }
                if genericPxcRelay != nil {
                    let previousParameters = parameters
                    let now = ProcessInfo.processInfo.systemUptime
                    let result: GenericEasyConnH264Relay.Result
                    var directSubmissionAttempted = false
                    if directNative {
                        guard let conn = directConnection, let revision = directRevision else { return }
                        result = genericPxcRelay!.append(data, parameters: &parameters, now: arrivedAt,
                            directSubmit: { frame, idr in
                                directSubmissionAttempted = true
                                let admission = conn.offerDirectH264(frame, keyframe: idr, revision: revision)
                                if admission.requestKeyframe { self.requestKeyframe() }
                                return admission.accepted
                            }, retireDirectReferences: { conn.retireDirectVideoReferences(revision: revision) }, nalRanges: nalRanges)
                        // An epoch can change during adaptation as well as before it.
                        guard conn.directNativeRevision == revision else { return }
                    } else {
                        result = genericPxcRelay!.append(data, parameters: &parameters, now: now, nalRanges: nalRanges)
                    }
                    if tracksVideo { videoDiagnostics.record(.adaptation, seconds: ProcessInfo.processInfo.systemUptime - now) }
                    if previousParameters != parameters { waitingForIDR = true }
                    switch result {
                    case .queued:
                        nativeRejection = nil
                        updateEasyConnTouchSource(ProjectionCanvas(width: encodeWidth, height: encodeHeight))
                        if !genericPxcRelayReported {
                            genericPxcRelayReported = true
                            onLog("亿连通用：已启用 H.264 原码流直通（\(encodeWidth)×\(encodeHeight)）" + (directNative ? "；单一协议发送队列" : ""))
                        }
                    case .waiting:
                        // The lower queue owns native dependency loss and IDR requests.
                        if directNative {
                            if keyframe && !directSubmissionAttempted && nativeRejection == nil { requestKeyframe() }
                            break
                        }
                        if tracksVideo, genericPxcRelay?.waitingForKeyframe == true { videoDiagnostics.drop(.waitingForKeyframe) }
                        if genericPxcRelay?.waitingForKeyframe == true, now - genericPxcKeyframeRequestedAt >= 0.5 {
                            genericPxcKeyframeRequestedAt = now
                            requestKeyframe()
                        }
                    case .incompatible(let reason):
                        if directNative && nativeCanvasSelection != nil {
                            // Keep the compressed path alive for a subsequent valid SPS/IDR,
                            // but never instantiate a decoder/encoder for the native mode.
                            if nativeRejection != reason {
                                if let revision = directRevision { directConnection?.retireDirectVideoReferences(revision: revision) }
                                nativeRejection = reason
                                genericPxcRelayReported = false
                                updateEasyConnTouchSource(nil)
                                onLog("亿连原生直通不兼容（\(reason)）；不进行二次编码，请选择兼容画布或专用配置")
                            }
                            return
                        }
                        if directNative, let conn = directConnection, let revision = directRevision {
                            conn.retireDirectVideoReferences(revision: revision)
                        }
                        genericPxcRelay = nil
                        genericPxcRelayReported = false
                        decoder?.invalidate(); decoder = nil
                        encoder?.invalidate(); encoder = nil
                        latest = nil; waitingForIDR = true; lastKeyframe = -.infinity
                        updateEasyConnTouchSource(nil)
                        onLog("亿连通用：原码流直通不兼容（\(reason)），本次连接回退兼容转码")
                        requestKeyframe()
                        decode(data, keyframe: keyframe, automotiveGeneration: generation, genericRevision: directRevision)
                    }
                } else if nativeCanvasSelection == nil && !appendAutomotiveRelay(data, generation: generation) {
                    decode(data, keyframe: keyframe, automotiveGeneration: generation, genericRevision: directRevision)
                }
            }
        }

        // Automotive only: apply media revisions without breaking the pull connection.
        // Size changes still reconnect in PxcConnection; rate/bitrate changes reopen the
        // existing encoder and start with IDR. Never send an old-revision frame after ACK.
        private func applyAutomotiveMedia(_ snapshot: (size: PxcConnection.MediaSize, bitrate: Int?, revision: Int), opening: Bool) {
            guard let adapter = profile.automotiveAdapter else { return }
            let size = snapshot.size
            let policy = adapter.mediaPolicy(width: size.width, height: size.height, peerFPS: size.fps, peerBitrate: snapshot.bitrate)
            releaseAutomotiveTouch(); automotiveSourceSize = nil
            if opening || automotiveRelay != nil {
                decoder?.invalidate(); decoder = nil; latest = nil
                waitingForIDR = true; automotiveDecodedGeneration = nil
            }
            encoder?.invalidate(); encoder = nil; lastKeyframe = -.infinity
            encodeWidth = size.width; encodeHeight = size.height
            effectiveFps = policy.fps; effectiveBitrate = policy.bitrate
            automotiveTargetBitrate = policy.bitrate
            automotiveCongestion = .init()
            automotiveAppliedRevision = snapshot.revision
            // Reuse the configured source fps and actual H.264 SPS dimensions. After any
            // mid-session renegotiation, stay in transcode until the next connection.
            if opening, !testPattern, adapter.relayRequested,
               AutomotiveH264Relay.compatible(sourceWidth: adapter.sourceWidth ?? 0, sourceHeight: adapter.sourceHeight ?? 0,
                 sourceFPS: adapter.sourceFPS ?? 0, width: size.width, height: size.height, fps: policy.fps) {
                automotiveRelay = .init(width: size.width, height: size.height, bitrate: policy.bitrate)
                automotiveRelayKeyframeAt = -.infinity
                automotiveRelayWaitingSince = ProcessInfo.processInfo.systemUptime
                onLog("汽车亿连：等待 Baseline SPS/PPS 与 IDR，尝试原码流直传")
            } else {
                automotiveRelay = nil
                onLog("汽车亿连：兼容转码 \(size.width)×\(size.height) @\(policy.fps) FPS / \(policy.bitrate) bit/s")
            }
            requestKeyframe()
        }

        private func pumpAutomotive(_ conn: PxcConnection, recovered: Bool, address: String, onTransmission: () -> Void) throws {
            guard let adapter = profile.automotiveAdapter else { return }
            let initial = conn.automotiveMediaSnapshot
            queue.sync { applyAutomotiveMedia(initial, opening: true) }
            if recovered { onReconnected?(address) }
            var first = true
            var recordedRevision = -1
            var nextFrame = ProcessInfo.processInfo.systemUptime
            report(testPattern ? "车机已连接，准备测试图案…" : "车机已连接，等待 CarPlay 画面…")
            while active {
                try conn.checkHealth()
                _ = try conn.waitForH264Request()
                let deadline = ProcessInfo.processInfo.systemUptime + 3
                var answered = false
                while active && !answered {
                    try conn.checkHealth()
                    let snapshot = conn.automotiveMediaSnapshot
                    let settings = queue.sync { () -> (Int, Bool) in
                        if automotiveAppliedRevision != snapshot.revision {
                            applyAutomotiveMedia(snapshot, opening: false)
                            first = true
                            nextFrame = ProcessInfo.processInfo.systemUptime
                        }
                        return (effectiveFps, automotiveRelay != nil)
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    if now < nextFrame {
                        // Ford expects an immediate empty reply when no new frame is due.
                        if adapter.handshake == .fordPlain { try conn.sendEmptyFrame(); break }
                        Thread.sleep(forTimeInterval: min(nextFrame - now, 0.02)); continue
                    }
                    let result = queue.sync { () -> H264EncodedFrame? in
                        guard active else { return nil }
                        if automotiveRelay != nil, let since = automotiveRelayWaitingSince, now - since >= 3 {
                            leaveAutomotiveRelay(reason: "未及时收到完整直传关键帧")
                        }
                        if automotiveRelay != nil {
                            guard automotiveFrameIsCurrent, let data = automotiveRelay?.pop() else { return nil }
                            let idr = H264AnnexB.containsNAL(type: 5, in: data)
                            if first && !idr { requestKeyframe(); return nil }
                            automotiveSourceSize = (encodeWidth, encodeHeight)
                            return H264EncodedFrame(data: data, isKeyframe: idr,
                                presentationTime: CMTime(seconds: now, preferredTimescale: 1_000_000))
                        }
                        let source = testPattern ? renderTestPattern(at: now) : nextImage()
                        guard let image = source else { return nil }
                        return encode(image, at: now, forceKeyframe: first)
                    }
                    guard let frame = result else {
                        if adapter.handshake == .fordPlain { try conn.sendEmptyFrame(); break }
                        guard now < deadline else { throw TailingError.timeout("等待汽车 H.264 画面") }
                        Thread.sleep(forTimeInterval: 0.02); continue
                    }
                    let writeStarted = ProcessInfo.processInfo.systemUptime
                    if try conn.sendAutomotiveH264(frame.data, keyframe: frame.isKeyframe, revision: snapshot.revision) {
                        answered = true; first = false
                        nextFrame = now + 1.0 / Double(settings.0)
                        onTransmission()
                        if frame.isKeyframe, recordedRevision != snapshot.revision {
                            recordedRevision = snapshot.revision
                            let endpoint = conn.automotiveResolvedEndpoint
                            adapter.recordTransmission(address: endpoint.address, package: endpoint.package, invitationPort: endpoint.port,
                                width: snapshot.size.width, height: snapshot.size.height, fps: settings.0, testPattern: testPattern)
                        }
                        let writeDuration = ProcessInfo.processInfo.systemUptime - writeStarted
                        if tracksVideo { videoDiagnostics.written(bytes: frame.data.count, seconds: writeDuration) }
                        queue.sync {
                            reportVideoDiagnostics()
                            if let target = automotiveCongestion.observe(now: ProcessInfo.processInfo.systemUptime,
                                writeSeconds: writeDuration, fps: effectiveFps,
                                current: effectiveBitrate, ceiling: automotiveTargetBitrate) {
                                if automotiveRelay != nil {
                                    leaveAutomotiveRelay(reason: "持续写入拥塞")
                                }
                                effectiveBitrate = target
                                encoder?.invalidate(); encoder = nil; lastKeyframe = -.infinity
                                onLog("汽车亿连网络拥塞自适应：编码目标 \(target) bit/s")
                            }
                        }
                        report("\(testPattern ? "测试图案发送中" : "正在投屏") · \(snapshot.size.width)×\(snapshot.size.height) · \(settings.1 ? "H.264 直传" : "H.264 转码")")
                    } else {
                        if tracksVideo { videoDiagnostics.drop(.writeRejected) }
                        // A new config was ACKed during encode: the same pull is still pending.
                        // Never put an old-revision dependent picture on the wire.
                        if adapter.handshake == .fordPlain { try conn.sendEmptyFrame(); break }
                        guard ProcessInfo.processInfo.systemUptime < deadline else { throw TailingError.timeout("汽车媒体参数连续变化") }
                    }
                }
            }
        }

        private func leaveAutomotiveRelay(reason: String) {
            guard automotiveRelay != nil else { return }
            automotiveRelay = nil; automotiveRelayWaitingSince = nil
            decoder?.invalidate(); decoder = nil; latest = nil
            encoder?.invalidate(); encoder = nil; lastKeyframe = -.infinity
            parameters = VideoParameterSets(codec: .h264); waitingForIDR = true
            automotiveDecodedGeneration = nil; automotiveSourceSize = nil; releaseAutomotiveTouch()
            onLog("汽车亿连直传不适用（\(reason)），本次连接改用兼容转码")
            requestKeyframe()
        }

        private func appendAutomotiveRelay(_ data: Data, generation: Int?) -> Bool {
            guard automotiveRelay != nil else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            let result = automotiveRelay?.append(data, now: now, validate: AutomotiveH264Relay.validateDimensions)
            if tracksVideo { videoDiagnostics.record(.adaptation, seconds: ProcessInfo.processInfo.systemUptime - now) }
            switch result {
            case .accepted?: automotiveDecodedGeneration = generation; automotiveRelayWaitingSince = nil
            case .waiting?:
                guard automotiveRelay?.waitingForKeyframe == true else { return true }
                if tracksVideo { videoDiagnostics.drop(.waitingForKeyframe) }
                automotiveDecodedGeneration = nil; automotiveSourceSize = nil; releaseAutomotiveTouch()
                if automotiveRelayWaitingSince == nil { automotiveRelayWaitingSince = now }
                if now - automotiveRelayKeyframeAt >= 0.5 {
                    automotiveRelayKeyframeAt = now; requestKeyframe()
                }
            case .incompatible?: leaveAutomotiveRelay(reason: "源尺寸、编码或实测码率不兼容")
            case nil: break
            }
            return true
        }

        private func nextEncodedFrame(at now: TimeInterval, forceKeyframe: Bool, genericRevision: Int? = nil) -> H264EncodedFrame? {
            if testPattern && profile.usesEasyConnCore {
                guard let image = renderTestPattern(at: now) else { return nil }
                return encode(image, at: now, forceKeyframe: forceKeyframe)
            }
            if var relay = genericPxcRelay {
                guard let data = relay.pop() else { return nil }
                genericPxcRelay = relay
                let keyframe = H264AnnexB.containsNAL(type: 5, in: data)
                return H264EncodedFrame(data: data, isKeyframe: keyframe,
                    presentationTime: CMTime(seconds: now, preferredTimescale: 1_000_000))
            }
            let consumeOnce = profile.usesEasyConnCore && profile.automotiveAdapter == nil && onGenericNegotiation != nil && !testPattern
            if consumeOnce {
                guard let genericRevision, latestGenericRevision == genericRevision else {
                    latest = nil; latestDecodedAt = nil; latestGenericRevision = nil
                    return nil
                }
            }
            guard let image = nextImage() else { return nil }
            // A pull without a new decoded image is answered by the existing core NO_FRAME path.
            // Keep the image through encode so failure recovery and picture-age evidence still work.
            defer {
                if consumeOnce { latest = nil; latestDecodedAt = nil; latestGenericRevision = nil }
            }
            return encode(image, at: now, forceKeyframe: forceKeyframe)
        }

        /// A complete, self-contained picture at the negotiated resolution. Its encoder
        /// has no shared state with the live stream or with the test pattern generator.
        private static func encodeStartupPicture(width: Int, height: Int) -> Data? {
            var pixelBuffer: CVPixelBuffer?
            guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                      [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
                                      &pixelBuffer) == kCVReturnSuccess,
                  let pixelBuffer else { return nil }
            guard drawStartupPicture(in: pixelBuffer, width: width, height: height) else { return nil }

            let lock = NSLock()
            var picture: Data?
            do {
                let encoder = try H264Encoder(width: width, height: height, fps: 30, bitrate: 1_500_000) { result in
                    guard let frame = try? result.get(), frame.isKeyframe,
                          H264AnnexB.containsNAL(type: 5, in: frame.data) else { return }
                    lock.withLock { picture = frame.data }
                }
                try encoder.encode(pixelBuffer, presentationTime: .zero, forceKeyframe: true)
                encoder.complete()
                return lock.withLock { picture }
            } catch {
                return nil
            }
        }

        private static func drawStartupPicture(in buffer: CVPixelBuffer, width: Int, height: Int) -> Bool {
            guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            guard let pixels = CVPixelBufferGetBaseAddress(buffer),
                  let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return false }
            context.setFillColor(CGColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // Use a Chinese-capable system font because this frame is encoded and sent
            // to the dashboard as actual CarPlay video, not rendered by the vehicle UI.
            let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, CGFloat(min(width, height)) * 0.065, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.95, alpha: 1)
            ]
            let title = NSAttributedString(string: "正在启动 CarPlay", attributes: attributes)
            let line = CTLineCreateWithAttributedString(title as CFAttributedString)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            context.textPosition = CGPoint(x: (CGFloat(width) - bounds.width) / 2 - bounds.minX,
                                           y: (CGFloat(height) - bounds.height) / 2 - bounds.minY)
            CTLineDraw(line, context)
            return true
        }

        private func nextImage() -> CVPixelBuffer? {
            guard automotiveFrameIsCurrent else { return nil }
            guard profile.pxcVariant == .ufr150vvl else { return latest }
            guard !pendingUFRFrames.isEmpty else { return nil }
            return pendingUFRFrames.removeFirst()
        }

        private func decode(_ data: Data, keyframe: Bool, automotiveGeneration: Int? = nil, genericRevision: Int? = nil) {
            autoreleasepool {
                let adaptingAt = ProcessInfo.processInfo.systemUptime
                do {
                    var picture: [Data] = []
                    for unit in try AnnexB.units(in: data) {
                        if VideoCodec.h264.parameterSet(unit) != nil {
                            if parameters.absorb(unit) {
                                waitingForIDR = true
                                discardStaleFrame()
                            }
                        } else { picture.append(unit) }
                    }
                    if tracksVideo { videoDiagnostics.record(.adaptation, seconds: ProcessInfo.processInfo.systemUptime - adaptingAt) }
                    if waitingForIDR {
                        guard parameters.isComplete, keyframe, !picture.isEmpty else {
                            if tracksVideo && !picture.isEmpty { videoDiagnostics.drop(.waitingForKeyframe) }
                            return
                        }
                        guard ProcessInfo.processInfo.systemUptime - lastCodecFailure >= 0.5 else {
                            requestKeyframe()
                            return
                        }
                        decoder?.invalidate()
                        decoder = try TailingH264Decoder(configuration: parameters.decoderConfigurationRecord(),
                            output: { [weak self] image in
                                guard let self else { return }
                                self.lock.withLock { self.decoded = image }
                            }, failure: { [weak self] error in
                                guard let self else { return }
                                self.lock.withLock { self.decodeError = error }
                            })
                        waitingForIDR = false
                    }
                    guard let decoder, !picture.isEmpty else { return }
                    let decodeStarted = ProcessInfo.processInfo.systemUptime
                    try decoder.decode(AnnexB.lengthPrefixed(picture),
                        presentationTimeMicroseconds: Int64(ProcessInfo.processInfo.systemUptime * 1_000_000), isKeyframe: keyframe)
                    decoder.waitForFrames()
                    let decodedAt = ProcessInfo.processInfo.systemUptime
                    if tracksVideo { videoDiagnostics.record(.decode, seconds: decodedAt - decodeStarted) }
                    let (image, error) = lock.withLock {
                        defer { decoded = nil; decodeError = nil }
                        return (decoded, decodeError)
                    }
                    if let error { throw error }
                    if let image {
                        if profile.pxcVariant == .ufr150vvl {
                            if pendingUFRFrames.count == 6 {
                                pendingUFRFrames.removeAll()
                                waitingForIDR = true
                                requestKeyframe()
                            } else {
                                pendingUFRFrames.append(image)
                            }
                        } else {
                            latest = image
                            latestDecodedAt = decodedAt
                            latestGenericRevision = genericRevision
                            if profile.usesEasyConnCore {
                                updateEasyConnTouchSource(ProjectionCanvas(width: CVPixelBufferGetWidth(image),
                                                                             height: CVPixelBufferGetHeight(image)))
                            }
                            if profile.automotiveAdapter != nil { automotiveDecodedGeneration = automotiveGeneration }
                        }
                    }
                } catch {
                    if tracksVideo { videoDiagnostics.drop(.codecFailure) }
                    decoder?.invalidate()
                    decoder = nil
                    lock.withLock { decoded = nil; decodeError = nil }
                    waitingForIDR = true
                    if profile.usesEasyConnCore { updateEasyConnTouchSource(nil) }
                    discardStaleFrame()
                    logCodecFailure("解码", error)
                    requestKeyframe()
                }
            }
        }

        private func encode(_ image: CVPixelBuffer, at now: Double, forceKeyframe: Bool) -> H264EncodedFrame? {
            autoreleasepool {
                do {
                    if encoder == nil {
                        guard now - lastCodecFailure >= 0.5 else { return nil }
                        let level = [.ns150la, .easyConnLegacy].contains(profile.pxcVariant) ? kVTProfileLevel_H264_Baseline_3_1 : kVTProfileLevel_H264_Baseline_AutoLevel
                        encoder = try H264Encoder(width: encodeWidth, height: encodeHeight,
                                                  fps: effectiveFps, bitrate: effectiveBitrate, profileLevel: level) { [weak self] result in
                            guard let self else { return }
                            self.lock.withLock { self.encoded = result }
                        }
                        lastKeyframe = -.infinity
                    }
                    guard let encoder else { return nil }
                    let stamp = CMTime(seconds: now, preferredTimescale: 1_000_000)
                    let scaleStarted = ProcessInfo.processInfo.systemUptime
                    let fitted = try fittedImage(image)
                    let encodeStarted = ProcessInfo.processInfo.systemUptime
                    try encoder.encode(fitted, presentationTime: stamp,
                                       forceKeyframe: forceKeyframe || lastKeyframe == -.infinity)
                    encoder.complete()
                    let result = lock.withLock {
                        defer { encoded = nil }
                        return encoded
                    }
                    let frame = try result?.get()
                    if tracksVideo {
                        videoDiagnostics.record(.scale, seconds: encodeStarted - scaleStarted)
                        videoDiagnostics.record(.encode, seconds: ProcessInfo.processInfo.systemUptime - encodeStarted)
                        if let latestDecodedAt, profile.pxcVariant != .ufr150vvl {
                            videoDiagnostics.record(.pictureAge, seconds: scaleStarted - latestDecodedAt)
                        }
                    }
                    if profile.automotiveAdapter != nil, !automotiveFrameIsCurrent {
                        // The source queue may have lost a reference during encoding.
                        // Discard this frame and reset the encoder chain before resuming.
                        encoder.invalidate(); self.encoder = nil
                        releaseAutomotiveTouch(); automotiveSourceSize = nil
                        lastKeyframe = -.infinity
                        return nil
                    }
                    if profile.automotiveAdapter != nil, let frame, forceKeyframe || lastKeyframe == -.infinity {
                        guard frame.isKeyframe, H264AnnexB.containsNAL(type: 5, in: frame.data) else { return nil }
                    }
                    if frame != nil, profile.automotiveAdapter != nil, !testPattern {
                        let source = (CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))
                        if let old = automotiveSourceSize, old != source { releaseAutomotiveTouch() }
                        automotiveSourceSize = source
                    }
                    if frame?.isKeyframe == true { lastKeyframe = now }
                    return frame
                } catch H264EncoderError.frameDropped {
                    // A synchronous drop can also have delivered a callback.
                    // Never consume that stale result on the next submission.
                    lock.withLock { encoded = nil }
                    if tracksVideo { videoDiagnostics.drop(.codecFailure) }
                    return nil
                } catch {
                    if tracksVideo { videoDiagnostics.drop(.codecFailure) }
                    encoder?.invalidate()
                    encoder = nil
                    lastKeyframe = -.infinity
                    lock.withLock { encoded = nil }
                    if discardStaleFrame() { requestKeyframe() }
                    logCodecFailure("编码", error)
                    return nil
                }
            }
        }

        // The output queue owns encoder settings. OpenCfMoto's asynchronous
        // TCP completions remain in its separate PXC transport diagnostics.
        private func reportVideoDiagnostics() {
            guard tracksVideo else { return }
            let path = genericPxcRelay != nil || automotiveRelay != nil ? "passthrough" : "transcode"
            // The generic native stream is paced by the source and real pulls, not the fallback encoder.
            func rateDescription() -> String {
                if onGenericNegotiation != nil, let relay = genericPxcRelay {
                    return "nativeRelayReferenceFPS=\(relay.nativeRateLimit.map(String.init) ?? "none") fallbackEncoderFPS=\(effectiveFps) fallbackEncoderBps=\(effectiveBitrate)"
                }
                return "targetFPS=\(effectiveFps) targetBps=\(effectiveBitrate)"
            }
            if let report = videoDiagnostics.report(mode: "EasyConn",
                format: "H.264 \(path) \(encodeWidth)x\(encodeHeight) \(rateDescription())",
                now: ProcessInfo.processInfo.systemUptime) { onLog(report) }
        }

        @discardableResult
        private func discardStaleFrame() -> Bool {
            guard usesFreshVideoRecovery || profile.automotiveAdapter != nil ||
                    (profile.usesEasyConnCore && profile.automotiveAdapter == nil && onGenericNegotiation != nil && !testPattern) else { return false }
            // An invalidated automotive picture must not leave an interactive stale surface.
            if profile.automotiveAdapter != nil {
                releaseAutomotiveTouch()
                automotiveSourceSize = nil
                automotiveDecodedGeneration = nil
            }
            guard latest != nil else { return false }
            latest = nil; latestDecodedAt = nil; latestGenericRevision = nil
            lastKeyframe = -.infinity
            onLog("\(profile.label) 已停止发送旧画面，等待新帧")
            return true
        }

        /// OpenCfMoto reports active dashboard contacts in negotiated canvas pixels. The video
        /// path uses the same centered aspect-fit as fittedImage(_:); invert that exact viewport
        /// before forwarding normalized contacts to CarPlay HID. If H.264 is passed through, its
        /// SPS has already been checked against the canvas, so source and canvas are identical.
        private func enqueueOpenCfMotoTouches(_ contacts: [EasyConnNormalizedTouch], canvas: VideoCanvas, attempt: UUID) {
            let receivedAt = DispatchTime.now().uptimeNanoseconds
            lock.withLock {
                guard !cancelled, connectionAttempt == attempt, onEasyConnTouches != nil else { return }
                let source = easyConnTouchSource
                easyConnInputQueue.async { [weak self] in
                    guard let self, self.isCurrentConnection(attempt) else { return }
                    let capture = ProjectionTouchCapture(receivedAt: receivedAt,
                        transportQueue: DispatchTime.now().uptimeNanoseconds - receivedAt)
                    self.handleOpenCfMotoTouches(contacts, canvas: canvas, source: source, capture: capture)
                }
            }
        }

        private func handleOpenCfMotoTouches(_ contacts: [EasyConnNormalizedTouch], canvas: VideoCanvas,
                                             source: ProjectionCanvas?, capture: ProjectionTouchCapture) {
            guard let source, canvas.width > 0, canvas.height > 0 else {
                onEasyConnTouches?([], capture)
                return
            }
            let geometry = "canvas=\(canvas.width)x\(canvas.height), source=\(source.width)x\(source.height)"
            if geometry != lastEasyConnTouchGeometry {
                lastEasyConnTouchGeometry = geometry
                if source.width != canvas.width || source.height != canvas.height {
                    if onGenericNegotiation != nil {
                        onLog("亿连原生触控画布不一致：\(geometry)，拒绝未验证的坐标变换")
                    } else {
                        onLog("亿连触控视口映射：\(geometry)，按实际居中等比画面反算 CarPlay HID 坐标")
                    }
                }
            }
            // Generic native mode already validated SPS against RLY17. Do not
            // quantize normalized input to pixels a second time or guess a fit
            // transform for an unverified mismatch. Dedicated profiles retain
            // their original inverse-compositor mapping below.
            if onGenericNegotiation != nil {
                guard source.width == canvas.width, source.height == canvas.height else {
                    onEasyConnTouches?([], capture); return
                }
                let mapped = contacts.compactMap { contact -> TouchPoint? in
                    guard contact.x.isFinite, contact.y.isFinite,
                          (0...1).contains(contact.x), (0...1).contains(contact.y) else { return nil }
                    return TouchPoint(id: contact.id, x: contact.x, y: contact.y)
                }
                onEasyConnTouches?(mapped, capture)
                return
            }
            let mapped = contacts.compactMap { contact -> TouchPoint? in
                let x = Int((contact.x * Double(max(canvas.width - 1, 1))).rounded())
                let y = Int((contact.y * Double(max(canvas.height - 1, 1))).rounded())
                guard let point = AutomotiveEasyConnAdapter.normalizedTouch(x: x, y: y,
                    outputWidth: canvas.width, outputHeight: canvas.height,
                    sourceWidth: source.width, sourceHeight: source.height) else { return nil }
                return TouchPoint(id: contact.id, x: point.0, y: point.1)
            }
            onEasyConnTouches?(mapped, capture)
        }

        private func updateEasyConnTouchSource(_ source: ProjectionCanvas?) {
            lock.withLock {
                guard !cancelled, connectionAttempt != nil, easyConnTouchSource != source else { return }
                if easyConnTouchSource != nil { retireEasyConnTouchesLocked() }
                easyConnTouchSource = source
            }
        }

        // All releases share the input queue with contact updates, including teardown on the worker.
        private func retireEasyConnTouchesLocked() {
            guard easyConnTouchSource != nil else { return }
            easyConnTouchSource = nil
            easyConnInputQueue.async { [callback = onEasyConnTouches] in callback?([], ProjectionTouchCapture(isSynthetic: true)) }
        }

        // Runs on the output queue, sharing the same source geometry as the encoder.
        private func handleAutomotiveTouch(_ event: AutomotiveEasyConnAdapter.TouchEvent?, size: PxcConnection.MediaSize,
                                           capture: ProjectionTouchCapture) {
            guard profile.automotiveAdapter != nil else { return }
            guard let event else {
                releaseAutomotiveTouch(capture: capture); automotiveSourceSize = nil; return
            }
            guard active, automotiveFrameIsCurrent, let source = automotiveSourceSize else {
                releaseAutomotiveTouch(capture: capture); return
            }
            let point = AutomotiveEasyConnAdapter.normalizedTouch(x: event.x, y: event.y,
                outputWidth: size.width, outputHeight: size.height, sourceWidth: source.0, sourceHeight: source.1)
            if let points = automotiveTouches.update(event, point: point) {
                onAutomotiveTouches?(points.map { TouchPoint(id: $0.0, x: $0.1, y: $0.2) }, capture)
            }
        }
        private func releaseAutomotiveTouch(capture: ProjectionTouchCapture = .init(isSynthetic: true)) {
            if automotiveTouches.reset() { onAutomotiveTouches?([], capture) }
        }
        private func fittedImage(_ image: CVPixelBuffer) throws -> CVPixelBuffer {
            let width = encodeWidth, height = encodeHeight
            if CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height { return image }
            let buffer: CVPixelBuffer
            if let existing = scaledBuffer, scaledBufferSize == (width, height) {
                buffer = existing
            } else {
                var created: CVPixelBuffer?
                var attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:]]
                if profile.negotiatedFPSLimit != nil { attributes[kCVPixelBufferMetalCompatibilityKey] = true }
                let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                                 attributes as CFDictionary, &created)
                guard status == kCVReturnSuccess, let created else {
                    throw ConfigurationError("无法分配\(profile.label)缩放画面（\(status)）")
                }
                scaledBuffer = created
                scaledBufferSize = (width, height)
                buffer = created
            }
            let source = CIImage(cvPixelBuffer: image)
            let fit = min(CGFloat(width) / source.extent.width, CGFloat(height) / source.extent.height)
            let scale = profile.pxcVariant == .voge250RR ? min(1, fit) : fit
            let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let positioned = scaled.transformed(by: CGAffineTransform(
                translationX: (CGFloat(width) - scaled.extent.width) / 2,
                y: (CGFloat(height) - scaled.extent.height) / 2))
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            compositor.render(positioned.composited(over: CIImage(color: .black)).cropped(to: bounds),
                              to: buffer, bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
            return buffer
        }

        var supportsExperimentalWiFiAudio: Bool { profile.usesEasyConnCore }

        func confirmedGenericAudioChannels() -> [Int: Int] {
            guard profile.negotiatedFPSLimit != nil,
                  let conn = lock.withLock({ cancelled ? nil : connection }) else { return [:] }
            let channels = conn.confirmedWiFiAudioChannels()
            return lock.withLock { !cancelled && connection === conn ? channels : [:] }
        }

        func retireInvalidWiFiAudio() {
            guard onGenericNegotiation != nil,
                  let conn = lock.withLock({ cancelled ? nil : connection }) else { return }
            conn.retireInvalidWiFiAudio()
        }

        func offerWiFiAudio(_ buffer: AVAudioPCMBuffer?, source: UUID, navigation: Bool = false,
                            telephony: Bool = false,
                            isCurrent: @escaping @Sendable () -> Bool) {
            guard isCurrent(), let conn = lock.withLock({ cancelled ? nil : connection }) else { return }
            // The generic protocol lane already rejects these rates. Avoid
            // packing/requantizing a buffer that cannot be offered; never
            // resample to manufacture a compatible format. Named modes keep
            // their previous path and nil remains the explicit stop command.
            if onGenericNegotiation != nil, let buffer {
                let rates = navigation ? [8000, 16000, 24000, 32000, 44100, 48000] : [44100, 48000]
                guard rates.contains(where: { Double($0) == buffer.format.sampleRate }) else { return }
            }
            let pcm = buffer.flatMap(VehiclePCM16.init)
            guard buffer == nil || pcm != nil else { return }
            conn.offerWiFiAudio(pcm?.data, sampleRate: Int(pcm?.sampleRate ?? 0),
                channels: Int(pcm?.channels ?? 0), source: source, navigation: navigation, telephony: telephony, isCurrent: { [weak self, weak conn] in
                    guard let self, let conn, isCurrent() else { return false }
                    return self.lock.withLock { !self.cancelled && self.connection === conn }
                })
        }

        func reportedGenericCarMicrophoneAdmission() -> Bool? {
            guard profile.negotiatedFPSLimit != nil,
                  let conn = lock.withLock({ cancelled ? nil : connection }) else { return nil }
            let reported = conn.reportedCarMicrophoneAdmission
            return lock.withLock { !cancelled && connection === conn ? reported : nil }
        }

        func peerGenericVideoReport() -> ProjectionVideoFormat? {
            guard profile.usesEasyConnCore,
                  let conn = lock.withLock({ cancelled ? nil : connection }) else { return nil }
            let report = conn.peerVideoReport
            return lock.withLock { !cancelled && connection === conn ? report : nil }
        }

        var admitsGenericCarMicrophone: Bool {
            guard profile.negotiatedFPSLimit != nil else { return true }
            guard let conn = lock.withLock({ cancelled ? nil : connection }) else { return false }
            let admitted = conn.carMicrophoneAdmitted
            let current = lock.withLock { !cancelled && connection === conn }
            if current && !admitted { onLog("EasyConn microphone selection: no admitted car input; permitted system input requested; output unchanged") }
            return current && admitted
        }

        func startCarRecording(rate: Int, receive: @escaping (Data) -> Void,
                               unavailable: @escaping () -> Void,
                               isCurrent: @escaping @Sendable () -> Bool) -> (() -> Void)? {
            guard isCurrent(), let conn = lock.withLock({ cancelled ? nil : connection }) else { return nil }
            return conn.startCarRecording(rate: rate, receive: { [weak self, weak conn] pcm in
                guard let self, let conn, isCurrent(),
                      self.lock.withLock({ !self.cancelled && self.connection === conn }) else { return }
                receive(pcm)
            }, unavailable: unavailable)
        }

        private func logCodecFailure(_ stage: String, _ error: Error) {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastCodecFailure > 4 { onLog("\(profile.label)\(stage)恢复：\(error.localizedDescription)") }
            lastCodecFailure = now
        }

        private func publishAutomotiveState(_ state: AutomotiveEasyConnAdapter.ProjectionState) {
            guard (profile.automotiveAdapter != nil || profile.usesEasyConnCore), active, state != lastAutomotiveState,
                  let callback = onAutomotiveState else { return }
            lastAutomotiveState = state
            lock.withLock { negotiatedProjection = state == .negotiated || state == .transmitting }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                callback(state)
            }
        }

        private func reportVideoSubmitted() {
            let size = "\(encodeWidth)×\(encodeHeight) · H.264"
            if onNegotiatedCanvas != nil { report(CWL("画面已提交到发送队列 · {1}", [size])) }
            else { report("正在投屏 · \(size)") }
        }

        private func report(_ message: String) {
            guard active, message != status else { return }
            status = message
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active else { return }
                self.onState(message)
            }
        }

        func close() {
            releaseAutomotiveTouch()
            automotiveSourceSize = nil
            automotiveRelay = nil
            lock.withLock { acceptingFrames = false }
            closeCurrentConnection()
            decoder?.invalidate()
            decoder = nil
            encoder?.invalidate()
            encoder = nil
            scaledBuffer = nil
            scaledBufferSize = (0, 0)
            latest = nil
            genericPxcRelay = nil
            genericPxcRelayReported = false
        }
    }
}

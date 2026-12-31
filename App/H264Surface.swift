import UIKit
import AVFoundation

/// Receives complete Annex-B access units; transport decryption/demux precedes this layer.
final class H264Surface: UIView, UIGestureRecognizerDelegate {
    // Keep the hardware-backed video display layer out of the idle view hierarchy while
    // testing whether eager attachment contributes to the reported system-mirroring freeze.
    // Create it only when the first negotiated video format arrives, and release it again
    // when the session is reset.
    private var display: AVSampleBufferDisplayLayer?
    var pictureInPictureLayer: AVSampleBufferDisplayLayer {
        dispatchPrecondition(condition: .onQueue(.main))
        return ensureDisplayLayerInstalled()
    }
    var hasDisplayLayer: Bool { display != nil }
    /// Non-creating lookup for delayed AVKit notifications after a session reset.
    var existingPictureInPictureLayer: AVSampleBufferDisplayLayer? { display }
    var isReadyForPictureInPicture: Bool {
        guard let display, format != nil, !awaitingKeyframe, !rendererNeedsRecovery,
              window != nil, !isHidden, !bounds.isEmpty else { return false }
        if #available(iOS 17.4, *) { return display.isReadyForDisplay }
        return hasEnqueuedFrame
    }
    lazy var touchOwnershipGestureRecognizer: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(holdTouchOwnership(_:)))
        gesture.minimumPressDuration = 0
        gesture.allowableMovement = 10_000
        gesture.cancelsTouchesInView = false
        gesture.delegate = self
        return gesture
    }()

    // Format evidence, not proof that a frame reached the compositor.
    var reportedVideoRaster: CGSize? {
        guard let format else { return nil }
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        guard dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGSize(width: Int(dimensions.width), height: Int(dimensions.height))
    }

    /// Display geometry after CoreMedia applies the clean aperture and pixel aspect ratio.
    /// Keep this separate from `reportedVideoRaster`, which is used for protocol pixel coordinates.
    var reportedVideoPresentationSize: CGSize? {
        guard let format else { return nil }
        let size = CMVideoFormatDescriptionGetPresentationDimensions(format,
            usePixelAspectRatio: true, useCleanAperture: true)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    private var format: CMVideoFormatDescription?
    private var parameters: VideoParameterSets?
    let outputPictures = OutputPictureTelemetry()
    private var pending: [(CMSampleBuffer, Int, Bool)] = []
    private var pendingBytes = 0
    private var requesting = false
    private var hasEnqueuedFrame = false
    private var awaitingKeyframe = false
    private var suspended = false
    private var lastRecovery = -Double.infinity
    private var checkingDisplaySince: TimeInterval?
    private var rendererNeedsRecovery: Bool {
        guard let display else { return false }
        return display.requiresFlushToResumeDecoding || display.status == .failed
    }
    var onLog: ((String) -> Void)?
    /// Every finger currently on the surface, normalized to the video picture (0…1).
    var onTouches: (([TouchPoint]) -> Void)?
    /// Called whenever the renderer discarded frames and can only resume at a new keyframe.
    var onKeyframeNeeded: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = true
        isMultipleTouchEnabled = true
        addGestureRecognizer(touchOwnershipGestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let display else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.frame = bounds
        CATransaction.commit()
    }

    @discardableResult
    private func ensureDisplayLayerInstalled() -> AVSampleBufferDisplayLayer {
        if let display { return display }
        let display = AVSampleBufferDisplayLayer()
        self.display = display
        display.videoGravity = .resizeAspect
        display.frame = bounds
        layer.insertSublayer(display, at: 0)
        NotificationCenter.default.addObserver(self, selector: #selector(decodeFailed(_:)),
            name: .AVSampleBufferDisplayLayerFailedToDecode, object: display)
        NotificationCenter.default.addObserver(self, selector: #selector(rendererFlushChanged(_:)),
            name: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange, object: display)
        onLog?(CWL("本机 H.264 显示层已按需创建"))
        return display
    }

    private func removeDisplayLayer() {
        guard let display else { return }
        NotificationCenter.default.removeObserver(self, name: .AVSampleBufferDisplayLayerFailedToDecode, object: display)
        NotificationCenter.default.removeObserver(self, name: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange, object: display)
        display.stopRequestingMediaData()
        display.flushAndRemoveImage()
        display.removeFromSuperlayer()
        self.display = nil
        onLog?(CWL("本机 H.264 显示层已释放；等待下一次 CarPlay 视频"))
    }

    /// AVKit can leave its inline PiP indicator attached to the old source.
    /// Replace that source after the controller has detached, then decode a fresh keyframe.
    func replacePictureInPictureLayer() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let previous = display else { return }
        NotificationCenter.default.removeObserver(self, name: .AVSampleBufferDisplayLayerFailedToDecode, object: previous)
        NotificationCenter.default.removeObserver(self, name: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange, object: previous)
        previous.stopRequestingMediaData()
        previous.flushAndRemoveImage()
        previous.removeFromSuperlayer()
        display = nil
        requesting = false
        pending.removeAll()
        outputPictures.reset()
        pendingBytes = 0
        hasEnqueuedFrame = false
        awaitingKeyframe = format != nil
        checkingDisplaySince = nil
        lastRecovery = -.infinity
        _ = ensureDisplayLayerInstalled()
    }

    @objc private func decodeFailed(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let display = self.display,
                  note.object as? AVSampleBufferDisplayLayer === display,
                  !self.suspended, self.format != nil, self.rendererNeedsRecovery,
                  ProcessInfo.processInfo.systemUptime - self.lastRecovery >= 0.5 else { return }
            let error = note.userInfo?[AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey] as? NSError
            self.recover(reason: CWL("本机解码失败{1}", [String(describing: error.map { "（\($0.code)）" } ?? "")]))
        }
    }

    @objc private func rendererFlushChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let display = self.display,
                  note.object as? AVSampleBufferDisplayLayer === display,
                  !self.suspended, self.format != nil, display.requiresFlushToResumeDecoding,
                  ProcessInfo.processInfo.systemUptime - self.lastRecovery >= 0.5 else { return }
            self.recover(reason: CWL("系统要求恢复视频解码"))
        }
    }

    private func recover(reason: String) {
        guard !suspended, let display else { return }
        display.stopRequestingMediaData(); requesting = false
        pending.removeAll(); pendingBytes = 0
        outputPictures.reset()
        display.flush()
        hasEnqueuedFrame = false
        checkingDisplaySince = nil
        lastRecovery = ProcessInfo.processInfo.systemUptime
        if !awaitingKeyframe { onLog?(CWL("视频渲染器将在下一个关键帧恢复：{1}", [String(describing: reason)])) }
        awaitingKeyframe = true
        onKeyframeNeeded?(reason)
    }

    required init?(coder: NSCoder) { fatalError(CWL("不支持从 Storyboard 创建 H264Surface")) }

    @objc private func holdTouchOwnership(_ gesture: UILongPressGestureRecognizer) {
        // The recognizer intentionally does no work. It prevents the parent scroll view
        // from cancelling a CarPlay drag while raw touch callbacks keep their HID semantics.
    }

    /// Frames were skipped while the app was in the background: start again at a fresh keyframe.
    func resumeAfterBackground(skippedFrames: Bool) {
        suspended = false
        guard format != nil, let display else { return }
        if skippedFrames || rendererNeedsRecovery {
            recover(reason: CWL("回到前台"))
        } else if awaitingKeyframe {
            onKeyframeNeeded?(CWL("回到前台等待关键帧"))
        }
        if #available(iOS 17.4, *), !display.isReadyForDisplay {
            checkingDisplaySince = ProcessInfo.processInfo.systemUptime
            onKeyframeNeeded?(CWL("回到前台等待显示"))
        }
    }

    func reset() {
        suspended = false
        checkingDisplaySince = nil; lastRecovery = -.infinity
        releaseAllTouches()
        pending.removeAll(); pendingBytes = 0; awaitingKeyframe = false
        outputPictures.reset()
        requesting = false
        format = nil; parameters = nil; hasEnqueuedFrame = false
        removeDisplayLayer()
    }

    private func makeFormat(_ sets: VideoParameterSets) throws -> CMVideoFormatDescription {
        let units = sets.ordered.map { $0 as NSData }
        let pointers = units.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = units.map(\.length)
        var description: CMVideoFormatDescription?
        let status: OSStatus
        switch sets.codec {
        case .h264:
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: 4, formatDescriptionOut: &description)
        case .h265:
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &description)
        @unknown default:
            throw ProtocolError.malformed("Unsupported video codec")
        }
        guard status == noErr, let description else {
            throw ProtocolError.malformed(CWL("{1} 参数无效（{2}）", [String(describing: sets.codec.displayName), String(describing: status)]))
        }
        return description
    }

    /// True only when this call appended a picture-bearing sample to the existing queue.
    /// This is not compositor/display readiness; parameter-only and recovery exits are false.
    func enqueue(accessUnit: Data, codec: VideoCodec, nalRanges: [Range<Int>]? = nil) throws -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !suspended else { return false }
        let ranges = try AnnexB.unitRanges(in: accessUnit, reusing: nalRanges)
        if parameters?.codec != codec { parameters = VideoParameterSets(codec: codec); format = nil }
        var picture: [Range<Int>] = []
        picture.reserveCapacity(ranges.count)
        var changed = false
        var keyframe = false
        var isPicture = false
        for range in ranges {
            let first = accessUnit[range.lowerBound]
            if codec.parameterSet(firstByte: first) != nil {
                if parameters!.absorb(try AnnexB.unit(range, in: accessUnit)) { changed = true }
            } else {
                picture.append(range)
                if codec.isRandomAccess(firstByte: first) { keyframe = true }
                if DerPlayVideoInteractionPolicy.isPictureNALType(codec.nalType(firstByte: first), isHEVC: codec == .h265) { isPicture = true }
            }
        }
        if changed || format == nil, let sets = parameters, sets.isComplete {
            let newFormat = try makeFormat(sets)
            let displayLayer = ensureDisplayLayerInstalled()
            displayLayer.stopRequestingMediaData(); requesting = false
            pending.removeAll(); pendingBytes = 0
            outputPictures.reset()
            displayLayer.flush(); format = newFormat
            // Flushing discards the decoder's reference pictures. A new format
            // must start at a random-access picture, not a dependent slice.
            hasEnqueuedFrame = false
            checkingDisplaySince = nil
            if !awaitingKeyframe {
                awaitingKeyframe = true
                if !keyframe {
                    onKeyframeNeeded?(CWL("视频格式更新后等待关键帧"))
                }
            }
            onLog?(CWL("本机显示层使用 {1}", [String(describing: codec.displayName)]))
        }
        guard !picture.isEmpty else { return false }
        guard let format else {
            // Parameter sets were lost (e.g. after a reset); only a new IDR carries them again.
            if !awaitingKeyframe { awaitingKeyframe = true; onKeyframeNeeded?(CWL("缺少参数集")) }
            return false
        }
        let displayLayer = ensureDisplayLayerInstalled()
        let now = ProcessInfo.processInfo.systemUptime
        if rendererNeedsRecovery {
            // During lock transitions the decoder may stay unavailable for a short time.
            guard now - lastRecovery >= 0.5 else { return false }
            recover(reason: CWL("显示层需要恢复：{1}", [String(describing: displayLayer.error?.localizedDescription ?? CWL("系统状态变化"))]))
            guard !rendererNeedsRecovery else { return false }
        } else if pending.count >= 30 || pendingBytes > 16 * 1024 * 1024 {
            recover(reason: CWL("显示积压 {1} 帧", [String(describing: pending.count)]))
        } else if #available(iOS 17.4, *) {
            if displayLayer.isReadyForDisplay {
                checkingDisplaySince = nil
            } else if hasEnqueuedFrame {
                let started = checkingDisplaySince ?? now
                checkingDisplaySince = started
                if now - started >= 1.5, now - lastRecovery >= 1.5 {
                    recover(reason: CWL("收到视频帧后显示层仍未就绪"))
                }
            }
        }
        if awaitingKeyframe {
            guard keyframe else { return false }
        }
        let sample: CMSampleBuffer
        let sampleByteCount: Int
        do {
            guard let prepared = try prepareVideoSample(accessUnit: accessUnit, picture: picture, format: format) else { return false }
            (sample, sampleByteCount) = prepared
        } catch {
            // A dropped compressed picture invalidates dependent pictures. Reuse the
            // existing recovery throttle and request a fresh random-access picture;
            // repeated allocation failures must not flood logs or keyframe requests.
            if !awaitingKeyframe || now - lastRecovery >= 0.5 {
                recover(reason: CWL("视频显示失败：{1}", [String(describing: error.localizedDescription)]))
                throw error
            }
            awaitingKeyframe = true
            return false
        }
        awaitingKeyframe = false
        pending.append((sample, sampleByteCount, isPicture)); pendingBytes += sampleByteCount
        // Retain dependent compressed frames until the decoder is ready. Dropping
        // an arbitrary P-frame corrupts every dependent frame up to the next IDR.
        // The caller and renderer callback both run on main. Feed ready samples
        // immediately instead of scheduling a callback for every uncongested frame.
        // Keep the existing FIFO and readiness gate for compressed dependencies.
        if !requesting && displayLayer.isReadyForMoreMediaData {
            drain()
        }
        if !pending.isEmpty && !requesting {
            requesting = true
            let renderer = displayLayer
            renderer.requestMediaDataWhenReady(on: .main) { [weak self, weak renderer] in
                guard let self, let renderer, self.display === renderer else { return }
                self.drain()
            }
        }
        return isPicture
    }

    private func prepareVideoSample(accessUnit: Data, picture: [Range<Int>], format: CMVideoFormatDescription) throws -> (CMSampleBuffer, Int)? {
        // Allocate the final CoreMedia storage first, then write AVCC/HVCC length
        // prefixes and NAL payloads into that storage. No intermediate length-prefixed
        // Data is created and no second full-payload copy is required. The block buffer
        // owns its allocation; the borrowed pointer never escapes this synchronous write.
        let sampleByteCount = try AnnexB.lengthPrefixedSize(of: picture, in: accessUnit)
        guard sampleByteCount > 0 else { return nil }
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: sampleByteCount, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: sampleByteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { throw ProtocolError.malformed(CWL("无法分配视频缓冲区")) }

        // A successful CMBlockBuffer creation alone does not guarantee storage.
        // AssureMemoryNow above prevents GetDataPointer returning -12707.
        var contiguousLength = 0
        var totalLength = 0
        var destination: UnsafeMutablePointer<Int8>?
        status = CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &contiguousLength,
            totalLengthOut: &totalLength, dataPointerOut: &destination)
        guard status == noErr, let destination, contiguousLength >= sampleByteCount,
              totalLength >= sampleByteCount else {
            throw ProtocolError.malformed(CWL("无法访问连续视频缓冲区（{1}）", [String(describing: status)]))
        }
        let destinationBytes = UnsafeMutableRawBufferPointer(
            start: UnsafeMutableRawPointer(destination), count: sampleByteCount)
        let written = try AnnexB.writeLengthPrefixed(picture, in: accessUnit, to: destinationBytes)
        guard written == sampleByteCount else { throw ProtocolError.malformed(CWL("视频缓冲区长度不一致")) }

        var sample: CMSampleBuffer?
        var size = sampleByteCount
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        status = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw ProtocolError.malformed(CWL("无法创建视频帧")) }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return (sample, sampleByteCount)
    }

    func suspendForExternalOutput() {
        suspended = true
        if let display {
            display.stopRequestingMediaData()
            display.flush()
        }
        requesting = false
        pending.removeAll(); pendingBytes = 0
        outputPictures.reset()
        // A flush discards reference pictures even if no subsequent input was skipped.
        hasEnqueuedFrame = false
        checkingDisplaySince = nil
        awaitingKeyframe = format != nil
    }

    private func drain() {
        guard !suspended, let display else { return }
        while display.isReadyForMoreMediaData, !pending.isEmpty {
            let (sample, bytes, isPicture) = pending.removeFirst(); pendingBytes -= bytes
            display.enqueue(sample)
            if isPicture, display.status != .failed, let format = CMSampleBufferGetFormatDescription(sample) {
                let size = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: false, useCleanAperture: true)
                let subtype = CMFormatDescriptionGetMediaSubType(format)
                let codec = subtype == kCMVideoCodecType_HEVC ? "H.265" : subtype == kCMVideoCodecType_H264 ? "H.264" : "—"
                outputPictures.record(.init(codec: codec, width: Int(exactly: size.width), height: Int(exactly: size.height)))
            }
            hasEnqueuedFrame = true
        }
        if pending.isEmpty && requesting {
            display.stopRequestingMediaData(); requesting = false
        }
    }

    // Each UITouch keeps a small id from touchesBegan to touchesEnded, so a finger keeps its HID slot.
    private var fingers: [ObjectIdentifier: (id: Int, touch: UITouch)] = [:]
    private var nextFingerID = 0
    private var startupOperation: DerPlayGeometryAdapter.StartupOperation?
    private var startupTouchBoundary = StartupTouchBoundary()
    private var liveTouchMapping: CarPlayGeometrySession.LiveTouchMapping?

    // Original R518 pane mapping is a gate only: the existing continuous,
    // normalized HID coordinates remain the only output to the phone.
    func setLiveTouchPlan(_ plan: CarPlayGeometrySession.LayerPlan?) {
        let mapping = plan.flatMap { CarPlayGeometrySession.LiveTouchMapping(plan: $0) }
        guard mapping != liveTouchMapping else { return }
        releaseAllTouches()
        liveTouchMapping = mapping
    }

    // Only local presentation is affected; external touch sources retain upstream routing.
    func setStartupOperation(_ operation: DerPlayGeometryAdapter.StartupOperation?) {
        guard startupOperation != operation else { return }
        releaseAllTouches()
        startupOperation = operation
    }

    // R518: the viewport is in the video card's coordinate space, not raster pixels.
    private var previewInteractionViewport: CGRect?
    func setPreviewInteractionViewport(_ rect: CGRect?) {
        guard previewInteractionViewport != rect else { return }
        releaseAllTouches()
        previewInteractionViewport = rect
    }

    private func normalized(_ touch: UITouch) -> CGPoint? {
        if let viewport = previewInteractionViewport {
            guard let parent = superview, viewport.contains(touch.location(in: parent)) else { return nil }
        }
        guard let presentation = reportedVideoPresentationSize else { return nil }
        return FullscreenSafeAreaGeometry.normalizedTouch(touch.location(in: self), videoSize: presentation, in: bounds)
    }

    private func publish() {
        let points = fingers.values.sorted { $0.id < $1.id }.compactMap { finger in
            normalized(finger.touch).map { TouchPoint(id: finger.id, x: $0.x, y: $0.y) }
        }
        guard points.count == fingers.count else { releaseAllTouches(); return }
        if let operation = startupOperation {
            guard operation.matches(raster: reportedVideoRaster, presentation: reportedVideoPresentationSize) else {
                releaseAllTouches(); return
            }
            let rect = operation.operation
            onTouches?(startupTouchBoundary.filter(points, width: operation.width, height: operation.height,
                x: rect.x, y: rect.y, areaWidth: rect.width, areaHeight: rect.height))
        } else { onTouches?(points) }
    }

    /// Releases every finger, e.g. when the view leaves the screen mid-gesture.
    func releaseAllTouches() {
        startupTouchBoundary = StartupTouchBoundary()
        guard !fingers.isEmpty else { return }
        fingers.removeAll(); onTouches?([])
    }

    private func acceptsNewTouch(_ touch: UITouch) -> Bool {
        if let viewport = previewInteractionViewport {
            guard let parent = superview, viewport.contains(touch.location(in: parent)) else { return false }
        }
        guard DerPlayVideoInteractionPolicy.acceptsNewTouch(touch.location(in: self),
            presentation: reportedVideoPresentationSize, bounds: bounds) else { return false }
        if let mapping = liveTouchMapping {
            guard let presentation = reportedVideoPresentationSize,
                  let pixel = mapping.pixel(point: touch.location(in: self), videoSize: presentation, bounds: bounds, clamp: false),
                  case let .target(content, _, _) = mapping.plan.hit(x: pixel.0, y: pixel.1), content == .carPlayMain else { return false }
        }
        if let operation = startupOperation {
            guard operation.matches(raster: reportedVideoRaster, presentation: reportedVideoPresentationSize),
                  let point = normalized(touch) else { return false }
            return operation.accepts(point)
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A black-bar touch should not take ownership from the parent scroll view.
        gestureRecognizer !== touchOwnershipGestureRecognizer || acceptsNewTouch(touch)
    }

    private func allocateFingerID() -> Int? {
        guard fingers.count < 256 else { return nil }
        while fingers.values.contains(where: { $0.id == nextFingerID }) {
            nextFingerID = (nextFingerID + 1) & 0xff
        }
        let id = nextFingerID
        nextFingerID = (nextFingerID + 1) & 0xff
        return id
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        var changed = false
        for touch in touches where acceptsNewTouch(touch) {
            let key = ObjectIdentifier(touch)
            guard fingers[key] == nil else { continue }
            // IDs must remain unique among held contacts, including after wraparound.
            guard let id = allocateFingerID() else { continue }
            fingers[key] = (id, touch)
            changed = true
        }
        if changed { publish() }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touches.contains(where: { fingers[ObjectIdentifier($0)] != nil }) { publish() }
    }
    private func finishTouches(_ touches: Set<UITouch>) {
        var changed = false
        for touch in touches {
            if fingers.removeValue(forKey: ObjectIdentifier(touch)) != nil { changed = true }
        }
        if changed { publish() }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finishTouches(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finishTouches(touches) }
}

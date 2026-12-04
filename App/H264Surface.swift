import UIKit
import AVFoundation

// Main-queue-owned FIFO. Release consumed references immediately, without
// shifting the remaining compressed samples on each submission.
private struct H264PendingFIFO<Element> {
    private var slots: [Element?] = Array(repeating: nil, count: 32)
    private var head = 0
    private(set) var count = 0
    var isEmpty: Bool { count == 0 }

    mutating func append(_ element: Element) {
        if count == slots.count {
            var expanded: [Element?] = Array(repeating: nil, count: slots.count * 2)
            for i in 0..<count { expanded[i] = slots[(head + i) % slots.count] }
            slots = expanded
            head = 0
        }
        slots[(head + count) % slots.count] = element
        count += 1
    }

    mutating func removeFirst() -> Element {
        precondition(count > 0)
        let element = slots[head]!
        slots[head] = nil
        head = (head + 1) % slots.count
        count -= 1
        if count == 0 { head = 0 }
        return element
    }

    mutating func removeAll() {
        for i in 0..<count { slots[(head + i) % slots.count] = nil }
        head = 0
        count = 0
    }
}

// Submission telemetry is deliberately independent of UIKit's compositor. It
// cannot claim that an enqueued sample was visible during a native Zoom.
private struct H264HandoffTelemetry {
    private var lastSubmittedAt: TimeInterval?
    private var pendingMove: (id: UInt64, moved: TimeInterval, previous: TimeInterval)?
    private var sequence: UInt64 = 0

    mutating func recordMove(at now: TimeInterval) -> UInt64? {
        guard let previous = lastSubmittedAt else { return nil }
        sequence &+= 1
        pendingMove = (sequence, now, previous)
        return sequence
    }

    mutating func recordSubmission(at now: TimeInterval) -> (id: UInt64, gapMS: Int, afterMoveMS: Int)? {
        lastSubmittedAt = now
        guard let move = pendingMove else { return nil }
        pendingMove = nil
        return (move.id, Int(max(0, now - move.previous) * 1000), Int(max(0, now - move.moved) * 1000))
    }

    mutating func reset() {
        lastSubmittedAt = nil
        pendingMove = nil
        // Preserve the sequence so deferred logs remain distinguishable.
    }
}

/// Receives complete Annex-B access units; transport decryption/demux precedes this layer.
final class H264Surface: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    private var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    // Use the layer's own renderer; never create a second decoder or display layer.
    private var submissionRenderer: AVQueuedSampleBufferRendering {
        if #available(iOS 17.0, *) { return display.sampleBufferRenderer }
        return display
    }
    var pictureInPictureLayer: AVSampleBufferDisplayLayer { display }
    var isReadyForPictureInPicture: Bool {
        guard format != nil, !awaitingKeyframe, !rendererNeedsRecovery, window != nil, !isHidden, !bounds.isEmpty else { return false }
        if #available(iOS 17.4, *) { return display.isReadyForDisplay }
        return hasEnqueuedFrame
    }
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
    private var pending = H264PendingFIFO<(CMSampleBuffer, Int)>()
    private var pendingBytes = 0
    private var requesting = false
    private var hasEnqueuedFrame = false
    // Handoff telemetry observes decoder submission, not UIKit compositor output.
    private var handoffTelemetry = H264HandoffTelemetry()
    private var awaitingKeyframe = false
    private var suspended = false
    private var lastRecovery = -Double.infinity
    private var checkingDisplaySince: TimeInterval?
    private var rendererNeedsRecovery: Bool { display.requiresFlushToResumeDecoding || display.status == .failed }
    var onLog: ((String) -> Void)?
    /// Every finger currently on the surface, normalized to the video picture (0…1).
    var onTouches: (([TouchPoint]) -> Void)?
    /// Called whenever the renderer discarded frames and can only resume at a new keyframe.
    var onKeyframeNeeded: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        display.videoGravity = .resizeAspect
        isUserInteractionEnabled = true
        isMultipleTouchEnabled = true
        NotificationCenter.default.addObserver(self, selector: #selector(decodeFailed(_:)),
            name: .AVSampleBufferDisplayLayerFailedToDecode, object: display)
        NotificationCenter.default.addObserver(self, selector: #selector(rendererFlushChanged),
            name: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange, object: display)
    }

    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        // A new mount must report its first touch even if the result matches the old mount.
        lastTouchBeginReport = nil
        // Ignore initial attachment, removal and stopped sessions. No timers,
        // screenshots, extra decoding or renderer changes are needed.
        guard superview != nil, !suspended,
              let id = handoffTelemetry.recordMove(at: ProcessInfo.processInfo.systemUptime) else { return }
        let queued = pending.count
        DispatchQueue.main.async { [weak self] in
            self?.onLog?("R310 handoff \(id) attached: pending=\(queued) (submission telemetry)")
        }
    }

    @objc private func decodeFailed(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.suspended, self.format != nil, self.rendererNeedsRecovery,
                  ProcessInfo.processInfo.systemUptime - self.lastRecovery >= 0.5 else { return }
            let error = note.userInfo?[AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey] as? NSError
            self.recover(reason: CWL("本机解码失败{1}", [String(describing: error.map { "（\($0.code)）" } ?? "")]))
        }
    }

    @objc private func rendererFlushChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.suspended, self.format != nil, self.display.requiresFlushToResumeDecoding,
                  ProcessInfo.processInfo.systemUptime - self.lastRecovery >= 0.5 else { return }
            self.recover(reason: CWL("系统要求恢复视频解码"))
        }
    }

    private func recover(reason: String) {
        guard !suspended else { return }
        releaseAllTouches()
        submissionRenderer.stopRequestingMediaData(); requesting = false
        pending.removeAll(); pendingBytes = 0
        display.flush()
        hasEnqueuedFrame = false
        checkingDisplaySince = nil
        lastRecovery = ProcessInfo.processInfo.systemUptime
        if !awaitingKeyframe { onLog?(CWL("视频渲染器将在下一个关键帧恢复：{1}", [String(describing: reason)])) }
        awaitingKeyframe = true
        onKeyframeNeeded?(reason)
    }

    required init?(coder: NSCoder) { fatalError(CWL("不支持从 Storyboard 创建 H264Surface")) }

    /// Frames were skipped while the app was in the background: start again at a fresh keyframe.
    func resumeAfterBackground(skippedFrames: Bool) {
        suspended = false
        guard format != nil else { return }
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
        handoffTelemetry.reset()
        lastTouchBeginReport = nil
        releaseAllTouches()
        submissionRenderer.stopRequestingMediaData(); requesting = false
        pending.removeAll(); pendingBytes = 0; awaitingKeyframe = false
        display.flushAndRemoveImage(); format = nil; parameters = nil; hasEnqueuedFrame = false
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
        }
        guard status == noErr, let description else {
            throw ProtocolError.malformed(CWL("{1} 参数无效（{2}）", [String(describing: sets.codec.displayName), String(describing: status)]))
        }
        return description
    }

    // Keep validation identical to AnnexB.lengthPrefixed, with overflow protection.
    private static func prefixedByteCount(_ units: [Data]) throws -> Int {
        var total = 0
        for unit in units {
            guard !unit.isEmpty, unit.count <= 8 * 1024 * 1024 else { throw ProtocolError.malformed("NAL unit size") }
            let (next, overflow) = total.addingReportingOverflow(4 + unit.count)
            guard !overflow else { throw ProtocolError.malformed("NAL unit size") }
            total = next
        }
        return total
    }

    private static func writePrefixedUnits(_ units: [Data], write: (UnsafeRawBufferPointer, Int) throws -> Void) throws {
        var offset = 0
        for unit in units {
            var length = UInt32(unit.count).bigEndian
            try withUnsafeBytes(of: &length) { try write($0, offset) }
            offset += 4
            try unit.withUnsafeBytes { try write($0, offset) }
            offset += unit.count
        }
    }

    func enqueue(accessUnit: Result<[Data], Error>, codec: VideoCodec) throws {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !suspended else { return }
        let units = try accessUnit.get()
        if parameters?.codec != codec { releaseAllTouches(); parameters = VideoParameterSets(codec: codec); format = nil }
        var picture: [Data] = []
        var changed = false
        for unit in units {
            if codec.parameterSet(unit) != nil { if parameters!.absorb(unit) { changed = true } }
            else { picture.append(unit) }
        }
        if changed || format == nil, let sets = parameters, sets.isComplete {
            let newFormat = try makeFormat(sets)
            submissionRenderer.stopRequestingMediaData(); requesting = false
            pending.removeAll(); pendingBytes = 0
            releaseAllTouches()
            display.flush(); format = newFormat; hasEnqueuedFrame = false
            onLog?(CWL("本机显示层使用 {1}", [String(describing: codec.displayName)]))
        }
        guard !picture.isEmpty else { return }
        guard let format else {
            // Parameter sets were lost (e.g. after a reset); only a new IDR carries them again.
            if !awaitingKeyframe { awaitingKeyframe = true; onKeyframeNeeded?(CWL("缺少参数集")) }
            return
        }
        let keyframe = picture.contains { codec.isRandomAccess($0) }
        let now = ProcessInfo.processInfo.systemUptime
        if rendererNeedsRecovery {
            // During lock transitions the decoder may stay unavailable for a short time.
            guard now - lastRecovery >= 0.5 else { return }
            recover(reason: CWL("显示层需要恢复：{1}", [String(describing: display.error?.localizedDescription ?? CWL("系统状态变化"))]))
            guard !rendererNeedsRecovery else { return }
        } else if pending.count >= 30 || pendingBytes > 16 * 1024 * 1024 {
            recover(reason: CWL("显示积压 {1} 帧", [String(describing: pending.count)]))
        } else if #available(iOS 17.4, *) {
            if display.isReadyForDisplay {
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
            guard keyframe else { return }
            awaitingKeyframe = false
        }
        // Allocate the final CoreMedia buffer once, then write NAL headers and
        // payloads directly. No full access-unit Data staging allocation.
        let byteCount = try Self.prefixedByteCount(picture)
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: byteCount, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { throw ProtocolError.malformed(CWL("无法分配视频缓冲区")) }
        try Self.writePrefixedUnits(picture) { bytes, offset in
            let status = CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block,
                offsetIntoDestination: offset, dataLength: bytes.count)
            guard status == noErr else { throw ProtocolError.malformed(CWL("无法写入视频缓冲区")) }
        }
        var sample: CMSampleBuffer?
        var size = byteCount
        var timing = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        status = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw ProtocolError.malformed(CWL("无法创建视频帧")) }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        pending.append((sample, byteCount)); pendingBytes += byteCount
        // Retain dependent compressed frames until the decoder is ready. Dropping
        // an arbitrary P-frame corrupts every dependent frame up to the next IDR.
        if !requesting {
            requesting = true
            submissionRenderer.requestMediaDataWhenReady(on: .main) { [weak self] in self?.drain() }
        }
    }

    func suspendForExternalOutput() {
        suspended = true
        releaseAllTouches()
        hasEnqueuedFrame = false
        handoffTelemetry.reset()
        lastTouchBeginReport = nil
        submissionRenderer.stopRequestingMediaData(); requesting = false
        pending.removeAll(); pendingBytes = 0
        display.flush()
    }

    private func drain() {
        guard !suspended else { return }
        while submissionRenderer.isReadyForMoreMediaData, !pending.isEmpty {
            let (sample, bytes) = pending.removeFirst(); pendingBytes -= bytes
            submissionRenderer.enqueue(sample)
            hasEnqueuedFrame = true
            if let result = handoffTelemetry.recordSubmission(at: ProcessInfo.processInfo.systemUptime) {
                let queued = pending.count
                // Defer log UI work out of the decoder submission loop.
                DispatchQueue.main.async { [weak self] in
                    self?.onLog?("R310 handoff \(result.id) sample submitted: gap_ms=\(result.gapMS) after_move_ms=\(result.afterMoveMS) pending=\(queued) (not display evidence)")
                }
            }
        }
        if pending.isEmpty {
            submissionRenderer.stopRequestingMediaData(); requesting = false
        }
    }

    // Each UITouch keeps a small id from touchesBegan to touchesEnded, so a finger keeps its HID slot.
    private var fingers: [ObjectIdentifier: (id: Int, touch: UITouch)] = [:]
    private var nextFingerID = 0
    private var liveTouchMapping: CarPlayGeometrySession.LiveTouchMapping?
    private var liveRouter = CarPlayGeometrySession.TouchRouter()
    // A captured finger belongs to one native window geometry and one decoded
    // presentation. Bounds alone miss same-size moves and aperture changes.
    private struct TouchCaptureGeometry: Equatable {
        let window: ObjectIdentifier
        let origin: CGPoint
        let right: CGPoint
        let bottom: CGPoint
        let bounds: CGRect
        let presentation: CGSize
    }
    private var touchCaptureGeometry: TouchCaptureGeometry?
    private func currentTouchCaptureGeometry() -> TouchCaptureGeometry? {
        guard let window, let presentation = reportedVideoPresentationSize else { return nil }
        let origin = convert(CGPoint(x: bounds.minX, y: bounds.minY), to: window)
        let right = convert(CGPoint(x: bounds.maxX, y: bounds.minY), to: window)
        let bottom = convert(CGPoint(x: bounds.minX, y: bounds.maxY), to: window)
        guard [origin.x, origin.y, right.x, right.y, bottom.x, bottom.y].allSatisfy(\.isFinite) else { return nil }
        return TouchCaptureGeometry(window: ObjectIdentifier(window), origin: origin,
            right: right, bottom: bottom, bounds: bounds, presentation: presentation)
    }
    private var touchCaptureGeometryChanged: Bool {
        guard !fingers.isEmpty else { return false }
        guard let captured = touchCaptureGeometry else { return true }
        return captured != currentTouchCaptureGeometry()
    }
    private var previewClip = false
    // The root sibling is clipped by the scroll viewport. UIKit checks the
    // mask only for the first hit; ongoing touches must honor the same clip.
    // The rectangle is in the video card's coordinate space, not raster pixels.
    private var previewInteractionViewport: CGRect?
    func setPreviewInteractionViewport(_ rect: CGRect?) {
        guard previewInteractionViewport != rect else { return }
        releaseAllTouches()
        previewInteractionViewport = rect
    }
    func setPreviewClip(_ enabled: Bool) {
        guard previewClip != enabled else { return }
        releaseAllTouches()
        previewClip = enabled
    }
    private var lastTouchBeginReport: String?

    // Same-parent fullscreen changes do not trigger didMoveToSuperview.
    // Reset only evidence; callers own release, presentation and input gates.
    func resetTouchPresentationEvidence() { lastTouchBeginReport = nil }

    func setLiveTouchPlan(_ plan: CarPlayGeometrySession.LayerPlan?) {
        let mapping = plan.flatMap { CarPlayGeometrySession.LiveTouchMapping(plan: $0) }
        guard mapping != liveTouchMapping else { return }
        releaseAllTouches()
        liveTouchMapping = mapping
        _ = liveRouter.replacePlan(mapping?.plan)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if touchCaptureGeometryChanged { releaseAllTouches() }
    }

    private func availableLiveFingerID() -> Int? {
        let used = Set(fingers.values.map(\.id))
        for _ in 0..<256 {
            let id = nextFingerID
            nextFingerID = (nextFingerID + 1) & 0xff
            if !used.contains(id) { return id }
        }
        return nil
    }

    private func normalized(_ touch: UITouch) -> CGPoint? {
        guard !suspended, !awaitingKeyframe, hasEnqueuedFrame,
              let presentationSize = reportedVideoPresentationSize else { return nil }
        // A drag leaving the visible crop must release, not activate hidden pixels.
        if previewClip {
            guard let parent = superview, parent.bounds.contains(touch.location(in: parent)) else { return nil }
        }
        if let viewport = previewInteractionViewport {
            guard let parent = superview, viewport.contains(touch.location(in: parent)) else { return nil }
        }
        let point = touch.location(in: self)
        return FullscreenSafeAreaGeometry.normalizedTouch(point, videoSize: presentationSize, in: bounds)
    }

    private func publish() {
        if touchCaptureGeometryChanged { releaseAllTouches(); return }
        let points = fingers.values.sorted { $0.id < $1.id }.compactMap { finger in
            normalized(finger.touch).map { TouchPoint(id: finger.id, x: $0.x, y: $0.y) }
        }
        // An invalid coordinate must not disappear and later re-enter as a fresh HID press.
        guard points.count == fingers.count else { releaseAllTouches(); return }
        if fingers.isEmpty { touchCaptureGeometry = nil }
        onTouches?(points)
    }

    /// Releases every finger, e.g. when the view leaves the screen mid-gesture.
    func releaseAllTouches() {
        _ = liveRouter.cancelAll()
        touchCaptureGeometry = nil
        guard !fingers.isEmpty else { return }
        fingers.removeAll(); onTouches?([])
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touchCaptureGeometryChanged { releaseAllTouches() }
        let capture = currentTouchCaptureGeometry()
        var accepted = false
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard let capture, fingers[key] == nil, normalized(touch) != nil, let id = availableLiveFingerID() else { continue }
            if let mapping = liveTouchMapping {
                guard let presentationSize = reportedVideoPresentationSize,
                      let pixel = mapping.pixel(point: touch.location(in: self), videoSize: presentationSize, bounds: bounds, clamp: false) else { continue }
                guard let routed = liveRouter.begin(id: id, x: pixel.0, y: pixel.1),
                      routed.content == .carPlayMain else { _ = liveRouter.cancel(id: id); continue }
                fingers[key] = (id, touch)
            } else {
                fingers[key] = (id, touch)
            }
            touchCaptureGeometry = capture
            accepted = true
        }
        let report = "R389 surface touch begin accepted=\(accepted) suspended=\(suspended) awaitingKeyframe=\(awaitingKeyframe) submitted=\(hasEnqueuedFrame) presentation=\(reportedVideoPresentationSize != nil) liveMapping=\(liveTouchMapping != nil)"
        if report != lastTouchBeginReport {
            lastTouchBeginReport = report
            onLog?(report)
        }
        if accepted { publish() }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touchCaptureGeometryChanged { releaseAllTouches(); return }
        guard touches.contains(where: { fingers[ObjectIdentifier($0)] != nil }) else { return }
        if let mapping = liveTouchMapping {
            for touch in touches {
                guard let finger = fingers[ObjectIdentifier(touch)],
                      let presentationSize = reportedVideoPresentationSize,
                      let pixel = mapping.pixel(point: touch.location(in: self), videoSize: presentationSize, bounds: bounds, clamp: true) else { continue }
                _ = liveRouter.move(id: finger.id, x: pixel.0, y: pixel.1)
            }
        }
        // Preserve continuous aspect-fit HID coordinates, not quantized pane pixels.
        publish()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Release before removing the final finger, otherwise the empty HID report can be lost.
        if touchCaptureGeometryChanged { releaseAllTouches(); return }
        var removed = false
        for touch in touches {
            guard let finger = fingers.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            removed = true
            if let mapping = liveTouchMapping,
               let presentationSize = reportedVideoPresentationSize,
               let pixel = mapping.pixel(point: touch.location(in: self), videoSize: presentationSize, bounds: bounds, clamp: true) {
                _ = liveRouter.end(id: finger.id, x: pixel.0, y: pixel.1)
            } else { _ = liveRouter.cancel(id: finger.id) }
        }
        if removed { publish() }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Release before removing the final finger, otherwise the empty HID report can be lost.
        if touchCaptureGeometryChanged { releaseAllTouches(); return }
        var removed = false
        for touch in touches {
            if let finger = fingers.removeValue(forKey: ObjectIdentifier(touch)) {
                removed = true
                _ = liveRouter.cancel(id: finger.id)
            }
        }
        if removed { publish() }
    }
}

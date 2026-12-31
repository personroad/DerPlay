import Foundation

/// Rolling sender-side telemetry. No frame bytes, identifiers or media timestamps are retained.
final class ProjectionVideoDiagnostics: @unchecked Sendable {
    enum Stage: String, CaseIterable {
        case adaptation = "adapt"
        case decode, scale, encode, queue, pictureAge, write
    }

    enum Drop: String, CaseIterable {
        case unsupportedCodec, invalidInput, inputBacklog, waitingForKeyframe
        case codecFailure, waitingForReceiver, retiredFrame, writeBacklog, writeRejected, writeFailed
    }

    private struct Window {
        var framesIn = 0
        var bytesIn = 0
        var writes = 0
        var bytesOut = 0
        var writesOver50ms = 0
        var missedPulls = 0
        var pullDepth = 0
        var handledPulls = 0
        var pullsWithQueuedFrame = 0
        var pullGap: TimeInterval?
        var afterWriteGap: TimeInterval?
        var browserRTT: TimeInterval?
        var browserBufferedBytes: Int?
        var ingressGap: TimeInterval = 0
        var queueDepth = 0
        var pendingBytes = 0
        var peaks: [Stage: TimeInterval] = [:]
        var drops: [Drop: Int] = [:]
        var hasEvents: Bool {
            framesIn > 0 || writes > 0 || missedPulls > 0 || handledPulls > 0 || browserRTT != nil ||
            browserBufferedBytes != nil || !drops.isEmpty || !peaks.isEmpty
        }
    }

    private let lock = NSLock()
    private var window = Window()
    private var windowStart: TimeInterval?
    private var lastIngress: TimeInterval?
    private var lastHandledPull: TimeInterval?
    private var lastCompletedGenericWrite: TimeInterval?

    func ingress(bytes: Int, at now: TimeInterval) {
        lock.withLock {
            if windowStart == nil { windowStart = now }
            if let lastIngress, now >= lastIngress {
                window.ingressGap = max(window.ingressGap, now - lastIngress)
            }
            lastIngress = now
            window.framesIn += 1
            window.bytesIn += bytes
        }
    }

    func record(_ stage: Stage, seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        lock.withLock { window.peaks[stage] = max(window.peaks[stage] ?? 0, seconds) }
    }

    func backlog(frames: Int = 0, bytes: Int = 0) {
        lock.withLock {
            window.queueDepth = max(window.queueDepth, frames)
            window.pendingBytes = max(window.pendingBytes, bytes)
        }
    }

    func drop(_ reason: Drop, count: Int = 1) {
        guard count > 0 else { return }
        lock.withLock { window.drops[reason, default: 0] += count }
    }

    func written(bytes: Int, seconds: TimeInterval, genericCompletionAt: TimeInterval? = nil) {
        lock.withLock {
            if let genericCompletionAt { lastCompletedGenericWrite = genericCompletionAt }
            window.writes += 1
            window.bytesOut += bytes
            if seconds >= 0.05 { window.writesOver50ms += 1 }
            window.peaks[.write] = max(window.peaks[.write] ?? 0, seconds)
        }
    }

    func pullBacklog(_ pending: Int, now: TimeInterval, genericQueuedFrames: Int? = nil) {
        lock.withLock {
            if windowStart == nil { windowStart = now }
            window.pullDepth = max(window.pullDepth, pending)
            if let genericQueuedFrames {
                window.handledPulls += 1
                if genericQueuedFrames > 0 { window.pullsWithQueuedFrame += 1 }
                if let lastHandledPull, now >= lastHandledPull {
                    window.pullGap = max(window.pullGap ?? 0, now - lastHandledPull)
                }
                lastHandledPull = now
                // Session-wide observation, not a per-socket network RTT or peer ACK.
                if let completed = lastCompletedGenericWrite, now >= completed {
                    window.afterWriteGap = max(window.afterWriteGap ?? 0, now - completed)
                    lastCompletedGenericWrite = nil
                }
            }
        }
    }

    func recordMissedPulls(_ count: Int) {
        guard count > 0 else { return }
        lock.withLock { window.missedPulls += count }
    }

    func browserNetwork(rttMicroseconds: Double?, bufferedBytes: Int?, now: TimeInterval) {
        lock.withLock {
            if windowStart == nil { windowStart = now }
            if let rttMicroseconds, (0...15_000_000).contains(rttMicroseconds) {
                window.browserRTT = max(window.browserRTT ?? 0, rttMicroseconds / 1_000_000)
            }
            if let bufferedBytes, (0...16_777_216).contains(bufferedBytes) {
                window.browserBufferedBytes = max(window.browserBufferedBytes ?? 0, bufferedBytes)
            }
        }
    }

    func reset() {
        lock.withLock {
            window = Window()
            windowStart = nil
            lastIngress = nil
            lastHandledPull = nil
            lastCompletedGenericWrite = nil
        }
    }

    func report(mode: String, format: @autoclosure () -> String, now: TimeInterval) -> String? {
        let snapshot = lock.withLock { () -> (Window, TimeInterval)? in
            guard let start = windowStart else { return nil }
            let elapsed = now - start
            guard elapsed >= 5, window.hasEvents else { return nil }
            let completed = window
            window = Window()
            windowStart = now
            return (completed, elapsed)
        }
        guard let (sample, elapsed) = snapshot else { return nil }
        let rates = String(format: "window=%.1fs inFPS=%.1f inMbps=%.2f ingressGapMaxMs=%.1f",
                           elapsed, Double(sample.framesIn) / elapsed,
                           Double(sample.bytesIn) * 8 / elapsed / 1_000_000, sample.ingressGap * 1_000)
        let writes: String
        if sample.writes > 0 {
            writes = String(format: " localWrites=%d outFPS=%.1f outMbps=%.2f writesOver50ms=%d",
                            sample.writes, Double(sample.writes) / elapsed,
                            Double(sample.bytesOut) * 8 / elapsed / 1_000_000, sample.writesOver50ms)
        } else {
            writes = ""
        }
        let stages = Stage.allCases.compactMap { stage -> String? in
            guard let peak = sample.peaks[stage] else { return nil }
            return String(format: "%@MaxMs=%.1f", stage.rawValue, peak * 1_000)
        }.joined(separator: " ")
        let drops = Drop.allCases.compactMap { reason -> String? in
            guard let count = sample.drops[reason] else { return nil }
            return "\(reason.rawValue):\(count)"
        }.joined(separator: ",")
        let rtt = sample.browserRTT.map { String(format: " browserRTTMaxMs=%.1f", $0 * 1_000) } ?? ""
        let buffered = sample.browserBufferedBytes.map { " browserTxBufferedPeak=\($0)" } ?? ""
        let pulls = sample.pullDepth > 0 || sample.missedPulls > 0
            ? " pendingPullsPeak=\(sample.pullDepth) missedPulls=\(sample.missedPulls)" : ""
        let genericPulls = sample.handledPulls > 0
            ? " handled114=\(sample.handledPulls) queuedAt114=\(sample.pullsWithQueuedFrame)" +
                (sample.pullGap.map { String(format: " handled114GapMaxMs=%.1f", $0 * 1_000) } ?? "") +
                (sample.afterWriteGap.map { String(format: " writeToNext114MaxMs=%.1f", $0 * 1_000) } ?? "") : ""
        return "DerPlay video \(mode) \(format()) \(rates)\(writes) queuePeak=\(sample.queueDepth) pendingBytesPeak=\(sample.pendingBytes)\(rtt)\(buffered)\(pulls)\(genericPulls) \(stages) drops=\(drops.isEmpty ? "0" : drops)"
    }
}

/// Monotonic capture at the first observed input callback. Optional transport
/// queue duration is measured before the vehicle adapter maps its coordinates.
struct ProjectionTouchCapture {
    let receivedAt: UInt64
    let transportQueue: UInt64?
    let isSynthetic: Bool

    init(receivedAt: UInt64 = DispatchTime.now().uptimeNanoseconds, transportQueue: UInt64? = nil,
         isSynthetic: Bool = false) {
        self.receivedAt = receivedAt
        self.transportQueue = transportQueue
        self.isSynthetic = isSynthetic
    }
}

/// Host input windows, owned exclusively by the receiver queue. Viewer IDs,
/// touch IDs, and coordinates are excluded from diagnostics.
struct ProjectionTouchDiagnostics {
    enum Source: String, CaseIterable {
        case local, browser, carlife
        case easyConn = "easyconn-pxc"
        case automotiveEasyConn = "automotive-easyconn"
    }

    struct Sample {
        let source: Source
        let capture: ProjectionTouchCapture
        let callbackAt: UInt64
        var enqueuedAt: UInt64
        var coalesced = 0

        init(source: Source, capture: ProjectionTouchCapture, callbackAt: UInt64, enqueuedAt: UInt64) {
            self.source = source
            self.capture = capture
            self.callbackAt = callbackAt
            self.enqueuedAt = enqueuedAt
        }
    }

    /// Fixed-cost latency distribution. Buckets are upper bounds in nanoseconds;
    /// the final bucket captures values above 16 ms. No per-event allocation.
    private struct LatencyHistogram {
        private static let upperBounds: [UInt64] = [
            250_000, 500_000, 1_000_000, 2_000_000,
            4_000_000, 8_000_000, 16_000_000
        ]
        private(set) var buckets = Array(repeating: UInt64(0), count: 8)
        private(set) var samples: UInt64 = 0

        mutating func record(_ nanoseconds: UInt64) {
            let index = Self.upperBounds.firstIndex(where: { nanoseconds <= $0 }) ?? 7
            if buckets[index] < UInt64.max { buckets[index] += 1 }
            if samples < UInt64.max { samples += 1 }
        }

        func percentile(_ fraction: Double) -> String? {
            guard samples > 0 else { return nil }
            let bounded = min(1, max(0, fraction))
            let roundedRank = (Double(samples) * bounded).rounded(.up)
            let rank = roundedRank >= Double(UInt64.max) ? UInt64.max : max(1, UInt64(roundedRank))
            var cumulative: UInt64 = 0
            for index in buckets.indices {
                let (next, overflow) = cumulative.addingReportingOverflow(buckets[index])
                cumulative = overflow ? UInt64.max : next
                if cumulative >= rank {
                    if index < Self.upperBounds.count {
                        return String(format: "%.2f", Double(Self.upperBounds[index]) / 1_000_000)
                    }
                    return ">16.00"
                }
            }
            return ">16.00"
        }
    }

    private struct Window {
        var snapshots = 0
        var syntheticReleases = 0
        var coalesced = 0
        var hidCalls = 0
        var noEventChannel = 0
        var noReport = 0
        var mapSuppressed = 0
        var transportQueueMax: UInt64?
        var hostQueueMax: UInt64 = 0
        var hostQueueTotal: UInt64 = 0
        var hostQueueSamples: UInt64 = 0
        var hostQueueLatency = LatencyHistogram()
        var callbackToEnqueueMax: UInt64 = 0
        var callbackToEnqueueLatency = LatencyHistogram()
        var callbackMax: UInt64 = 0
        var callbackLatency = LatencyHistogram()
        var hostToHIDMax: UInt64?
        var hostToHIDLatency = LatencyHistogram()
    }

    private var windows: [Source: Window] = [:]
    private(set) var scheduled = false

    mutating func record(_ sample: Sample, dequeuedAt: UInt64, completedAt: UInt64,
                         hidCalls: Int, hasEventChannel: Bool, mapSuppressed: Bool = false) {
        // Mutate the dictionary value in place. Copying Window out before recording
        // shares its histogram arrays and forces copy-on-write on each sample.
        Self.record(sample, dequeuedAt: dequeuedAt, completedAt: completedAt,
                    hidCalls: hidCalls, hasEventChannel: hasEventChannel,
                    mapSuppressed: mapSuppressed, window: &windows[sample.source, default: Window()])
    }

    private static func record(_ sample: Sample, dequeuedAt: UInt64, completedAt: UInt64,
                               hidCalls: Int, hasEventChannel: Bool, mapSuppressed: Bool,
                               window: inout Window) {
        if sample.capture.isSynthetic { window.syntheticReleases += 1 }
        else { window.snapshots += sample.coalesced + 1 }
        window.coalesced += sample.coalesced
        window.hidCalls += hidCalls
        if !hasEventChannel { window.noEventChannel += 1 }
        if mapSuppressed { window.mapSuppressed += 1 }
        else if hidCalls == 0 { window.noReport += 1 }
        if let upstream = sample.capture.transportQueue {
            window.transportQueueMax = max(window.transportQueueMax ?? 0, upstream)
        }
        let callbackToEnqueue = sample.enqueuedAt >= sample.callbackAt ? sample.enqueuedAt - sample.callbackAt : 0
        window.callbackToEnqueueMax = max(window.callbackToEnqueueMax, callbackToEnqueue)
        window.callbackToEnqueueLatency.record(callbackToEnqueue)
        let hostQueueWait = dequeuedAt >= sample.enqueuedAt ? dequeuedAt - sample.enqueuedAt : 0
        window.hostQueueMax = max(window.hostQueueMax, hostQueueWait)
        window.hostQueueLatency.record(hostQueueWait)
        let (queueTotal, queueOverflow) = window.hostQueueTotal.addingReportingOverflow(hostQueueWait)
        window.hostQueueTotal = queueOverflow ? UInt64.max : queueTotal
        window.hostQueueSamples = window.hostQueueSamples == UInt64.max ? UInt64.max : window.hostQueueSamples + 1
        let callbackDuration = completedAt >= dequeuedAt ? completedAt - dequeuedAt : 0
        window.callbackMax = max(window.callbackMax, callbackDuration)
        window.callbackLatency.record(callbackDuration)
        if !sample.capture.isSynthetic, hasEventChannel, hidCalls > 0, completedAt >= sample.capture.receivedAt {
            let receiveToHID = completedAt - sample.capture.receivedAt
            window.hostToHIDMax = max(window.hostToHIDMax ?? 0, receiveToHID)
            window.hostToHIDLatency.record(receiveToHID)
        }
    }

    mutating func startWindowTimer() -> Bool {
        guard !scheduled else { return false }
        scheduled = true
        return true
    }

    mutating func drain() -> [String] {
        let lines = Source.allCases.compactMap { source -> String? in
            guard let w = windows[source] else { return nil }
            func ms(_ time: UInt64) -> String { String(format: "%.1f", Double(time) / 1_000_000) }
            let transport = w.transportQueueMax.map { " transportQueueMaxMs=\(ms($0))" } ?? ""
            let toHID = w.hostToHIDMax.map { " receiveToHIDCallMaxMs=\(ms($0))" } ?? ""
            let queueAverage = w.hostQueueSamples == 0 ? 0 : w.hostQueueTotal / w.hostQueueSamples
            let preQueueP50 = w.callbackToEnqueueLatency.percentile(0.50).map { " callbackToEnqueueP50Ms=\($0)" } ?? ""
            let preQueueP95 = w.callbackToEnqueueLatency.percentile(0.95).map { " callbackToEnqueueP95Ms=\($0)" } ?? ""
            let preQueueMax = " callbackToEnqueueMaxMs=\(ms(w.callbackToEnqueueMax))"
            let queueP50 = w.hostQueueLatency.percentile(0.50).map { " receiverQueueP50Ms=\($0)" } ?? ""
            let queueP95 = w.hostQueueLatency.percentile(0.95).map { " receiverQueueP95Ms=\($0)" } ?? ""
            let workP50 = w.callbackLatency.percentile(0.50).map { " receiverWorkP50Ms=\($0)" } ?? ""
            let workP95 = w.callbackLatency.percentile(0.95).map { " receiverWorkP95Ms=\($0)" } ?? ""
            let hidP95 = w.hostToHIDLatency.percentile(0.95).map { " receiveToHIDCallP95Ms=\($0)" } ?? ""
            return "DerPlay touch \(source.rawValue) snapshots=\(w.snapshots) syntheticReleases=\(w.syntheticReleases) coalescedMoves=\(w.coalesced) hidCalls=\(w.hidCalls) noEventChannel=\(w.noEventChannel) noReport=\(w.noReport) mapSuppressed=\(w.mapSuppressed)\(transport) receiverQueueAvgMs=\(ms(queueAverage)) receiverQueueMaxMs=\(ms(w.hostQueueMax))\(preQueueMax)\(preQueueP50)\(preQueueP95)\(queueP50)\(queueP95) receiverWorkMaxMs=\(ms(w.callbackMax))\(workP50)\(workP95)\(toHID)\(hidP95)"
        }
        self = Self()
        return lines
    }
}


/// Sender-side picture evidence only. This is not a receiver display/ACK measurement.
/// No media bytes, PTS, buffering, pacing or transport state is owned here.
struct OutputPictureSnapshot: Equatable, Sendable {
    struct Format: Equatable, Sendable {
        let codec: String
        let width: Int?
        let height: Int?

        init(codec: String, width: Int?, height: Int?) {
            self.codec = codec
            if let width, let height, width > 0, height > 0 {
                self.width = width; self.height = height
            } else { self.width = nil; self.height = nil }
        }
    }

    /// Changes whenever the sender starts a new output session or explicitly resets its
    /// telemetry. The dashboard uses this to retire a previous session's cached values.
    let sessionID: UUID
    /// Nil means this session has not successfully completed a picture yet.
    let format: Format?
    let fps: Double?

    init(sessionID: UUID = UUID(), format: Format?, fps: Double?) {
        self.sessionID = sessionID
        self.format = format
        self.fps = fps.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

final class OutputPictureTelemetry: @unchecked Sendable {
    private let lock = NSLock()
    private var epoch = UUID()
    private var format: OutputPictureSnapshot.Format?
    private var start: TimeInterval?
    private var last: TimeInterval?
    private var count = 0
    private var fps: Double?
    // A long idle gap ends the current sampling window, not the last confirmed rate.
    // 750 ms is well above normal inter-frame spacing for supported projection outputs.
    private static let samplingGap: TimeInterval = 0.75

    var token: UUID { lock.withLock { epoch } }

    func reset() {
        lock.withLock {
            epoch = UUID(); format = nil; start = nil; last = nil; count = 0; fps = nil
        }
    }

    /// Call exactly once per successfully completed complete picture at the final output boundary.
    /// Asynchronous writers capture the epoch before submitting, never after completion.
    func record(_ observed: OutputPictureSnapshot.Format, token: UUID? = nil,
                at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard now.isFinite else { return }
        lock.withLock {
            guard token == nil || token == epoch else { return }
            if let last, now < last { return }
            if format != observed || start == nil {
                format = observed; start = now; last = now; count = 0; fps = nil
                return
            }
            if let last, now - last >= Self.samplingGap {
                // Pause/stall: restart measurement on the next active burst while retaining
                // the most recently measured FPS for this same output session and format.
                start = now; self.last = now; count = 0
                return
            }
            last = now; count += 1
            if let start, now - start >= 1 {
                let measured = Double(count) / (now - start)
                if measured.isFinite, measured > 0 { fps = measured }
                self.start = now; count = 0
            }
        }
    }

    /// Return the last confirmed session state even while the source is temporarily idle.
    /// An empty snapshot is intentional: it carries the current epoch so callers can clear
    /// values cached from a previous connection before this session's first successful frame.
    func snapshot(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> OutputPictureSnapshot? {
        guard now.isFinite else { return nil }
        return lock.withLock { .init(sessionID: epoch, format: format, fps: fps) }
    }
}


/// Observes complete KCP frames across successful UDP writes. Sequence arithmetic
/// follows UInt32 KCP wraparound; repeats/partial writes never inflate frame count.
/// The limit only bounds diagnostics; it does not alter the KCP sender or queue.
struct OutputPictureSegmentCompletion {
    private struct Pending {
        let first: UInt32
        let segments: Int
        let format: OutputPictureSnapshot.Format
        var written: Set<UInt32> = []
    }
    private var frames: [Pending] = []
    mutating func enqueue(first: UInt32, segments: Int, format: OutputPictureSnapshot.Format) {
        guard (1...256).contains(segments) else { return }
        if frames.count >= 256 { frames.removeFirst() }
        frames.append(.init(first: first, segments: segments, format: format))
    }
    mutating func written(sequence: UInt32) -> OutputPictureSnapshot.Format? {
        guard let index = frames.firstIndex(where: { sequence &- $0.first < UInt32($0.segments) }) else { return nil }
        frames[index].written.insert(sequence)
        guard frames[index].written.count == frames[index].segments else { return nil }
        return frames.remove(at: index).format
    }
}

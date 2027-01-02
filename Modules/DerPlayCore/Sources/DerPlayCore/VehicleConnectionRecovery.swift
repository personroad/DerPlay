import Foundation

/// Main-queue vehicle connection timing and retry ownership, independent of BLE
/// and protocol families. The provider supplies its native family timeout and
/// ANT's existing reconnect exception; it owns the actual peripheral and writes.
public struct VehicleConnectionRecovery {
    public enum Timeout: Equatable { case write, firstData, interruptedData, connect }
    private var connectedAt: TimeInterval?
    private var channelAt: TimeInterval?
    private var lastValidAt: TimeInterval?
    private var queuedAt: TimeInterval = 0
    private var retryDelay: TimeInterval = 2
    private var lastTick: TimeInterval?
    private var resumeGraceUntil: TimeInterval?
    private var resumeGraceUsed = false
    private var disconnecting: [UUID: TimeInterval] = [:]
    public private(set) var lastReadingUptime: TimeInterval?
    public init() {}

    public var hasValidChannelData: Bool { lastValidAt != nil }
    public mutating func beginConnect(now: TimeInterval) { connectedAt = now }
    public mutating func beginChannel(now: TimeInterval) { channelAt = now; lastValidAt = nil; resetResumeGrace() }
    public mutating func queuedWrite(now: TimeInterval) { queuedAt = now }
    public mutating func recordReading(now: TimeInterval, channelData: Bool) {
        if channelData { lastValidAt = now; resetResumeGrace() }
        lastReadingUptime = now; resetBackoff()
    }
    public mutating func clearReadingHistory() { lastReadingUptime = nil }
    public mutating func resetConnection() { connectedAt = nil; channelAt = nil; lastValidAt = nil; lastTick = nil; resetResumeGrace() }
    private mutating func resetResumeGrace() { resumeGraceUntil = nil; resumeGraceUsed = false }
    /// Only an already validated channel can receive one short grace period after
    /// suspension. This never changes reading age, write or connection deadlines.
    public mutating func noteResume(now: TimeInterval) {
        guard !resumeGraceUsed, let lastValidAt, now - lastValidAt > 12 else { return }
        resumeGraceUsed = true; resumeGraceUntil = now + 4
    }
    public mutating func observeTick(now: TimeInterval) {
        if let lastTick, now - lastTick >= 4 { noteResume(now: now) }
        lastTick = now
    }
    public mutating func resetBackoff() { retryDelay = 2 }
    public mutating func nextRetryDelay() -> TimeInterval {
        defer { retryDelay = min(30, retryDelay * 2) }
        return retryDelay
    }
    public mutating func markDisconnecting(_ id: UUID, now: TimeInterval) { disconnecting[id] = now }
    public mutating func consumeDisconnect(_ id: UUID) -> Bool { disconnecting.removeValue(forKey: id) != nil }
    public mutating func clearDisconnects() { disconnecting.removeAll() }
    public mutating func shouldWaitForDisconnect(_ id: UUID, now: TimeInterval, allowsTimeout: Bool, minimumWait: TimeInterval = 3) -> Bool {
        guard let started = disconnecting[id] else { return false }
        guard allowsTimeout, now - started >= minimumWait else { return true }
        disconnecting.removeValue(forKey: id)
        return false
    }
    public func timeout(now: TimeInterval, writeOutstanding: Bool, firstDataTimeout: TimeInterval) -> Timeout? {
        if writeOutstanding, now - queuedAt > 8 { return .write }
        if let channelAt {
            if now - (lastValidAt ?? channelAt) > (lastValidAt == nil ? firstDataTimeout : 12) {
                if lastValidAt != nil, let resumeGraceUntil, now < resumeGraceUntil { return nil }
                return lastValidAt == nil ? .firstData : .interruptedData
            }
        } else if let connectedAt, now - connectedAt > 15 { return .connect }
        return nil
    }
}

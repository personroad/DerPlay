import Foundation

/// Ownership of an active projection media source and its asynchronous UI updates.
/// IDs come from actual video-stream lifecycles, never from frame arrival timers.
public final class ProjectionSourceLease: @unchecked Sendable {
    private let lock = NSLock()
    private var source: UUID?
    private var revision = UUID()

    public init() {}

    public var currentSource: UUID? { lock.withLock { source } }
    public var currentRevision: UUID { lock.withLock { revision } }

    public func begin(_ id: UUID) -> UUID {
        lock.lock(); defer { lock.unlock() }
        source = id; revision = UUID()
        return revision
    }
    public func end(_ id: UUID) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard source == id else { return nil }
        source = nil; revision = UUID()
        return revision
    }
    public func invalidate() {
        lock.lock(); defer { lock.unlock() }
        source = nil; revision = UUID()
    }
    public func accepts(_ id: UUID?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return id != nil && source == id
    }
    public func isCurrent(_ token: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return revision == token
    }
}

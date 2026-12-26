import DerPlayIntegrationContracts

/// Per-viewer byte-based flow control migrated from the browser output.
/// Threshold inequalities and per-GOP recovery preserve the original behavior.
public struct ViewerOutputFlow: ProjectionViewerFlow {
    private static let skipLimit = 2 * 1024 * 1024
    private static let disconnectLimit = 16 * 1024 * 1024
    public private(set) var pendingBytes = 0
    public private(set) var gaps = 0
    private var skipping = false
    public init() {}

    public var acceptsAudio: Bool { pendingBytes < Self.skipLimit }
    public mutating func admitVideo(isKeyFrame: Bool) -> ProjectionOutputAdmission {
        if skipping {
            guard isKeyFrame, pendingBytes < Self.skipLimit / 2 else { return .skip }
            skipping = false
        } else if !isKeyFrame, pendingBytes > Self.skipLimit {
            skipping = true; gaps += 1
            return .requestKeyFrame
        }
        return .deliver
    }
    public mutating func reserve(bytes: Int) -> Bool {
        guard bytes >= 0, bytes <= Self.disconnectLimit - pendingBytes else { return false }
        pendingBytes += bytes
        return true
    }
    public mutating func complete(bytes: Int) {
        guard bytes >= 0 else { return }
        pendingBytes = max(0, pendingBytes - bytes)
    }
    public mutating func resetReferenceLoss() { skipping = false }
}

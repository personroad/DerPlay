import Foundation

/// Compile-time extension registration. No vendor implementation types cross this boundary.
public enum ProviderCapability: String, Codable, Hashable, Sendable {
    case projectionSource, projectionOutput, vehicleData, mediaProcessing, discovery, vehicleProfile
}

public struct ProviderDescriptor: Equatable, Sendable {
    public let id: String
    public let version: String
    public let sdkMajor: Int
    public let capabilities: Set<ProviderCapability>
    public init(id: String, version: String, sdkMajor: Int, capabilities: Set<ProviderCapability>) {
        self.id = id; self.version = version; self.sdkMajor = sdkMajor; self.capabilities = capabilities
    }
}

public protocol DerPlayProvider: AnyObject {
    var descriptor: ProviderDescriptor { get }
}

public protocol ProjectionSourceProvider: DerPlayProvider, ProjectionSessionPort, ProjectionVideoFrameSourcePort, ProjectionTouchSinkPort, ProjectionGeometryPort {}

/// Geometry configured by the product is not evidence of a negotiated vehicle canvas.
public struct ProjectionGeometrySnapshot: Equatable, Sendable {
    public let configured: ProjectionCanvas?
    public let negotiated: ProjectionCanvas?
    public init(configured: ProjectionCanvas?, negotiated: ProjectionCanvas?) {
        self.configured = configured; self.negotiated = negotiated
    }
}

/// The transport declares its encoding/format; nil source PTS remains unknown.
public struct ProjectionAudioPacket: Sendable {
    public let data: Data
    public let format: String
    public let presentationTimeNanoseconds: UInt64?
    public init(data: Data, format: String, presentationTimeNanoseconds: UInt64?) {
        self.data = data; self.format = format; self.presentationTimeNanoseconds = presentationTimeNanoseconds
    }
}
public protocol ProjectionAudioSinkPort: AnyObject {
    func consumeAudio(_ packet: ProjectionAudioPacket)
}
public protocol ProjectionOutputProvider: DerPlayProvider {
    func consumeVideo(_ frame: ProjectionVideoFrame)
}

/// An observation has explicit source identity and observation time; unavailable values stay nil.
public struct VehicleDataSample: Equatable, Sendable {
    public let observedAt: Date
    public let voltage: Double?
    public let current: Double?
    public let stateOfCharge: Double?
    public let temperatureCelsius: Double?
    public init?(observedAt: Date, voltage: Double? = nil, current: Double? = nil,
                 stateOfCharge: Double? = nil, temperatureCelsius: Double? = nil) {
        let values = [voltage, current, stateOfCharge, temperatureCelsius]
        guard observedAt.timeIntervalSinceReferenceDate.isFinite,
              values.compactMap({ $0 }).allSatisfy({ $0.isFinite }),
              voltage.map({ $0 >= 0 }) ?? true,
              stateOfCharge.map({ (0...100).contains($0) }) ?? true else { return nil }
        self.observedAt = observedAt; self.voltage = voltage; self.current = current
        self.stateOfCharge = stateOfCharge; self.temperatureCelsius = temperatureCelsius
    }
}

/// A decoded native buffer travels on its existing audio owner queue. It need
/// not be Sendable or copied into Data. The browser clock is the existing
/// RTP/host-clock-derived microsecond stamp, not the original source PTS.
public struct ProjectionDecodedAudioPacket<Buffer> {
    public let buffer: Buffer
    public let streamID: Int
    public let browserClockMicroseconds: UInt64
    public init(buffer: Buffer, streamID: Int, browserClockMicroseconds: UInt64) {
        self.buffer = buffer
        self.streamID = streamID
        self.browserClockMicroseconds = browserClockMicroseconds
    }
}

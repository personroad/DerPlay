import Foundation

/// Stable, UI-independent identity for a projection or vehicle connection mode.
public struct ProjectionModeID: Hashable, Codable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public enum ProjectionModeFamily: String, Codable, Sendable {
    case carPlay
    case easyConn
    case carLife
    case carLink
    case vehicleSpecific
    case browserOutput
}

/// A value snapshot used by DerPlay UI. It deliberately contains no CarWithin implementation types.
public struct ProjectionModeDescriptor: Hashable, Codable, Sendable {
    public let id: ProjectionModeID
    public let title: String
    public let detail: String
    public let family: ProjectionModeFamily
    public let isExperimental: Bool

    public init(
        id: ProjectionModeID,
        title: String,
        detail: String = "",
        family: ProjectionModeFamily,
        isExperimental: Bool
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.family = family
        self.isExperimental = isExperimental
    }
}

/// Implemented by app-owned mode registries; upstream enums do not need DerPlay UI dependencies.
public protocol ProjectionModeProviding {
    var projectionModeID: ProjectionModeID { get }
    var projectionModeTitle: String { get }
    var projectionModeDetail: String { get }
    var projectionModeFamily: ProjectionModeFamily { get }
    var projectionModeIsExperimental: Bool { get }
}

public enum ProjectionModeCatalog {
    public static func snapshot<P: Sequence>(from providers: P) -> [ProjectionModeDescriptor]
    where P.Element: ProjectionModeProviding {
        providers.map {
            ProjectionModeDescriptor(
                id: $0.projectionModeID,
                title: $0.projectionModeTitle,
                detail: $0.projectionModeDetail,
                family: $0.projectionModeFamily,
                isExperimental: $0.projectionModeIsExperimental
            )
        }
    }
}

/// Geometry crossing the CarWithin / DerPlay boundary is always expressed in pixels.
public struct ProjectionCanvas: Hashable, Codable, Sendable {
    public let width: Int
    public let height: Int

    public init?(width: Int, height: Int) {
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        self.width = width
        self.height = height
    }

    public var aspectRatio: Double { Double(width) / Double(height) }

    /// Match the receiver HID edge-inclusive pixel convention (0 ... width-1).
    /// Invalid input stays with the legacy adapter rather than being silently remapped.
    public func touchPixels(x: Double, y: Double) -> (x: UInt16, y: UInt16)? {
        guard x.isFinite, y.isFinite else { return nil }
        return (UInt16(clamping: Int((min(max(x, 0), 1) * Double(width - 1)).rounded())),
                UInt16(clamping: Int((min(max(y, 0), 1) * Double(height - 1)).rounded())))
    }
}

/// Video format shared by vehicle-output engines and the product media path.
/// Whether a format is a default or was negotiated is reported separately by
/// the provider; the value alone is not proof of a successful handshake.
public struct ProjectionVideoFormat: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let fps: Int
    public init(width: Int, height: Int, fps: Int) {
        self.width = width; self.height = height; self.fps = fps
    }
    public var canvas: ProjectionCanvas? { ProjectionCanvas(width: width, height: height) }
}

public enum ProjectionVideoCodec: String, Codable, Sendable {
    case h264
    case hevc
    case jpeg
}

/// A borrowed-value boundary object. Implementations must not mutate `data` after publishing it.
public struct ProjectionVideoFrame: Sendable {
    public let data: Data
    public let codec: ProjectionVideoCodec
    /// Nil when the upstream parser does not expose a presentation timestamp.
    /// Never substitute an arrival clock for a source PTS.
    public let presentationTimeNanoseconds: UInt64?
    public let isKeyFrame: Bool
    /// Optional source-validated Annex-B NAL ranges, in the indices of this exact
    /// immutable data value. Nil means no reusable scan. Not a wire field, and
    /// not retained by GOP or decoder buffers. Other producers use the old initializer.
    public let annexBUnitRanges: [Range<Int>]?

    public init(data: Data, codec: ProjectionVideoCodec, presentationTimeNanoseconds: UInt64?, isKeyFrame: Bool) {
        self.init(data: data, codec: codec, presentationTimeNanoseconds: presentationTimeNanoseconds,
                  isKeyFrame: isKeyFrame, annexBUnitRanges: nil)
    }

    public init(data: Data, codec: ProjectionVideoCodec, presentationTimeNanoseconds: UInt64?, isKeyFrame: Bool,
                annexBUnitRanges: [Range<Int>]?) {
        self.annexBUnitRanges = annexBUnitRanges
        self.data = data
        self.codec = codec
        self.presentationTimeNanoseconds = presentationTimeNanoseconds
        self.isKeyFrame = isKeyFrame
    }
}

public enum ProjectionTouchPhase: String, Codable, Sendable {
    case began
    case moved
    case ended
    case cancelled
}

/// Normalized coordinates are in the range 0...1 after display geometry has been applied.
public struct ProjectionTouchContact: Hashable, Codable, Sendable {
    public let contactID: UInt32
    public let x: Double
    public let y: Double
    public let phase: ProjectionTouchPhase

    public init?(contactID: UInt32, x: Double, y: Double, phase: ProjectionTouchPhase) {
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return nil }
        self.contactID = contactID
        self.x = x
        self.y = y
        self.phase = phase
    }
}

public enum ProjectionSessionState: Equatable, Sendable {
    case idle
    case discovering
    case connecting
    case streaming
    case stopping
    case failed(String)
}

/// Narrow lifecycle contract. The adapter owns queue/thread marshalling for its implementation.
public protocol ProjectionSessionPort: AnyObject {
    var state: ProjectionSessionState { get }
    func start() async throws
    func stop() async
}

/// Media and input are separate ports so a display target never owns CarPlay protocol state.
public protocol ProjectionVideoFrameSourcePort: AnyObject {
    var onFrame: ((ProjectionVideoFrame) -> Void)? { get set }
}

public protocol ProjectionTouchSinkPort: AnyObject {
    func sendTouches(_ contacts: [ProjectionTouchContact])
}

public protocol ProjectionGeometryPort: AnyObject {
    var negotiatedCanvas: ProjectionCanvas? { get }
}

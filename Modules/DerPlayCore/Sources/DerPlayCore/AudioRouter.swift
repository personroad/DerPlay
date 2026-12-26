import DerPlayIntegrationContracts

/// Immutable route plan constructed before the upstream render queue starts.
/// No mutation across queues, no conversion or buffering in the core.
public final class AudioRouter<Buffer> {
    private let outputs: [(ProjectionDecodedAudioPacket<Buffer>) -> Void]
    public init(outputs: [(ProjectionDecodedAudioPacket<Buffer>) -> Void]) { self.outputs = outputs }
    public func publish(_ packet: ProjectionDecodedAudioPacket<Buffer>) {
        for receive in outputs { receive(packet) }
    }
}

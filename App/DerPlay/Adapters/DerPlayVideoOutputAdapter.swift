import DerPlayIntegrationContracts

/// Adapts the existing transport's video sink without assuming ownership of its
/// connection or authentication. AppHost still owns its start/stop lifecycle.
final class DerPlayVideoOutputAdapter: ProjectionOutputProvider {
    let descriptor: ProviderDescriptor
    private let receive: (ProjectionVideoFrame) -> Void
    init(id: String, appVersion: String, receive: @escaping (ProjectionVideoFrame) -> Void) {
        descriptor = ProviderDescriptor(id: id, version: appVersion, sdkMajor: 1, capabilities: [.projectionOutput])
        self.receive = receive
    }
    func consumeVideo(_ frame: ProjectionVideoFrame) { receive(frame) }
}

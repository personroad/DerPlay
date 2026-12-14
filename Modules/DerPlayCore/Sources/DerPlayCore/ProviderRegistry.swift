import DerPlayIntegrationContracts

/// Metadata registry owned by DerPlay. Concrete providers are injected by AppHost.
/// Queue confinement is the caller's responsibility. No implicit provider fallback.
public struct ProviderRegistry {
    public enum RegistrationError: Error, Equatable { case invalidDescriptor, incompatibleSDK, duplicateID }
    public static let sdkMajor = 1
    private var descriptors: [ProviderDescriptor] = []
    public init() {}
    public mutating func register(_ descriptor: ProviderDescriptor) throws {
        guard !descriptor.id.isEmpty, !descriptor.version.isEmpty, !descriptor.capabilities.isEmpty else {
            throw RegistrationError.invalidDescriptor
        }
        guard descriptor.sdkMajor == Self.sdkMajor else { throw RegistrationError.incompatibleSDK }
        guard !descriptors.contains(where: { $0.id == descriptor.id }) else { throw RegistrationError.duplicateID }
        descriptors.append(descriptor)
    }
    public mutating func unregister(id: String) { descriptors.removeAll { $0.id == id } }
    public func providers(for capability: ProviderCapability) -> [ProviderDescriptor] {
        descriptors.filter { $0.capabilities.contains(capability) }
    }
}

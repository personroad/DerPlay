import Foundation
import DerPlayCore
import DerPlayIntegrationContracts

/// One coarse, main-queue vehicle-data capability. Keep the existing complete
/// battery sample, family rules, device selection, credentials and callbacks.
/// Its lifetime follows the BMS setting, not the projection engine's run.
protocol ReceiverBMSProvider: DerPlayProvider {
    var isConfirmingSelection: Bool { get }
    var isScanning: Bool { get }
    var savedID: UUID? { get }
    var selectedID: UUID? { get }
    var selectedName: String { get }
    var selectedFamily: BMSFamily { get }
    var found: BMSScanResults { get }
    var status: String { get }
    var sample: ANTBMSSample? { get }
    var freshReading: ANTBMSReading? { get }
    var onChange: (() -> Void)? { get set }
    var onLog: ((String) -> Void)? { get set }
    func start()
    func stop()
    func scan()
    func suggestedFamily(for id: UUID) -> BMSFamily?
    func select(_ id: UUID, family: BMSFamily?, requiresConfirmation: Bool) -> Bool
    func confirmSelection() -> Bool
    func cancelSelection()
    func setFamily(_ family: BMSFamily)
    func saveAccess(password: String, mac: String) throws
    func restoreSelection(id: UUID?, name: String?, family: String?)
    func forget()
}

extension ANTBMSClient: ReceiverBMSProvider {
    var descriptor: ProviderDescriptor {
        ProviderDescriptor(id: "bms", version: "1", sdkMajor: 1, capabilities: [.vehicleData])
    }
}

extension ReceiverAppHost {
    /// Select the bundled capability once at scene composition. No projection
    /// runtime registration or second telemetry store: the capability stays
    /// available even in the source-excluded host.
    static func makeBMSProvider(foregroundNotification: Notification.Name,
                                isForeground: @escaping () -> Bool, defaults: UserDefaults = .standard) -> any ReceiverBMSProvider {
        let provider = ANTBMSClient(defaults: defaults, foregroundNotification: foregroundNotification, isForeground: isForeground)
        var registry = ProviderRegistry()
        do {
            let descriptor = provider.descriptor
            guard descriptor.capabilities.contains(.vehicleData) else {
                throw ProviderRegistry.RegistrationError.invalidDescriptor
            }
            try registry.register(descriptor)
        } catch {
            preconditionFailure("Invalid bundled vehicle-data provider: \(error)")
        }
        return provider
    }
}

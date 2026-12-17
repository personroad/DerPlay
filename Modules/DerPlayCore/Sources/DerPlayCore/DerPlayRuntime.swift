import Foundation
import DerPlayIntegrationContracts

/// Queue-confined foundation. The AppHost owns queue marshalling and concrete transports.
/// No socket, UI, CarWithin, or vendor imports. No hidden async lifecycle changes.
public final class DerPlayRuntime<Connection: AnyObject, Session: AnyObject, Listener: DerPlayProvider, OutputID: Hashable, OutputResources: AnyObject> {
    // Platform UI callbacks can compare a captured run on the main queue while
    // the receiver queue retires it. Protect only the generation value, not
    // the queue-confined session/output state or media dispatch.
    private let generationLock = NSLock()
    private var generationValue = UUID()
    public var generation: UUID { generationLock.withLock { generationValue } }
    public let sessions: SessionManager<Connection, Session>
    private let listener = ListenerResource<Listener>()
    private var sourceRegistry = ProviderRegistry()
    private var isStopping = false
    private var isStartingOutputs = false
    private var isInstallingSource = false
    // Routes belong to their media session. Weak tracking lets Core retire
    // every live capability route before calling external teardown callbacks.
    private final class LiveMediaRoute {
        weak var router: MediaRouter?
        init(_ router: MediaRouter) { self.router = router }
    }
    private var mediaRoutes: [LiveMediaRoute] = []

    /// Queue-confined, run-scoped output registration.
    public func makeMediaRouter() -> MediaRouter {
        let router = MediaRouter()
        guard !isStopping else { router.markRetired(); return router }
        mediaRoutes.removeAll { $0.router == nil }
        mediaRoutes.append(LiveMediaRoute(router))
        return router
    }
    public enum SourceError: Error { case alreadyInstalled, stopping, retiredRun }

    /// Registration is the lifetime of the selected source, not proof of a
    /// network connection, authentication or streaming. No implicit fallback.
    public var sourceDescriptor: ProviderDescriptor? { sourceRegistry.providers(for: .projectionSource).first }
    public func installSource(_ source: Listener) throws {
        guard !isStopping else { throw SourceError.stopping }
        guard sourceDescriptor == nil, !isInstallingSource else { throw SourceError.alreadyInstalled }
        isInstallingSource = true
        defer { isInstallingSource = false }
        let run = generation
        let descriptor = source.descriptor
        // The descriptor is provider code and can synchronously retire the run.
        guard isCurrent(run) else { throw SourceError.retiredRun }
        guard descriptor.capabilities.contains(.projectionSource) else { throw ProviderRegistry.RegistrationError.invalidDescriptor }
        try sourceRegistry.register(descriptor)
        listener.install(source)
    }
    /// The projection run's registration, output assembly and engine activation
    /// are one Core-owned operation. Only a registration failure throws (the
    /// caller still owns the rejected candidate). Once installed, retirement
    /// belongs to Core, even if output startup synchronously stops the run.
    public func activateSource(_ source: Listener, prepareOutputs: () -> Void,
                               start: () -> Void) throws {
        let run = generation
        try installSource(source)
        prepareOutputs()
        // Identity alone is insufficient if an output callback stops the run
        // and re-registers the very same source handle in a new generation.
        guard isCurrent(run), isSourceCurrent(source) else { return }
        start()
    }
    public func isSourceCurrent(_ source: Listener) -> Bool {
        sourceDescriptor != nil && listener.matches(source)
    }
    public var outputResources: OutputResources { outputs.resources }
    private let outputs: OutputLifecycle<OutputID, OutputResources>

    public init(maximumConnections: Int, outputs: OutputLifecycle<OutputID, OutputResources>) {
        sessions = SessionManager(maximumConnections: maximumConnections)
        self.outputs = outputs
    }

    public func isCurrent(_ token: UUID) -> Bool { generation == token }
    public func startOutputs(actions: [OutputID: () -> Void]) {
        guard !isStopping, !isStartingOutputs else { return }
        isStartingOutputs = true
        defer { isStartingOutputs = false }
        let run = generation
        outputs.start(actions: actions, whileCurrent: { self.isCurrent(run) })
    }

    /// Starts only configured providers without weakening the complete shutdown plan.
    public func startSelectedOutputs(actions: [OutputID: () -> Void], selected: [OutputID]) {
        guard !isStopping, !isStartingOutputs else { return }
        isStartingOutputs = true
        defer { isStartingOutputs = false }
        let run = generation
        outputs.startSelected(actions: actions, selected: selected, whileCurrent: { self.isCurrent(run) })
    }

    /// Preserve the receiver's actual teardown order, including initial cleanup and repeated stops.
    /// Called on the same serial owner queue as admission and output startup.
    public func stop(cancelListener: (Listener) -> Void, resetBeforeOutputs: () -> Void,
                     resetAfterOutputs: () -> Void, cancelConnection: (Connection) -> Void,
                     stopSession: (Session) -> Void) {
        // The selected engine or output may synchronously call back into stop.
        // Do not start another teardown or accept a replacement mid-cleanup.
        guard !isStopping else { return }
        isStopping = true
        sessions.suspendAdmission()
        defer {
            sessions.resumeAdmission()
            isStopping = false
        }
        generationLock.withLock { generationValue = UUID() }
        sourceRegistry = ProviderRegistry()
        let retiredRoutes = mediaRoutes.compactMap { $0.router }
        mediaRoutes.removeAll()
        // Releasing a provider can execute its deinitializer synchronously.
        // Invalidate every route before releasing any provider, so a callback
        // cannot publish into a different route from the retiring generation.
        for route in retiredRoutes { route.markRetired() }
        for route in retiredRoutes { route.releaseOutputs() }
        listener.cancel(cancelListener)
        resetBeforeOutputs()
        outputs.stop()
        resetAfterOutputs()
        sessions.shutdown(cancel: cancelConnection, stop: stopSession)
    }
}

/// Synchronous media dispatch on the existing owner queue. No copies, buffering, or PTS synthesis.
/// A slow callback still blocks the owner queue; asynchronous per-output isolation is a later gate.
public final class MediaRouter {
    private var outputs: [(id: String, receive: (ProjectionVideoFrame) -> Void)] = []
    private var registry = ProviderRegistry()
    public private(set) var isRetired = false
    public enum LifecycleError: Error, Equatable { case retired }
    public init() {}
    // Release registered capabilities before provider teardown. An in-flight
    // traversal observes this same retired bit, without copying frame data.
    fileprivate func markRetired() {
        isRetired = true
        registry = ProviderRegistry()
    }
    fileprivate func releaseOutputs() {
        outputs.removeAll()
    }
    @discardableResult public func register(id: String, receive: @escaping (ProjectionVideoFrame) -> Void) -> Bool {
        guard !isRetired, !id.isEmpty, !outputs.contains(where: { $0.id == id }) else { return false }
        outputs.append((id, receive)); return true
    }
    /// Register an actual output provider, not just a descriptor. Metadata and
    /// dispatch share one registration lifetime. Observers may use register(id:).
    public func register(provider: ProjectionOutputProvider) throws {
        guard !isRetired else { throw LifecycleError.retired }
        let descriptor = provider.descriptor
        // Descriptor is provider code and may synchronously retire the run.
        guard !isRetired else { throw LifecycleError.retired }
        guard descriptor.capabilities.contains(.projectionOutput) else { throw ProviderRegistry.RegistrationError.invalidDescriptor }
        guard !outputs.contains(where: { $0.id == descriptor.id }) else { throw ProviderRegistry.RegistrationError.duplicateID }
        try registry.register(descriptor)
        outputs.append((descriptor.id, provider.consumeVideo))
    }
    public var outputProviders: [ProviderDescriptor] { registry.providers(for: .projectionOutput) }
    public func unregister(id: String) {
        guard !isRetired, let index = outputs.firstIndex(where: { $0.id == id }) else { return }
        // Keep the removed callback alive until both registries agree and the
        // array mutation has ended. Provider deinit can reenter this router.
        let removed = outputs.remove(at: index)
        registry.unregister(id: id)
        withExtendedLifetime(removed) {}
    }
    public func publish(_ frame: ProjectionVideoFrame) {
        guard !isRetired else { return }
        // Snapshot permits callbacks to unregister without mutating the active traversal.
        let current = outputs
        for output in current {
            guard !isRetired else { return }
            output.receive(frame)
        }
    }
}

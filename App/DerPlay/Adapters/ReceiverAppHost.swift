import Foundation

/// Composition only: the product chooses one source at startup, while Core
/// owns its lifetime. No new runtime, queue or provider-specific UI policy.
enum ReceiverAppHost {
    static func makeReceiver(includeCarWithin: Bool = true) -> NativeReceiver {
        #if DERPLAY_EXCLUDE_LOCAL_ENGINE
        return makeReceiver(sourceFactory: nil)
        #else
        return makeReceiver(sourceFactory: includeCarWithin ? makeCarWithinEngine : nil)
        #endif
    }

    /// Explicit replacement injection remains available when the bundled
    /// provider is omitted. The default scene still selects no source in that build.
    static func makeReceiver(sourceFactory: NativeReceiver.SourceFactory?) -> NativeReceiver {
        NativeReceiver(sourceFactory: sourceFactory)
    }
}

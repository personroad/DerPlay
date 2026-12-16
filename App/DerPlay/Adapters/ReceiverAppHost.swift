import Foundation

/// Composition only: the product chooses one source at startup, while Core
/// owns its lifetime. No new runtime, queue or provider-specific UI policy.
enum ReceiverAppHost {
    /// Existing remote-iPad client is independent of the bundled receiving engine.
    /// Preserve mode IDs; availability does not rewrite a saved product setting.
    static func supportsProjection(mode: Int, hasLocalSource: Bool) -> Bool {
        switch mode {
        case 0, 1: return hasLocalSource
        case 2: return true
        default: return false
        }
    }

    static func makeReceiver(includeCarWithin: Bool = true) -> NativeReceiver {
        #if DERPLAY_EXCLUDE_LOCAL_ENGINE
        return makeReceiver(sourceFactory: nil)
        #else
        return makeReceiver(sourceFactory: includeCarWithin ? makeCarWithinEngine : nil)
        #endif
    }

    /// Only receiving from another device can be independent of the local
    /// CarPlay transmitter identity. Same-device and remote-iPad modes retain
    /// their original identity requirements, even with a replacement receiver.
    static func requiresIdentity(mode: Int, receiverRequiresIdentity: Bool) -> Bool {
        mode != 0 || receiverRequiresIdentity
    }

    /// Explicit replacement injection remains available when the bundled
    /// provider is omitted. The default scene still selects no source in that build.
    static func makeReceiver(sourceFactory: NativeReceiver.SourceFactory?) -> NativeReceiver {
        NativeReceiver(sourceFactory: sourceFactory)
    }

    static func makeReceiver(sourceFactory: @escaping NativeReceiver.SourceFactory,
                             requiresAccessoryIdentity: Bool) -> NativeReceiver {
        NativeReceiver(sourceFactory: sourceFactory, requiresAccessoryIdentity: requiresAccessoryIdentity)
    }
}

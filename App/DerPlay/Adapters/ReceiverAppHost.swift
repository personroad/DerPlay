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

    /// The composition root may replace the bundled engine without changing
    /// NativeReceiver or DerPlayCore. The engine-exclusion acceptance build is
    /// intentionally authoritative and cannot be bypassed by injection.
    static func makeReceiver(sourceFactory: NativeReceiver.SourceFactory?) -> NativeReceiver {
        #if DERPLAY_EXCLUDE_LOCAL_ENGINE
        return NativeReceiver(sourceFactory: nil)
        #else
        return NativeReceiver(sourceFactory: sourceFactory)
        #endif
    }

    #if !DERPLAY_EXCLUDE_LOCAL_ENGINE
    static func makeCarWithinEngine(queue: DispatchQueue, configuration: ReceiverConfiguration) -> ReceiverProjectionSource {
        ReceiverProjectionSource(CarWithinEngine(queue: queue, configuration: .init(
            name: configuration.name, deviceID: configuration.deviceID, port: configuration.port,
            discoveryType: ReceiverConfiguration.discoveryType, features: CarPlayInfo.features(audio: configuration.audioEnabled),
            audioEnabled: configuration.audioEnabled, width: configuration.width, height: configuration.height,
            maxFPS: configuration.maxFPS, hevc: configuration.videoCodec == .h265,
            codecName: configuration.videoCodec.displayName,
            tracksOpeningPicture: configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture,
            makeInfo: {
                let info = CarPlayInfo.build(configuration)
                let body = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                return (body, CarPlayInfo.declarationEvidence(body))
            })))
    }
    #endif
}

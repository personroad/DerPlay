import Foundation

/// Composition only: the product chooses one source at startup, while Core
/// owns its lifetime. No new runtime, queue or provider-specific UI policy.
enum ReceiverAppHost {
    static func makeReceiver(includeCarWithin: Bool = true) -> NativeReceiver {
        NativeReceiver(sourceFactory: includeCarWithin ? makeCarWithinEngine : nil)
    }

    static func makeCarWithinEngine(queue: DispatchQueue, configuration: ReceiverConfiguration) -> CarWithinEngine {
        CarWithinEngine(queue: queue, configuration: .init(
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
            }))
    }

}

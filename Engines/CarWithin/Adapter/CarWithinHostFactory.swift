import Foundation

/// The bundled provider factory is part of the replaceable source unit.
extension ReceiverAppHost {
    static func makeCarWithinEngine(queue: DispatchQueue, configuration: ReceiverConfiguration) -> ReceiverProjectionSource {
        CarWithinProviderEntry.make(queue: queue,
            name: configuration.name, deviceID: configuration.deviceID, port: configuration.port,
            discoveryType: ReceiverConfiguration.discoveryType,
            audioEnabled: configuration.audioEnabled, width: configuration.width, height: configuration.height,
            maxFPS: configuration.maxFPS, hevc: configuration.videoCodec == .h265,
            codecName: configuration.videoCodec.displayName,
            tracksOpeningPicture: configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture,
            useUptimeClock: configuration.tracksLocalOpeningPicture,
            makeInfo: {
                let info = CarPlayInfoHostAdapter.build(configuration)
                let body = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                return (body, CarWithinInfoEntry.declarationEvidence(body))
            })
    }
}

import Foundation

/// The bundled provider factory is part of the replaceable source unit.
extension ReceiverAppHost {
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
}

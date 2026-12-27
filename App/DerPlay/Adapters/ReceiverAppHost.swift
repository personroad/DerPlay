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

    static func makeReceiver(includeLocalCarPlay: Bool = true) -> NativeReceiver {
        return makeReceiver(sourceFactory: includeLocalCarPlay ? makeLocalCarPlaySource : nil)
    }

    // Direct source composition. All projection outputs use this single CarPlay receiver.
    static func makeLocalCarPlaySource(queue: DispatchQueue, configuration: ReceiverConfiguration) -> ReceiverProjectionSource {
        ReceiverProjectionSource(CarPlayReceiverEngine(queue: queue, configuration: .init(
            name: configuration.name, deviceID: configuration.deviceID, port: configuration.port,
            discoveryType: ReceiverConfiguration.discoveryType,
            features: CarPlayInfo.features(audio: configuration.audioEnabled), audioEnabled: configuration.audioEnabled, width: configuration.width, height: configuration.height,
            maxFPS: configuration.maxFPS, hevc: configuration.videoCodec == .h265,
            codecName: configuration.videoCodec.displayName,
            tracksOpeningPicture: configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture,
            useUptimeClock: configuration.tracksLocalOpeningPicture,
            carLifeVoiceEvidenceEnabled: configuration.carLifeEnabled && configuration.motorcycleProfile == nil && !configuration.usesCarLinkAAC,
            nativeAccessoryInputUnavailable: configuration.nativeAccessoryInputUnavailable,
            nativeNoMicAudioProfile: configuration.nativeNoMicAudioProfile,
            makeInfo: {
                let info = CarPlayInfoBuilder.build(configuration)
                let body = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                return (body, CarPlayInfo.declarationEvidence(body) + "; " + CarPlayInfoBuilder.audioDeclarationEvidence(body))
            })))
    }

    /// Only receiving from another device can be independent of the local
    /// CarPlay transmitter identity. Same-device and remote-iPad modes retain
    /// their original identity requirements, even with a replacement receiver.
    static func requiresIdentity(mode: Int, receiverRequiresIdentity: Bool) -> Bool {
        mode != 0 || receiverRequiresIdentity
    }

    /// Optional injection is used by receiver lifecycle tests; production creates the local receiver.
    static func makeReceiver(sourceFactory: NativeReceiver.SourceFactory?) -> NativeReceiver {
        NativeReceiver(sourceFactory: sourceFactory)
    }

    static func makeReceiver(sourceFactory: @escaping NativeReceiver.SourceFactory,
                             requiresAccessoryIdentity: Bool) -> NativeReceiver {
        NativeReceiver(sourceFactory: sourceFactory, requiresAccessoryIdentity: requiresAccessoryIdentity)
    }
}

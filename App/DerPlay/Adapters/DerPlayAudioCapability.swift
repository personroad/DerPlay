enum DerPlayAudioCapability {
    static func enabled(userEnabled: Bool, originalSupported: Bool, upstreamSupported: Bool, required: Bool) -> Bool {
        required || (userEnabled && (originalSupported || upstreamSupported))
    }
}

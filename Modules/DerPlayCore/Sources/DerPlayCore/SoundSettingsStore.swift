import Foundation

/// The persisted IDs are part of the original user preference schema.
public enum ProjectionSoundOutput: Int, CaseIterable {
    case carWithin = 0, phone = 1, browser = 2
}

/// Product-owned preference and output selection. The host supplies device/mode
/// capabilities; no UIKit, audio session or upstream protocol dependencies.
/// Main-queue confinement matches the original settings controller.
public final class SoundSettingsStore {
    private let defaults: UserDefaults
    public private(set) var selectedOutput: ProjectionSoundOutput

    public init(defaults: UserDefaults = .standard, receivesOnPad: Bool) {
        self.defaults = defaults
        let legacy: ProjectionSoundOutput = receivesOnPad && (defaults.object(forKey: "speakerAudio") as? Bool ?? true)
            ? .carWithin : .phone
        let saved = (defaults.object(forKey: "soundOutput") as? Int).flatMap(ProjectionSoundOutput.init(rawValue:)) ?? legacy
        if saved == .carWithin && !receivesOnPad {
            defaults.set(ProjectionSoundOutput.phone.rawValue, forKey: "soundOutput")
            selectedOutput = .phone
        } else {
            selectedOutput = saved
        }
    }

    public func select(_ output: ProjectionSoundOutput) {
        selectedOutput = output
        persistSelection()
    }

    public func persistSelection() { defaults.set(selectedOutput.rawValue, forKey: "soundOutput") }

    public func effectiveOutput(requiresPhone: Bool, receivesRemoteAudio: Bool, videoOutputEnabled: Bool) -> ProjectionSoundOutput {
        if requiresPhone { return .phone }
        if selectedOutput == .carWithin && !receivesRemoteAudio { return .phone }
        if selectedOutput == .browser && !videoOutputEnabled { return .phone }
        return selectedOutput
    }

    public func availableOutputs(receivesRemoteAudio: Bool, videoOutputEnabled: Bool) -> [ProjectionSoundOutput] {
        ProjectionSoundOutput.allCases.filter { output in
            switch output {
            case .carWithin: return receivesRemoteAudio
            case .phone: return true
            case .browser: return videoOutputEnabled
            }
        }
    }

    public var carPlayAudioChannelEnabled: Bool {
        get { defaults.object(forKey: "carPlayAudioChannelEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "carPlayAudioChannelEnabled") }
    }
}

public enum DerPlayAudioCapability {
    public static func enabled(userEnabled: Bool, originalSupported: Bool, upstreamSupported: Bool, required: Bool) -> Bool {
        required || (userEnabled && (originalSupported || upstreamSupported))
    }
}

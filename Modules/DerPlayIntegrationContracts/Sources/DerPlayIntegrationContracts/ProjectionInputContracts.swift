/// Product-owned control identifiers. Raw values and ordering are the original
/// browser and settings identifiers; protocol-specific encoding is not part of SDK.
public enum ProjectionControlCommand: String, CaseIterable, Sendable {
    case home, back, select, knobPrevious, knobNext
    case previous, playPause, next
    case siri, hookSwitch
}

/// Separate explicit playback actions used by automotive instruments.
public enum ProjectionPlaybackAction: String, Sendable { case play, pause }

/// Complete HID-style pixel slot snapshot, including all released slots.
public struct ProjectionPixelContact: Equatable, Sendable {
    public let slot: Int
    public let x: UInt16
    public let y: UInt16
    public let down: Bool
    public init(slot: Int, x: UInt16, y: UInt16, down: Bool) {
        self.slot = slot; self.x = x; self.y = y; self.down = down
    }
}

/// A negotiated input endpoint. The provider implements its native wire format.
/// Invoked on the existing owner queue; no extra async hop, no synthetic input.
public protocol ProjectionInputEndpoint: AnyObject {
    func sendPixelContacts(_ contacts: [ProjectionPixelContact])
    func sendControl(_ command: ProjectionControlCommand)
    func sendPlayback(_ action: ProjectionPlaybackAction)
    func setNightMode(_ night: Bool)
}

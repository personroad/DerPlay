import Foundation

/// Synchronous frame relay. The owning receiver queue also owns its subscriber;
/// the relay neither buffers nor changes timestamps or access-unit bytes.
public final class ProjectionFrameRelay: ProjectionVideoFrameSourcePort {
    public var onFrame: ((ProjectionVideoFrame) -> Void)?
    public init(onFrame: ((ProjectionVideoFrame) -> Void)? = nil) { self.onFrame = onFrame }
    public func publish(_ frame: ProjectionVideoFrame) { onFrame?(frame) }
}

/// Bridge full snapshots from legacy touch providers to a phase-based port.
/// The caller serializes access and creates one bridge per source/session.
public final class ProjectionTouchSnapshotBridge: ProjectionTouchSinkPort {
    private var held: [ProjectionTouchContact] = []
    private let onSnapshot: ([ProjectionTouchContact]) -> Void

    public init(onSnapshot: @escaping ([ProjectionTouchContact]) -> Void) {
        self.onSnapshot = onSnapshot
    }

    /// Replaces a complete snapshot; sends explicit release events before the
    /// active contacts in their original order. Duplicate IDs are rejected.
    @discardableResult public func replaceSnapshot(_ snapshot: [ProjectionTouchContact]) -> Bool {
        let ids = Set(snapshot.map(\.contactID))
        guard ids.count == snapshot.count else { return false }
        let previous = Set(held.map(\.contactID))
        let ended = held.filter { !ids.contains($0.contactID) }.compactMap {
            ProjectionTouchContact(contactID: $0.contactID, x: $0.x, y: $0.y, phase: .ended)
        }
        let active = snapshot.compactMap {
            ProjectionTouchContact(contactID: $0.contactID, x: $0.x, y: $0.y,
                                   phase: previous.contains($0.contactID) ? .moved : .began)
        }
        sendTouches(ended + active)
        return true
    }

    /// Accepts a batch of phase events, retaining any contacts not mentioned.
    /// Full snapshots list all held contacts, so their order is preserved.
    public func sendTouches(_ contacts: [ProjectionTouchContact]) {
        // A phase batch represents one update per contact. Reject ambiguous batches
        // atomically so a duplicate ID cannot overwrite or release another phase
        // from the same input sample.
        let mentioned = Set(contacts.map(\.contactID))
        guard mentioned.count == contacts.count else { return }
        var next = held.filter { !mentioned.contains($0.contactID) }
        for contact in contacts {
            next.removeAll { $0.contactID == contact.contactID }
            if contact.phase == .began || contact.phase == .moved { next.append(contact) }
        }
        held = next
        onSnapshot(held)
    }

    /// Legacy fallback may receive IDs outside the contract. Forget tracking
    /// without emitting an extra release; the host will forward the original batch.
    public func reset() { held.removeAll() }
}

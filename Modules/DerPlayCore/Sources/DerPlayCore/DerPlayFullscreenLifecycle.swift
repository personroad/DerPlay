// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Owns the native transition tokens, not the upstream video surface or session.
/// A delayed completion must match the current token before changing state.
public struct DerPlayFullscreenLifecycle {
    public init() {}
    public private(set) var entryID: UUID?
    public private(set) var exitID: UUID?
    public private(set) var stopPending = false
    public private(set) var geometryID: UUID?
    public var isTransitioning: Bool { entryID != nil || exitID != nil }
    public var isGeometryStable: Bool { !isTransitioning && geometryID == nil && !stopPending }

    public mutating func beginEntry() -> UUID {
        let id = UUID(); entryID = id; stopPending = false; return id
    }
    public mutating func finishEntry(_ id: UUID) -> Bool {
        guard entryID == id else { return false }; entryID = nil; return true
    }
    public mutating func beginExit() -> UUID? {
        guard entryID == nil, exitID == nil else { return nil }; let id = UUID(); exitID = id; return id
    }
    public mutating func cancelExit(_ id: UUID) -> Bool {
        guard exitID == id else { return false }; exitID = nil; return true
    }
    public mutating func deferStopIfTransitioning() -> Bool {
        guard isTransitioning else { return false }; stopPending = true; return true
    }
    public mutating func beginGeometry() -> UUID { let id = UUID(); geometryID = id; return id }
    public mutating func finishGeometry(_ id: UUID) -> Bool {
        guard geometryID == id else { return false }; geometryID = nil; return true
    }
    public mutating func resetNative() { entryID = nil; exitID = nil; stopPending = false }
    public mutating func resetGeometry() { geometryID = nil }
}

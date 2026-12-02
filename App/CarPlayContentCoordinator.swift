// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Detached receiver-side coordination. Callers serialize access and provide verified
/// data and actual surface readiness. This is not a transport or a live compositor.
struct CarPlayContentCoordinator {
    typealias Geometry = CarPlayGeometrySession
    enum Payload: Equatable {
        case mainVideo, batteryBMS
        case music(CarPlayMusicCardState)
        case phone(CarPlayPhoneCardState)
        case navigation(CarPlayNavigationCardState)
    }
    struct VisiblePane: Equatable {
        let entry: Geometry.LayerPlan.Entry
        let payload: Payload
    }
    private(set) var generation: UUID?
    private var plan: Geometry.LayerPlan?
    private var music = CarPlayMediaMetadataSession()
    private var phone = CarPlayPhoneSession()
    private var navigation = CarPlayNavigationSession()
    private var musicRevision: UInt64?
    private var phoneRevision: UInt64?
    private var navigationRevision: UInt64?
    private var surfaceRevision: UInt64?
    private var mainReady = false
    private var batteryReady = false

    /// Freeze explicit layout at session start. Missing/invalid layout never infers placement.
    mutating func start(display: Geometry.G.Rect, panes: Geometry.PanePreferences?) -> UUID {
        stop()
        let token = UUID()
        generation = token
        plan = panes.flatMap { Geometry.LayerPlan.make(display: display, panes: $0) }
        _ = music.start(); _ = phone.start(); _ = navigation.start()
        return token
    }
    mutating func stop() {
        generation = nil; plan = nil
        music.stop(); phone.stop(); navigation.stop()
        musicRevision = nil; phoneRevision = nil; navigationRevision = nil; surfaceRevision = nil
        mainReady = false; batteryReady = false
    }
    private func newer(_ revision: UInt64, than previous: UInt64?) -> Bool {
        previous.map { revision > $0 } ?? true
    }
    @discardableResult
    mutating func replaceMusic(_ value: CarPlayMediaMetadata?, generation token: UUID, revision: UInt64) -> Bool {
        guard generation == token, newer(revision, than: musicRevision), let inner = music.generation,
              music.replace(value, generation: inner) else { return false }
        musicRevision = revision; return true
    }
    @discardableResult
    mutating func replacePhone(_ value: CarPlayPhoneMetadata?, generation token: UUID, revision: UInt64) -> Bool {
        guard generation == token, newer(revision, than: phoneRevision), let inner = phone.generation,
              phone.replace(value, generation: inner) else { return false }
        phoneRevision = revision; return true
    }
    @discardableResult
    mutating func replaceNavigation(_ value: CarPlayNavigationMetadata?, generation token: UUID, revision: UInt64) -> Bool {
        guard generation == token, newer(revision, than: navigationRevision), let inner = navigation.generation,
              navigation.replace(value, generation: inner) else { return false }
        navigationRevision = revision; return true
    }
    @discardableResult
    mutating func replaceSurfaceReadiness(main: Bool, battery: Bool, generation token: UUID, revision: UInt64) -> Bool {
        guard generation == token, newer(revision, than: surfaceRevision) else { return false }
        mainReady = main; batteryReady = battery; surfaceRevision = revision; return true
    }
    /// Frozen layout, available only to the current generation.
    func layout(generation token: UUID) -> Geometry.LayerPlan? {
        generation == token ? plan : nil
    }
    /// Only explicitly configured, ready, supported panes. Read-only cards require
    /// passthrough; unsupported touch behavior is not silently rewritten. No HID plan.
    func visiblePanes(generation token: UUID) -> [VisiblePane] {
        guard generation == token, let plan else { return [] }
        return plan.backToFront.compactMap { entry in
            let payload: Payload?
            switch entry.content {
            case .carPlayMain:
                payload = mainReady && entry.layer.touch == .receive ? .mainVideo : nil
            case .batteryBMS:
                payload = batteryReady && entry.layer.touch == .passthrough ? .batteryBMS : nil
            case .music:
                payload = entry.layer.touch == .passthrough ? music.generation.flatMap { CarPlayMusicCardState.resolve(music, generation: $0) }.map(Payload.music) : nil
            case .phone:
                payload = entry.layer.touch == .passthrough ? phone.generation.flatMap { CarPlayPhoneCardState.resolve(phone, generation: $0) }.map(Payload.phone) : nil
            case .navigationGuidance:
                payload = entry.layer.touch == .passthrough ? navigation.generation.flatMap { CarPlayNavigationCardState.resolve(navigation, generation: $0) }.map(Payload.navigation) : nil
            default: payload = nil
            }
            return payload.map { VisiblePane(entry: entry, payload: $0) }
        }
    }
}

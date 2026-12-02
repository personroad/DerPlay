import Foundation

/// Receiver presentation contract only. These cases are not Apple wire values.
struct CarPlayNavigationMetadata: Equatable {
    enum Maneuver: String, CaseIterable { case straight, left, right, slightLeft, slightRight, uTurn, arrive }
    let maneuver: Maneuver?
    /// Distance to the next maneuver, not total route distance.
    let distanceMeters: Double?
    let roadName: String?
    /// Estimated destination arrival, as an absolute instant.
    let arrivalTime: Date?

    var isValid: Bool {
        if let distanceMeters, !distanceMeters.isFinite || distanceMeters < 0 { return false }
        if let arrivalTime, !arrivalTime.timeIntervalSinceReferenceDate.isFinite { return false }
        if let roadName {
            guard !roadName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  roadName.utf8.count <= 4096,
                  !roadName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        }
        return true
    }
}

/// Full snapshots, not patches. A verified producer must clear on route end and order updates.
struct CarPlayNavigationSession {
    private(set) var generation: UUID?
    private(set) var snapshot: CarPlayNavigationMetadata?
    mutating func start() -> UUID {
        let token = UUID(); generation = token; snapshot = nil; return token
    }
    mutating func stop() { generation = nil; snapshot = nil }
    @discardableResult
    mutating func replace(_ value: CarPlayNavigationMetadata?, generation token: UUID) -> Bool {
        guard generation == token, value?.isValid ?? true else { return false }
        snapshot = value
        return true
    }
}

struct CarPlayNavigationCardState: Equatable {
    let metadata: CarPlayNavigationMetadata
    static func resolve(_ session: CarPlayNavigationSession, generation: UUID) -> Self? {
        guard session.generation == generation, let value = session.snapshot, value.isValid,
              value.maneuver != nil || value.distanceMeters != nil || value.roadName != nil || value.arrivalTime != nil else { return nil }
        return Self(metadata: value)
    }
}

#if canImport(UIKit)
import UIKit

/// Detached read-only guidance view. No map stream, location access or routing engine.
@MainActor
final class CarPlayNavigationCardView: UIView {
    private let direction = UILabel()
    private let distance = UILabel()
    private let road = UILabel()
    private let arrival = UILabel()
    private let measurement = MeasurementFormatter()
    private let clock = DateFormatter()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .secondarySystemBackground
        measurement.unitOptions = .naturalScale
        measurement.numberFormatter.maximumFractionDigits = 1
        clock.dateStyle = .short
        clock.timeStyle = .short
        let labels = [direction, distance, road, arrival]
        for label in labels {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.font = .preferredFont(forTextStyle: .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .label
        }
        direction.font = .preferredFont(forTextStyle: .headline)
        let stack = UIStackView(arrangedSubviews: labels)
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        clear()
    }
    required init?(coder: NSCoder) { return nil }

    func update(session: CarPlayNavigationSession, generation: UUID) {
        render(CarPlayNavigationCardState.resolve(session, generation: generation))
    }
    func render(_ state: CarPlayNavigationCardState?) {
        guard let state else { clear(); return }
        let value = state.metadata
        let text: String?
        switch value.maneuver {
        case .straight?: text = NSLocalizedString("Continue straight", comment: "Navigation guidance")
        case .left?: text = NSLocalizedString("Turn left", comment: "Navigation guidance")
        case .right?: text = NSLocalizedString("Turn right", comment: "Navigation guidance")
        case .slightLeft?: text = NSLocalizedString("Bear left", comment: "Navigation guidance")
        case .slightRight?: text = NSLocalizedString("Bear right", comment: "Navigation guidance")
        case .uTurn?: text = NSLocalizedString("Make a U-turn", comment: "Navigation guidance")
        case .arrive?: text = NSLocalizedString("Arrive at destination", comment: "Navigation guidance")
        case nil: text = nil
        }
        set(direction, text)
        set(distance, value.distanceMeters.map { measurement.string(from: Measurement(value: $0, unit: UnitLength.meters)) })
        set(road, value.roadName)
        set(arrival, value.arrivalTime.map { String(format: NSLocalizedString("ETA %@", comment: "Navigation estimated arrival"), clock.string(from: $0)) })
        isHidden = false
    }
    func clear() {
        for label in [direction, distance, road, arrival] { set(label, nil) }
        isHidden = true
    }
    private func set(_ label: UILabel, _ text: String?) {
        label.text = text
        label.isHidden = text == nil
    }
}
#endif

import Foundation

/// Local presentation contract for a single explicitly selected call, not a wire schema.
/// Unknown values remain nil. No call selection, contact lookup or persistence is performed.
struct CarPlayPhoneMetadata: Equatable {
    enum Status: String { case incoming, outgoing, connected, held, ended }
    let displayName: String?
    let number: String?
    let status: Status?

    var isValid: Bool {
        [displayName, number].allSatisfy { value in
            guard let value else { return true }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && value.utf8.count <= 4096
                && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
    }
}

/// In-memory, session-scoped state. A future verified decoder must own the lifecycle.
struct CarPlayPhoneSession {
    private(set) var generation: UUID?
    private(set) var snapshot: CarPlayPhoneMetadata?
    mutating func start() -> UUID {
        let token = UUID(); generation = token; snapshot = nil; return token
    }
    mutating func stop() { generation = nil; snapshot = nil }
    @discardableResult
    mutating func replace(_ value: CarPlayPhoneMetadata?, generation token: UUID) -> Bool {
        guard generation == token, value?.isValid ?? true else { return false }
        // Ended calls are not retained in the display state.
        snapshot = value?.status == .ended ? nil : value
        return true
    }
}

struct CarPlayPhoneCardState: Equatable {
    let displayName: String?
    let number: String?
    let status: CarPlayPhoneMetadata.Status?

    static func resolve(_ session: CarPlayPhoneSession, generation: UUID, showNumber: Bool = false) -> Self? {
        guard session.generation == generation, let value = session.snapshot, value.isValid,
              value.status != .ended else { return nil }
        let number = showNumber ? value.number : nil
        guard value.displayName != nil || number != nil || value.status != nil else { return nil }
        return Self(displayName: value.displayName, number: number, status: value.status)
    }
}

#if canImport(UIKit)
import UIKit

/// Detached read-only receiver view. The compositor must explicitly update and clear it.
@MainActor
final class CarPlayPhoneCardView: UIView {
    private let nameLabel = UILabel()
    private let numberLabel = UILabel()
    private let statusLabel = UILabel()
    private var rendered: CarPlayPhoneCardState?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .secondarySystemBackground
        let labels = [nameLabel, numberLabel, statusLabel]
        for label in labels {
            label.numberOfLines = 1
            label.lineBreakMode = .byTruncatingTail
            label.font = .preferredFont(forTextStyle: .caption1)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .label
        }
        nameLabel.font = .preferredFont(forTextStyle: .headline)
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

    func update(session: CarPlayPhoneSession, generation: UUID, showNumber: Bool = false) {
        render(CarPlayPhoneCardState.resolve(session, generation: generation, showNumber: showNumber))
    }
    func render(_ state: CarPlayPhoneCardState?) {
        guard let state else { clear(); return }
        guard state != rendered else { return }
        rendered = state
        set(nameLabel, state.displayName)
        set(numberLabel, state.number)
        let status: String?
        switch state.status {
        case .incoming?: status = NSLocalizedString("Incoming call", comment: "CarPlay phone status")
        case .outgoing?: status = NSLocalizedString("Outgoing call", comment: "CarPlay phone status")
        case .connected?: status = NSLocalizedString("Call connected", comment: "CarPlay phone status")
        case .held?: status = NSLocalizedString("Call on hold", comment: "CarPlay phone status")
        case .ended?, nil: status = nil
        }
        set(statusLabel, status)
        isHidden = false
    }
    func clear() {
        rendered = nil
        for label in [nameLabel, numberLabel, statusLabel] { set(label, nil) }
        isHidden = true
    }
    private func set(_ label: UILabel, _ text: String?) {
        label.text = text
        label.isHidden = text == nil
    }
}
#endif

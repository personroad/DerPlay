import UIKit

// Prior DerPlay read-only card, independent of the discarded layout renderer.
final class DerPlayVehicleInformationCard: UIView {
    private let title = UILabel()
    private let profile = UILabel()
    private let pairing = UILabel()
    private let status = UILabel()
    private let unavailable = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = 12
        clipsToBounds = true
        title.text = CWL("车辆信息")
        unavailable.text = CWL("暂无实时车辆遥测数据")
        for label in [title, profile, pairing, status, unavailable] {
            label.font = .preferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.lineBreakMode = .byWordWrapping
            label.numberOfLines = 0
        }
        title.font = .preferredFont(forTextStyle: .headline)
        title.textColor = .label
        profile.textColor = .label
        pairing.textColor = .secondaryLabel
        status.textColor = .secondaryLabel
        unavailable.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [title, profile, pairing, status, unavailable])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        update(profileName: nil, pairedName: nil, sessionTitle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(profileName: String?, pairedName: String?, sessionTitle: String?) {
        profile.text = profileName.map { CWL("所选车型：{1}", [$0]) } ?? CWL("未选择仪表车型")
        pairing.isHidden = pairedName == nil
        pairing.text = pairedName.map { CWL("已配对：{1}", [$0]) }
        status.isHidden = pairedName == nil || sessionTitle == nil
        status.text = sessionTitle
    }
}

// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Preview-only pixel geometry. No protocol, stream or touch routing effects.
enum CarPlayPaneLayoutEditor {
    typealias Rect = CarPlayDisplayGeometry.Rect
    enum Operation { case move, resize }
    static func adjusted(_ region: Rect, in display: Rect, dx: Double, dy: Double, operation: Operation) -> Rect? {
        guard display.contains(region), dx.isFinite, dy.isFinite else { return nil }
        // Bound before converting to Int, including extreme gesture values.
        let x = Int(max(-16384, min(16384, dx)).rounded())
        let y = Int(max(-16384, min(16384, dy)).rounded())
        switch operation {
        case .move:
            return .init(x: max(display.x, min(display.x + display.width - region.width, region.x + x)),
                         y: max(display.y, min(display.y + display.height - region.height, region.y + y)),
                         width: region.width, height: region.height)
        case .resize:
            return .init(x: region.x, y: region.y,
                         width: max(1, min(display.x + display.width - region.x, region.width + x)),
                         height: max(1, min(display.y + display.height - region.y, region.height + y)))
        }
    }
    static func scale(display: Rect, width: Double, height: Double) -> Double? {
        guard display.valid, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let s = min(width / Double(display.width), height / Double(display.height))
        return s.isFinite && s > 0 ? s : nil
    }
}

#if canImport(UIKit)
import UIKit

final class CarPlayPanePreviewController: UIViewController {
    typealias S = CarPlayGeometrySession
    typealias R = CarPlayDisplayGeometry.Rect
    private let display: R
    private let item: S.PaneItem
    private let others: [S.PaneItem]
    private let commit: (R?) -> Bool
    private var draft: R?
    private var anchor: R?
    private var gestureScale: Double?
    private let canvas = UIView()
    private let coordinates = UILabel()
    private let operation = UISegmentedControl(items: ["移动", "调整宽高"])

    init(display: R, item: S.PaneItem, others: [S.PaneItem], commit: @escaping (R?) -> Bool) {
        self.display = display; self.item = item; self.others = others
        self.draft = item.region; self.commit = commit
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { return nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = item.content.rawValue
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(save))
        let info = UILabel()
        info.text = "布局预览 · \(display.width) × \(display.height) px\n仅编辑选中区域；拖动画布可移动或调整右下角。其他区域仅供参考。"
        info.numberOfLines = 0; info.font = .preferredFont(forTextStyle: .footnote)
        coordinates.numberOfLines = 0; coordinates.font = .preferredFont(forTextStyle: .body)
        operation.selectedSegmentIndex = 0
        let full = UIButton(type: .system); full.setTitle("设为完整画布", for: .normal); full.addTarget(self, action: #selector(fillCanvas), for: .touchUpInside)
        let clear = UIButton(type: .system); clear.setTitle("清除区域", for: .normal); clear.addTarget(self, action: #selector(clearRegion), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [full, clear]); buttons.distribution = .fillEqually
        canvas.backgroundColor = .secondarySystemBackground; canvas.clipsToBounds = true
        canvas.accessibilityLabel = "区域预览；精确输入请返回区域设置"
        let canvasPan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        canvas.addGestureRecognizer(canvasPan)
        let stack = UIStackView(arrangedSubviews: [info, canvas, coordinates, operation, buttons]); stack.axis = .vertical; stack.spacing = 12
        let scroll = UIScrollView(); scroll.panGestureRecognizer.require(toFail: canvasPan); view.addSubview(scroll); scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32), canvas.heightAnchor.constraint(equalToConstant: 240)
        ])
        redraw()
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); redraw() }
    private func scale() -> Double? { CarPlayPaneLayoutEditor.scale(display: display, width: Double(canvas.bounds.width), height: Double(canvas.bounds.height)) }
    private func redraw() {
        coordinates.text = draft.map { "x: \($0.x)  y: \($0.y)  宽: \($0.width)  高: \($0.height) px" } ?? "未绑定 · 可先设为完整画布"
        canvas.subviews.forEach { $0.removeFromSuperview() }
        guard let s = scale() else { return }
        let factor = CGFloat(s)
        let ox = (canvas.bounds.width - CGFloat(display.width) * factor) / 2
        let oy = (canvas.bounds.height - CGFloat(display.height) * factor) / 2
        func frame(_ r: R) -> CGRect { CGRect(x: ox + CGFloat(r.x - display.x) * factor, y: oy + CGFloat(r.y - display.y) * factor, width: CGFloat(r.width) * factor, height: CGFloat(r.height) * factor) }
        let background = UIView(frame: frame(display)); background.backgroundColor = .tertiarySystemBackground; background.isUserInteractionEnabled = false; canvas.addSubview(background)
        func draw(_ r: R, name: String, selected: Bool) {
            guard display.contains(r) else { return }
            let label = UILabel(frame: frame(r)); label.text = name; label.textAlignment = .center; label.numberOfLines = 1; label.adjustsFontSizeToFitWidth = true
            label.font = .systemFont(ofSize: 12); label.clipsToBounds = true; label.isUserInteractionEnabled = false
            label.backgroundColor = (selected ? UIColor.systemOrange : UIColor.systemBlue).withAlphaComponent(selected ? 0.65 : 0.25)
            label.layer.borderColor = (selected ? UIColor.systemOrange : UIColor.systemBlue).cgColor; label.layer.borderWidth = selected ? 2 : 1
            canvas.addSubview(label)
        }
        for other in others where other.content != item.content { if let r = other.region { draw(r, name: other.content.rawValue, selected: false) } }
        if let draft { draw(draft, name: item.content.rawValue, selected: true) }
    }
    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: anchor = draft; gestureScale = scale()
        case .changed, .ended:
            if let anchor, let s = gestureScale {
                let delta = gesture.translation(in: canvas)
                draft = CarPlayPaneLayoutEditor.adjusted(anchor, in: display, dx: Double(delta.x) / s, dy: Double(delta.y) / s, operation: operation.selectedSegmentIndex == 0 ? .move : .resize)
                redraw()
            }
            if gesture.state == .ended { anchor = nil; gestureScale = nil }
        case .cancelled, .failed: if let anchor { draft = anchor }; anchor = nil; gestureScale = nil; redraw()
        default: break
        }
    }
    @objc private func fillCanvas() { draft = display; redraw() }
    @objc private func clearRegion() { draft = nil; redraw() }
    @objc private func cancel() { dismiss(animated: true) }
    @objc private func save() {
        if commit(draft) { dismiss(animated: true); return }
        let alert = UIAlertController(title: "无法保存", message: "模式、连接或配置已变化，或区域无效。原配置未修改。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default)); present(alert, animated: true)
    }
}
#endif

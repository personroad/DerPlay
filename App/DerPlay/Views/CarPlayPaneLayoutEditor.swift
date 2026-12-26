// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Preview-only pixel geometry. No protocol, stream or touch routing effects.
enum CarPlayPaneLayoutEditor {
    typealias Rect = CarPlayDisplayGeometry.Rect
    enum Operation { case move, resize }
    /// Freeze the gesture's coordinate system and operation at begin; an
    /// intervening rotation/layout change must not commit a distorted region.
    struct Drag {
        let anchor: Rect
        let scale: Double
        let operation: Operation
        func region(in display: Rect, dx: Double, dy: Double, currentScale: Double) -> Rect? {
            guard scale.isFinite, scale > 0, currentScale == scale else { return nil }
            return CarPlayPaneLayoutEditor.adjusted(anchor, in: display, dx: dx / scale, dy: dy / scale, operation: operation)
        }
    }
    /// A bounded draft-only undo stack. A nil region is a valid unbound state.
    /// A completed gesture is one edit, regardless of how many events arrived.
    struct EditHistory {
        private static let capacity = 50
        private var past: [Rect?] = []
        private var future: [Rect?] = []
        var canUndo: Bool { !past.isEmpty }
        var canRedo: Bool { !future.isEmpty }
        mutating func record(from previous: Rect?, to next: Rect?) {
            guard previous != next else { return }
            past.append(previous)
            if past.count > Self.capacity { past.removeFirst(past.count - Self.capacity) }
            future.removeAll()
        }
        mutating func undo(_ current: Rect?) -> Rect? {
            guard !past.isEmpty else { return current }
            future.append(current)
            return past.removeLast()
        }
        mutating func redo(_ current: Rect?) -> Rect? {
            guard !future.isEmpty else { return current }
            past.append(current)
            return future.removeLast()
        }
    }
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
    enum Alignment: CaseIterable { case left, horizontalCenter, right, top, verticalCenter, bottom }
    /// Pixel-exact alignment without resizing or moving any other pane.
    static func aligned(_ region: Rect, in display: Rect, to alignment: Alignment) -> Rect? {
        guard display.contains(region) else { return nil }
        var x = region.x, y = region.y
        switch alignment {
        case .left: x = display.x
        case .horizontalCenter: x = display.x + (display.width - region.width) / 2
        case .right: x = display.x + display.width - region.width
        case .top: y = display.y
        case .verticalCenter: y = display.y + (display.height - region.height) / 2
        case .bottom: y = display.y + display.height - region.height
        }
        return .init(x: x, y: y, width: region.width, height: region.height)
    }
    enum Partition: CaseIterable { case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight }
    /// Half/quadrant presets tile the pixel canvas without rounding gaps. Only the
    /// selected draft is changed; the caller still validates the saved layout.
    static func partition(in display: Rect, preset: Partition) -> Rect? {
        guard display.valid else { return nil }
        let w = display.width / 2, h = display.height / 2
        let rightWidth = display.width - w, bottomHeight = display.height - h
        let x = display.x, y = display.y
        let r: Rect
        switch preset {
        case .left: r = .init(x: x, y: y, width: w, height: display.height)
        case .right: r = .init(x: x + w, y: y, width: rightWidth, height: display.height)
        case .top: r = .init(x: x, y: y, width: display.width, height: h)
        case .bottom: r = .init(x: x, y: y + h, width: display.width, height: bottomHeight)
        case .topLeft: r = .init(x: x, y: y, width: w, height: h)
        case .topRight: r = .init(x: x + w, y: y, width: rightWidth, height: h)
        case .bottomLeft: r = .init(x: x, y: y + h, width: w, height: bottomHeight)
        case .bottomRight: r = .init(x: x + w, y: y + h, width: rightWidth, height: bottomHeight)
        }
        // A one-pixel dimension cannot be split into two nonempty panes.
        switch preset {
        case .left, .right: guard w > 0 else { return nil }
        case .top, .bottom: guard h > 0 else { return nil }
        default: guard w > 0, h > 0 else { return nil }
        }
        return display.contains(r) ? r : nil
    }
    /// Only a touch on the selected draft may start an edit. Letterbox space,
    /// other panes and unbound drafts remain available to the scroll view.
    static func canBeginDrag(region: Rect?, in display: Rect, canvasWidth: Double,
                             canvasHeight: Double, x: Double, y: Double) -> Bool {
        guard let region, display.contains(region), x.isFinite, y.isFinite,
              let s = scale(display: display, width: canvasWidth, height: canvasHeight) else { return false }
        let left = (canvasWidth - Double(display.width) * s) / 2 + Double(region.x - display.x) * s
        let top = (canvasHeight - Double(display.height) * s) / 2 + Double(region.y - display.y) * s
        let right = left + Double(region.width) * s
        let bottom = top + Double(region.height) * s
        return x >= left && x < right && y >= top && y < bottom
    }
    static func scale(display: Rect, width: Double, height: Double) -> Double? {
        guard display.valid, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let s = min(width / Double(display.width), height / Double(display.height))
        return s.isFinite && s > 0 ? s : nil
    }
}

#if canImport(UIKit)
import UIKit

final class CarPlayPanePreviewController: UIViewController, UIGestureRecognizerDelegate {
    typealias R = CarPlayDisplayGeometry.Rect
    private let display: R
    private let regionTitle: String
    private let others: [(String, R)]
    private let commit: (R?) -> Bool
    private let physicalLayout: Bool
    private var draft: R?
    private var editHistory = CarPlayPaneLayoutEditor.EditHistory()
    private let undoButton = UIButton(type: .system)
    private let redoButton = UIButton(type: .system)
    private var alignmentButtons: [UIButton] = []
    private var partitionButtons: [(UIButton, CarPlayPaneLayoutEditor.Partition)] = []
    private var drag: CarPlayPaneLayoutEditor.Drag?
    private var dragCanvasSize: CGSize?
    private let canvas = UIView()
    private let coordinates = UILabel()
    private let operation = UISegmentedControl(items: ["移动", "调整宽高"])

    init(display: R, title: String, region: R?, others: [(String, R)], physicalLayout: Bool = false, commit: @escaping (R?) -> Bool) {
        self.display = display
        self.regionTitle = title; self.others = others
        self.draft = region; self.commit = commit; self.physicalLayout = physicalLayout
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { return nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = regionTitle
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(save))
        let info = UILabel()
        info.text = "布局预览 · \(display.width) × \(display.height) px\n仅编辑选中区域；拖动画布可移动或调整右下角。其他区域仅供参考。" + (physicalLayout ? "本机物理像素草稿，最终保存时校验区域互不重叠；运行时仍须落在实测安全区。" : "View Area 须可精确映射为偶数像素；独立 Safe Area 至少 320×320。手动改变区域会退出共享壁纸预设。")
        info.numberOfLines = 0; info.font = .preferredFont(forTextStyle: .footnote)
        coordinates.numberOfLines = 0; coordinates.font = .preferredFont(forTextStyle: .body)
        operation.selectedSegmentIndex = 0
        let full = UIButton(type: .system); full.setTitle(CWL("填满当前编辑范围"), for: .normal); full.addTarget(self, action: #selector(fillCanvas), for: .touchUpInside)
        let clear = UIButton(type: .system); clear.setTitle("恢复自动", for: .normal); clear.addTarget(self, action: #selector(clearRegion), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [full, clear]); buttons.distribution = .fillEqually
        // Native one-pixel actions complement dragging and remain accessible to
        // VoiceOver and Switch Control users without a precision pan gesture.
        let nudges = [("←", "向左一像素", -1.0, 0.0), ("→", "向右一像素", 1.0, 0.0),
                      ("↑", "向上一像素", 0.0, -1.0), ("↓", "向下一像素", 0.0, 1.0)].map { symbol, label, dx, dy in
            let button = UIButton(type: .system)
            button.setTitle(symbol, for: .normal); button.accessibilityLabel = label
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.nudge(dx: dx, dy: dy) }, for: .touchUpInside)
            return button
        }
        undoButton.setTitle("撤销", for: .normal); undoButton.addTarget(self, action: #selector(undoEdit), for: .touchUpInside)
        redoButton.setTitle("重做", for: .normal); redoButton.addTarget(self, action: #selector(redoEdit), for: .touchUpInside)
        for button in [undoButton, redoButton] { button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true }
        let historyRow = UIStackView(arrangedSubviews: [undoButton, redoButton]); historyRow.distribution = .fillEqually
        let nudgeRow = UIStackView(arrangedSubviews: nudges); nudgeRow.distribution = .fillEqually
        let nudgeInfo = UILabel(); nudgeInfo.text = "方向键逐像素微调：移动位置，或减小/增大宽高"; nudgeInfo.numberOfLines = 0; nudgeInfo.font = .preferredFont(forTextStyle: .footnote)
        let alignmentActions: [(String, CarPlayPaneLayoutEditor.Alignment)] = [
            ("左对齐", .left), ("水平居中", .horizontalCenter), ("右对齐", .right),
            ("上对齐", .top), ("垂直居中", .verticalCenter), ("下对齐", .bottom)
        ]
        alignmentButtons = alignmentActions.map { title, alignment in
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.align(to: alignment) }, for: .touchUpInside)
            return button
        }
        let horizontalAlignment = UIStackView(arrangedSubviews: Array(alignmentButtons.prefix(3)))
        let verticalAlignment = UIStackView(arrangedSubviews: Array(alignmentButtons.suffix(3)))
        horizontalAlignment.distribution = .fillEqually; verticalAlignment.distribution = .fillEqually
        let presets: [(String, CarPlayPaneLayoutEditor.Partition)] = [
            ("左半", .left), ("右半", .right), ("上半", .top), ("下半", .bottom),
            ("左上", .topLeft), ("右上", .topRight), ("左下", .bottomLeft), ("右下", .bottomRight)
        ]
        partitionButtons = presets.map { title, preset in
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.applyPartition(preset) }, for: .touchUpInside)
            return (button, preset)
        }
        let halves = UIStackView(arrangedSubviews: partitionButtons.prefix(4).map { $0.0 })
        let quarters = UIStackView(arrangedSubviews: partitionButtons.suffix(4).map { $0.0 })
        halves.distribution = .fillEqually; quarters.distribution = .fillEqually
        let presetInfo = UILabel(); presetInfo.text = "快速分区：仅修改当前区域，其他区域不变；保存时仍检查布局。"; presetInfo.numberOfLines = 0; presetInfo.font = .preferredFont(forTextStyle: .footnote)
        canvas.backgroundColor = .secondarySystemBackground; canvas.clipsToBounds = true
        canvas.accessibilityLabel = "区域预览；精确输入请返回区域设置"
        let canvasPan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        canvasPan.maximumNumberOfTouches = 1
        canvasPan.delegate = self
        canvas.addGestureRecognizer(canvasPan)
        let stack = UIStackView(arrangedSubviews: [info, canvas, coordinates, operation, nudgeInfo, nudgeRow, horizontalAlignment, verticalAlignment, presetInfo, halves, quarters, historyRow, buttons]); stack.axis = .vertical; stack.spacing = 12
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
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if drag != nil, dragCanvasSize != canvas.bounds.size { cancelDrag() }
        else { redraw() }
    }
    private func scale() -> Double? { CarPlayPaneLayoutEditor.scale(display: display, width: Double(canvas.bounds.width), height: Double(canvas.bounds.height)) }
    private func redraw() {
        undoButton.isEnabled = drag == nil && editHistory.canUndo
        redoButton.isEnabled = drag == nil && editHistory.canRedo
        alignmentButtons.forEach { $0.isEnabled = drag == nil && draft != nil }
        partitionButtons.forEach { button, preset in
            button.isEnabled = drag == nil && CarPlayPaneLayoutEditor.partition(in: display, preset: preset) != nil
        }
        navigationItem.rightBarButtonItem?.isEnabled = drag == nil && (draft.map { display.contains($0) } ?? true)
        coordinates.text = draft.map { "x: \($0.x)  y: \($0.y)  宽: \($0.width)  高: \($0.height) px" } ?? "自动 · 可先设为完整画布"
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
        for (name, region) in others { draw(region, name: name, selected: false) }
        if let draft { draw(draft, name: regionTitle, selected: true) }
    }
    private var selectedOperation: CarPlayPaneLayoutEditor.Operation { operation.selectedSegmentIndex == 0 ? .move : .resize }
    private func nudge(dx: Double, dy: Double) {
        guard drag == nil, let draft,
              let next = CarPlayPaneLayoutEditor.adjusted(draft, in: display, dx: dx, dy: dy, operation: selectedOperation) else { return }
        editHistory.record(from: draft, to: next)
        self.draft = next; redraw()
    }
    private func align(to alignment: CarPlayPaneLayoutEditor.Alignment) {
        guard drag == nil, let draft,
              let next = CarPlayPaneLayoutEditor.aligned(draft, in: display, to: alignment) else { return }
        editHistory.record(from: draft, to: next)
        self.draft = next; redraw()
    }
    private func applyPartition(_ preset: CarPlayPaneLayoutEditor.Partition) {
        guard drag == nil, let next = CarPlayPaneLayoutEditor.partition(in: display, preset: preset) else { return }
        editHistory.record(from: draft, to: next)
        draft = next; redraw()
    }
    private func cancelDrag() {
        if let drag { draft = drag.anchor }
        drag = nil; dragCanvasSize = nil; redraw()
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer.view === canvas, drag == nil, draft.map({ display.contains($0) }) == true else { return false }
        let point = touch.location(in: canvas)
        return CarPlayPaneLayoutEditor.canBeginDrag(region: draft, in: display,
            canvasWidth: Double(canvas.bounds.width), canvasHeight: Double(canvas.bounds.height),
            x: Double(point.x), y: Double(point.y))
    }
    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            if let draft, let s = scale() {
                drag = .init(anchor: draft, scale: s, operation: selectedOperation)
                dragCanvasSize = canvas.bounds.size
                redraw()
            }
        case .changed, .ended:
            guard let drag else { return }
            let delta = gesture.translation(in: canvas)
            guard dragCanvasSize == canvas.bounds.size, let s = scale(), let next = drag.region(in: display, dx: Double(delta.x), dy: Double(delta.y), currentScale: s) else {
                cancelDrag(); return
            }
            draft = next; redraw()
            if gesture.state == .ended {
                editHistory.record(from: drag.anchor, to: next)
                self.drag = nil; dragCanvasSize = nil; redraw()
            }
        case .cancelled, .failed: cancelDrag()
        default: break
        }
    }
    @objc private func fillCanvas() { guard drag == nil else { return }; editHistory.record(from: draft, to: display); draft = display; redraw() }
    @objc private func clearRegion() { guard drag == nil else { return }; editHistory.record(from: draft, to: nil); draft = nil; redraw() }
    @objc private func undoEdit() { guard drag == nil else { return }; draft = editHistory.undo(draft); redraw() }
    @objc private func redoEdit() { guard drag == nil else { return }; draft = editHistory.redo(draft); redraw() }
    @objc private func cancel() { dismiss(animated: true) }
    @objc private func save() {
        guard drag == nil, draft.map({ display.contains($0) }) ?? true else { return }
        if commit(draft) { dismiss(animated: true); return }
        let alert = UIAlertController(title: "无法保存", message: "模式、连接或配置已变化，或区域无效。原配置未修改。", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default)); present(alert, animated: true)
    }
}
#endif

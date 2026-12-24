import UIKit

/// The two handles of a selection, over the terminal. Only they take touches.
final class SelectionHandles: UIView {
    /// How far from a handle a finger still takes it.
    private static let reach: CGFloat = 24
    private let start = Handle(isStart: true), end = Handle(isStart: false)
    private(set) var isShown = false

    init() {
        super.init(frame: .zero)
        isOpaque = false
        for h in [start, end] { h.alpha = 0; addSubview(h) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not supported") }

    /// What both cover, knobs included.
    var covered: CGRect? {
        let on = [start, end].filter(\.isOn).map(\.frame)
        return on.first.map { on.dropFirst().reduce($0) { $0.union($1) } }
    }

    func show(_ span: SelectionSpan?, in grid: CellGrid?) {
        isShown = span != nil && grid != nil
        start.place(span?.start.flatMap { e in grid?.line(at: e) }, in: bounds)
        end.place(span?.end.flatMap { e in grid?.line(at: e) }, in: bounds)
    }

    func hold(_ side: SelectionSpan.Side?) {
        start.isHeld = side == .start
        end.isHeld = side == .end
    }

    func side(at p: CGPoint) -> SelectionSpan.Side? {
        let near = [(SelectionSpan.Side.start, start), (.end, end)].filter { $0.1.isOn }.map { ($0.0, $0.1.distance(to: p)) }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 <= Self.reach ? $0.0 : nil }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        isShown && side(at: point) != nil ? self : nil
    }
}

/// A line at the edge of a cell, with a knob over it or under it.
private final class Handle: UIView {
    private static let knob: CGFloat = 12, stem: CGFloat = 2
    private let isStart: Bool
    private let line = UIView(), dot = UIView()
    private(set) var isOn = false
    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            animate(0.3, damping: 0.6) { self.dot.transform = self.isHeld ? .init(scaleX: 1.35, y: 1.35) : .identity }
        }
    }

    init(isStart: Bool) {
        self.isStart = isStart
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for v in [line, dot] {
            v.backgroundColor = .label
            // Text and highlight are of the same greys.
            v.layer.shadowColor = UIColor.black.cgColor
            v.layer.shadowOpacity = 0.35
            v.layer.shadowRadius = 1.5
            v.layer.shadowOffset = .zero
            addSubview(v)
        }
        dot.bounds.size = .init(width: Self.knob, height: Self.knob)
        dot.layer.cornerRadius = Self.knob / 2
        line.layer.cornerRadius = Self.stem / 2
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not supported") }

    func distance(to p: CGPoint) -> CGFloat {
        let y = min(max(p.y, center.y - bounds.height / 2), center.y + bounds.height / 2)
        return hypot(p.x - center.x, p.y - y)
    }

    func place(_ l: CGRect?, in room: CGRect) {
        if let l {
            // It goes with the text, so without an animation.
            UIView.performWithoutAnimation {
                let y = isStart ? l.minY - Self.knob + 1 : l.minY
                bounds.size = .init(width: Self.knob, height: l.height + Self.knob - 1)
                center = .init(x: l.minX, y: y + bounds.height / 2)
                line.bounds.size = .init(width: Self.stem, height: l.height)
                line.center = .init(x: Self.knob / 2, y: (isStart ? Self.knob - 1 : 0) + l.height / 2)
                // In the first and the last row the knob would be cut off.
                let at = (isStart ? 0 : l.height - 1) + Self.knob / 2
                dot.center = .init(x: Self.knob / 2, y: min(max(at, room.minY - y + Self.knob / 2), room.maxY - y - Self.knob / 2))
            }
        }
        guard isOn != (l != nil) else { return }
        isOn = l != nil
        if isOn {
            if alpha < 0.01, !UIAccessibility.isReduceMotionEnabled {
                UIView.performWithoutAnimation { transform = .init(scaleX: 0.3, y: 0.3) }
            }
            animate(0.32, damping: 0.62) { self.alpha = 1; self.transform = .identity }
        } else {
            animate(0.18, damping: 1) { self.alpha = 0 }
        }
    }

    private func animate(_ time: TimeInterval, damping: CGFloat, _ change: @escaping () -> Void) {
        let still = UIAccessibility.isReduceMotionEnabled
        UIView.animate(withDuration: still ? 0.15 : time, delay: 0, usingSpringWithDamping: still ? 1 : damping, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction], animations: change)
    }
}

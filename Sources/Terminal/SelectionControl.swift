import UIKit

/// Selecting text with a finger. libghostty has the selection and is told of
/// a mouse; this has the gestures, the handles and when the menu shows.
@MainActor
final class SelectionControl: NSObject {
    private enum Drag {
        /// Pressed and held: whole words.
        case words
        /// A handle, with how far the text is from the finger and the last
        /// place that left something selected.
        case handle(offset: CGSize, last: CellGrid.Edge)
    }
    private unowned let view: TerminalSurfaceView
    let handles = SelectionHandles()
    private let press = UILongPressGestureRecognizer()
    private let feedback = UISelectionFeedbackGenerator()

    private var drag: Drag?
    /// Its finger, whose place in the view changes also when the view moves.
    private weak var finger: UIGestureRecognizer?
    private var began = CGPoint.zero
    /// Rows the history still has to go by.
    private var rest: CGFloat = 0
    private var nudged = false

    private var link: CADisplayLink?
    /// Until when to look every frame. Nothing says that the terminal has
    /// drawn, and output reaches it on another thread.
    private var until: CFTimeInterval = 0
    /// There is a selection, shown or scrolled out of sight.
    private var isActive = false
    private var span: SelectionSpan?
    private var text: String?
    private var lastCheck: CFTimeInterval = 0
    private var missed = 0
    /// Selected so much that it can't be read for every frame.
    private var isLong = false
    /// The menu comes when everything rests.
    private var wantsMenu = false
    private var menuSpan: SelectionSpan?
    var menuIsUp = false

    private var controller: SurfaceController? { view.controller }

    init(view: TerminalSurfaceView) {
        self.view = view
        super.init()
        handles.frame = view.bounds
        handles.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(handles)
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.addTarget(self, action: #selector(handle))
        handles.addGestureRecognizer(press)
    }

    // MARK: - Dragging

    func beginWord(at p: CGPoint, with g: UIGestureRecognizer) {
        guard drag == nil else { return }
        hideMenu()
        start(.words, g, at: p)
        controller?.beginSelection(at: p)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        look()
    }

    @objc private func handle(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            guard drag == nil, let controller, let grid = controller.grid, let span = controller.selection?.span,
                  let side = handles.side(at: g.location(in: handles)), let edge = side == .start ? span.start : span.end else { return }
            hideMenu()
            guard controller.holdSelection(at: side == .start ? .end : .start) else { return }
            controller.dragSelection(to: grid.pointer(at: edge))
            let line = grid.line(at: edge), p = g.location(in: view)
            start(.handle(offset: .init(width: line.midX - p.x, height: line.midY - p.y), last: edge), g, at: p)
            handles.hold(side)
            look()
        case .changed: follow()
        case .ended, .cancelled, .failed: end()
        default: break
        }
    }

    private func start(_ d: Drag, _ g: UIGestureRecognizer, at p: CGPoint) {
        drag = d; finger = g; began = p; rest = 0
        feedback.prepare()
        run()
    }

    /// Takes what is dragged to where the finger is now, and `again` when it
    /// is the text that moved.
    func follow(again: Bool = false) {
        guard let drag, let finger, let controller, let grid = controller.grid else { return }
        let p = finger.location(in: view), was = span
        if again { nudged.toggle() }
        switch drag {
        case .words:
            controller.dragSelection(to: .init(x: p.x + (again && nudged ? 1 : 0), y: p.y))
        case .handle(let offset, let last):
            let edge = grid.edge(at: .init(x: p.x + offset.width, y: p.y + offset.height))
            guard edge != last || again else { return }
            controller.dragSelection(to: grid.pointer(at: edge, nudged: nudged))
            guard controller.hasSelection else {
                // On top of the other one. A single cell stays.
                controller.dragSelection(to: grid.pointer(at: last, nudged: nudged))
                break
            }
            self.drag = .handle(offset: offset, last: edge)
        }
        look()
        if case .handle(_, let at) = self.drag, let span { handles.hold(span.side(at: at, columns: grid.columns)) }
        // Not for what scrolls by: that would be a buzz.
        if span != was, !again { feedback.selectionChanged(); feedback.prepare() }
    }

    func end() {
        guard drag != nil else { return }
        drag = nil; finger = nil
        handles.hold(nil)
        controller?.endSelection()
        text = nil
        look()
        wantsMenu = isActive
        settle()
    }

    // MARK: - From elsewhere

    /// What is selected, or where, may be about to change.
    func touch() {
        if isActive || drag != nil { run() }
    }
    /// Something was selected without a drag.
    func selected() {
        text = nil
        look()
        wantsMenu = true
        run()
    }
    func clear() {
        controller?.clearSelection()
        look()
        hideMenu()
    }
    func scrolled() {
        guard isActive, drag == nil else { return }
        if menuIsUp { hideMenu(); wantsMenu = true }
        run()
    }
    func leave() {
        end()
        hideMenu()
        link?.invalidate(); link = nil
    }
    private func hideMenu() {
        wantsMenu = false
        view.editMenu.dismissMenu()
    }

    // MARK: - Following the terminal

    private func run() {
        until = CACurrentMediaTime() + 0.3
        guard link == nil, view.window != nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if drag != nil {
            scroll(for: min(l.targetTimestamp - l.timestamp, 0.05))
        } else if now >= until {
            settle()
            if now >= until { link?.invalidate(); link = nil }
        } else if isLong {
            handles.show(nil, in: nil)
        } else {
            look()
            if now - lastCheck > 0.3 { check() }
        }
    }

    private func scroll(for time: CFTimeInterval) {
        guard let finger, let grid = controller?.grid else { return }
        let speed: CGFloat = EdgeScroll.speed(at: finger.location(in: view).y, from: began.y, in: view.visible)
        guard speed != 0 else { rest = 0; return look() }
        // What the keyboard pushed out of sight comes before the history.
        let points = speed * CGFloat(time) * grid.cell.height
        rest += CGFloat(view.onDrag?(points) ?? points) / grid.cell.height
        let rows = Int(rest)
        if rows != 0 { rest -= CGFloat(rows); controller?.scroll(rows: -rows) }
        follow(again: true)
    }

    private func settle() {
        look()
        check()
        guard wantsMenu, drag == nil, missed == 0, let span else { return }
        wantsMenu = false
        menuSpan = span
        view.presentSelectionMenu()
    }

    /// Reads where the selection is and puts the handles there.
    private func look() {
        guard let read = controller?.selection else {
            handles.show(nil, in: nil)
            if drag == nil, isActive { hideMenu() }
            isActive = false; span = nil; text = nil; missed = 0; isLong = false
            return
        }
        isActive = true
        span = read.span
        isLong = read.text.utf8.count > 200_000
        handles.show(span, in: controller?.grid)
        if menuIsUp, let menuSpan, menuSpan != span { hideMenu(); wantsMenu = true }
        if text == nil { text = read.text }
    }

    /// Lets go of a selection whose text is gone. Seen twice: a program may
    /// be between erasing it and drawing it again.
    private func check() {
        lastCheck = CACurrentMediaTime()
        guard drag == nil, !isLong, let text, let now = controller?.selectedText, !SelectedText.holds(text, in: now) else { missed = 0; return }
        missed += 1
        if missed > 1 { clear() } else { run() }
    }

    /// What the menu has to stay clear of.
    var covered: CGRect {
        let visible = view.visible
        guard let grid = controller?.grid, let span else { return .init(x: visible.midX, y: visible.midY, width: 0, height: 0) }
        let r = span.rect(in: grid, visible: visible)
        guard let h = handles.covered else { return r }
        return .init(x: r.minX, y: min(r.minY, h.minY), width: r.width, height: max(r.maxY, h.maxY) - min(r.minY, h.minY))
    }
}

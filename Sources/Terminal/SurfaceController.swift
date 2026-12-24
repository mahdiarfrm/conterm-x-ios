import Foundation
import UIKit
import os

/// Owns one `ghostty_surface_t` and the view it renders into.
///
/// The surface is created with libghostty's **external** termio backend, so
/// it has no child process and no pty. Bytes arrive by `write(_:)` and leave
/// through `onWrite`. Everything about resizing, focus and occlusion is the
/// same as the Mac app; everything about where the bytes come from is not.
@MainActor
final class SurfaceController {

    /// Bytes the terminal wants sent to the far end. Called on libghostty's
    /// IO thread, hopped to the main actor before it is delivered.
    var onWrite: ((Data) -> Void)?

    /// The terminal resized. Forward this to the remote pty.
    var onResize: ((_ columns: Int, _ rows: Int) -> Void)?

    /// The remote reported a title (OSC 0/2).
    var onTitle: ((String) -> Void)?

    /// Something was written, typed or scrolled, which may move or end a
    /// selection.
    var onActivity: (() -> Void)?

    private(set) var handle: ghostty_surface_t?
    private unowned let view: TerminalSurfaceView

    /// Guards against pushing an identical size on every layout pass —
    /// `ghostty_surface_set_size` is not free and layout runs constantly.
    private var lastPushedSize: CGSize = .zero
    private var lastPushedScale: CGFloat = 0

    /// The size last sent to the far end, so a layout that doesn't
    /// change the *cell* grid doesn't generate an SSH window-change.
    private var lastReportedGrid: (columns: Int, rows: Int) = (0, 0)

    init(view: TerminalSurfaceView, app: Ghostty.App, fontSize: Float) {
        self.view = view

        var config = ghostty_surface_config_new()
        config.platform_tag = GHOSTTY_PLATFORM_IOS
        config.platform = ghostty_platform_u(
            ios: ghostty_platform_ios_s(
                uiview: Unmanaged.passUnretained(view).toOpaque()))
        config.scale_factor = Double(view.contentScaleFactor)
        config.font_size = fontSize
        config.context = GHOSTTY_SURFACE_CONTEXT_WINDOW

        // The external backend. Without this libghostty tries to spawn
        // /bin/sh on a pty, which on iOS is a NullPty and a process that
        // cannot exist — the surface would render an empty grid forever.
        config.termio_external = true
        config.termio_userdata = Unmanaged.passUnretained(self).toOpaque()
        config.userdata = Unmanaged.passUnretained(self).toOpaque()
        // File-scope functions, not closures: libghostty invokes both from
        // its IO thread, and a closure written here would inherit this
        // type's main-actor isolation and trap on the executor check the
        // first time the far end says anything.
        config.termio_write_cb = ghosttyTermioWrite
        config.termio_resize_cb = ghosttyTermioResize

        guard let handle = ghostty_surface_new(app.handle, &config) else {
            Ghostty.log.error("ghostty_surface_new returned null")
            return
        }
        self.handle = handle
        SurfaceRegistry.shared.register(self, handle: handle)
        // Only a size set by an action outlives a change of the config, which
        // is how light and dark are switched.
        performBindingAction("set_font_size:\(fontSize)")
    }

    func close() {
        guard let handle else { return }
        SurfaceRegistry.shared.unregister(handle: handle)
        ghostty_surface_free(handle)
        self.handle = nil
    }

    // MARK: - Data path

    /// Total bytes handed to libghostty. Distinguishes "nothing was written"
    /// from "it was written and did not render".
    private(set) var bytesWritten = 0

    /// Push bytes from the far end into the terminal.
    func write(_ data: Data) {
        guard let handle, !data.isEmpty else {
            Ghostty.log.error("write dropped: handle=\(self.handle != nil) bytes=\(data.count)")
            return
        }
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            ghostty_surface_write_output(handle, base, raw.count)
        }
        bytesWritten += data.count
        onActivity?()
        Ghostty.log.info("wrote \(data.count)B total=\(self.bytesWritten)")
    }

    /// Read the visible viewport back out of the terminal.
    ///
    /// This is the only way to tell "the bytes never reached the emulator"
    /// apart from "the emulator has them and the renderer isn't drawing" —
    /// two failures that both present as a black rectangle.
    var viewportText: String? {
        guard let handle else { return nil }
        var selection = ghostty_selection_s()
        selection.top_left = ghostty_point_s(
            tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_TOP_LEFT, x: 0, y: 0)
        selection.bottom_right = ghostty_point_s(
            tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0)
        selection.rectangle = false

        var text = ghostty_text_s()
        guard ghostty_surface_read_text(handle, selection, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        guard let ptr = text.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: ptr, count: Int(text.text_len)),
                      as: UTF8.self)
    }

    /// Send text as if typed. Goes out through `onWrite`.
    func send(_ text: String) {
        guard let handle, !text.isEmpty else { return }
        text.withCString { ptr in
            ghostty_surface_text(handle, ptr, UInt(strlen(ptr)))
        }
        onActivity?()
    }

    func send(key: ghostty_input_key_s) {
        guard let handle else { return }
        _ = ghostty_surface_key(handle, key)
        onActivity?()
    }

    /// Paste, with bracketed-paste markers — which is what makes a paste
    /// distinguishable from typing to the program on the far end.
    func paste(_ text: String) {
        send(text)
    }

    /// Type text, one key event per character.
    ///
    /// The distinction this draws is the whole point. `send` is
    /// `ghostty_surface_text`, which is *paste*, and a program that
    /// understands bracketed paste treats what arrives as content rather than
    /// as keystrokes — vim inserts `:wq` into the buffer instead of running
    /// it, and a shell puts a newline into its line editor instead of
    /// submitting. So anything the user typed goes through here, and `paste`
    /// is left for what it says.
    ///
    /// `key.text` carries the character. libghostty on macOS gets that from
    /// the NSEvent; there is no equivalent on iOS, so supplying it explicitly
    /// is both simpler and layout-independent.
    func type(_ text: String, mods: ghostty_input_mods_e = GHOSTTY_MODS_NONE) {
        guard handle != nil else { return }
        for scalar in text.unicodeScalars {
            guard let stroke = TerminalKeyMap.keystroke(for: scalar) else {
                // No key on a US layout produces this — an emoji, an accented
                // character, anything an input method composed. Paste is the
                // honest description of what that is.
                send(String(scalar))
                continue
            }
            var raw = mods.rawValue
            if stroke.shift { raw |= GHOSTTY_MODS_SHIFT.rawValue }
            typeOne(scalar, stroke: stroke, mods: ghostty_input_mods_e(raw))
        }
        onActivity?()
    }

    private func typeOne(_ scalar: UnicodeScalar,
                         stroke: TerminalKeyMap.Keystroke,
                         mods: ghostty_input_mods_e) {
        guard let handle,
              let keycode = TerminalKeyMap.virtualKeyCode(for: stroke.usage) else { return }

        var key = ghostty_input_key_s()
        key.action = GHOSTTY_ACTION_PRESS
        key.mods = mods
        key.consumed_mods = GHOSTTY_MODS_NONE
        key.keycode = UInt32(keycode)
        key.composing = false
        key.unshifted_codepoint = stroke.unshifted.value

        // Return has to reach the far end as CR: a shell's line discipline
        // ignores a bare LF.
        let produced = scalar == "\n" ? "\r" : String(scalar)
        // A Ctrl or Alt chord produces no text of its own; libghostty derives
        // the control byte from the keycode, and passing the letter as well
        // would type it alongside.
        let bare = mods.rawValue & ~GHOSTTY_MODS_SHIFT.rawValue
        if bare != GHOSTTY_MODS_NONE.rawValue {
            key.text = nil
            _ = ghostty_surface_key(handle, key)
            key.action = GHOSTTY_ACTION_RELEASE
            _ = ghostty_surface_key(handle, key)
            return
        }

        produced.withCString { pointer in
            key.text = pointer
            _ = ghostty_surface_key(handle, key)
            key.action = GHOSTTY_ACTION_RELEASE
            key.text = nil
            _ = ghostty_surface_key(handle, key)
        }
    }

    // MARK: - Search

    /// How many matches there are, and which one is selected. Both arrive
    /// asynchronously from libghostty's own search thread, separately, so the
    /// callback takes each independently rather than pretending they are one
    /// update.
    var onSearchCount: ((Int?, Int?) -> Void)?

    /// Trigger a libghostty keybind action by name. The same door the
    /// keyboard shortcuts use, so search behaves identically to the desktop.
    @discardableResult
    func performBindingAction(_ action: String) -> Bool {
        guard let handle else { return false }
        return action.withCString {
            ghostty_surface_binding_action(handle, $0, UInt(strlen($0)))
        }
    }

    /// Start or update the scrollback search.
    ///
    /// The engine runs on libghostty's own search thread and highlights
    /// matches in the renderer — this is the real thing, not a scrape of the
    /// viewport, so it finds text that scrolled off hours ago and is
    /// unaffected by where lines happen to wrap. An empty needle cancels it.
    func search(_ needle: String) {
        performBindingAction("search:\(needle)")
    }

    /// Step the selected match. The renderer scrolls it into view.
    func navigateSearch(next: Bool) {
        performBindingAction(next ? "navigate_search:next" : "navigate_search:previous")
    }

    func endSearch() {
        performBindingAction("search:")
    }

    // MARK: - Selection

    /// Whether the terminal is holding a selection right now.
    var hasSelection: Bool {
        guard let handle else { return false }
        return ghostty_surface_has_selection(handle)
    }

    /// The selected text, or nil when nothing is selected.
    var selectedText: String? {
        guard let handle, ghostty_surface_has_selection(handle) else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(handle, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        guard let ptr = text.text else { return nil }
        return String(decoding: UnsafeRawBufferPointer(start: ptr, count: Int(text.text_len)),
                      as: UTF8.self)
    }

    /// The selected text and where the part of it is that is shown. The span
    /// is nil when none is.
    var selection: (text: String, span: SelectionSpan?)? {
        guard let handle else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(handle, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        let string = text.text.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: Int(text.text_len)), as: UTF8.self) } ?? ""
        let (columns, rows) = gridSize
        guard text.tl_px_x >= 0, columns > 0, rows > 0 else { return (string, nil) }
        let offset = Int(text.offset_start), last = offset + Int(text.offset_len)
        // One that begins above is told as beginning in the first cell. It
        // has more text than there is from that cell on.
        let isAbove = offset == 0 && read(.init(x: 0, y: 0), .init(x: last % columns, y: last / columns)) { $0.text_len } != text.text_len
        return (string, .init(offset: offset, length: Int(text.offset_len), startsAbove: isAbove, columns: columns, rows: rows))
    }

    /// Text between two cells, counted from the first one shown.
    private func read<T>(_ from: Cell, _ to: Cell, _ body: (ghostty_text_s) -> T) -> T? {
        guard let handle else { return nil }
        var s = ghostty_selection_s()
        s.top_left = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(from.x), y: UInt32(from.y))
        s.bottom_right = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(to.x), y: UInt32(to.y))
        s.rectangle = false
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(handle, s, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        return body(text)
    }

    private var left = padding
    /// Where the cells are in the view.
    var grid: CellGrid? {
        guard let handle else { return nil }
        let size = ghostty_surface_size(handle), scale = view.contentScaleFactor
        let cell = CGSize(width: CGFloat(size.cell_width_px) / scale, height: CGFloat(size.cell_height_px) / scale)
        guard cell.width > 0, cell.height > 0, size.columns > 1, size.rows > 0 else { return nil }
        // The lower edge of some row; the space over the first is less than
        // one of them high.
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0
        ghostty_surface_ime_point(handle, &x, &y, &w, &h)
        // Told as less than none right after going to a selection that doesn't
        // begin with its row.
        if let x = read(.init(x: 0, y: 0), .init(x: 0, y: 0), { $0.tl_px_x }), x >= 0 { left = x }
        return .init(origin: .init(x: left, y: CGFloat(y).truncatingRemainder(dividingBy: cell.height)), cell: cell, columns: Int(size.columns), rows: Int(size.rows))
    }

    /// Select the word or the link at a point, and by words until the end.
    ///
    /// Selection is libghostty's, driven through the mouse events the desktop
    /// uses, so words, highlighting and an anchor that goes with the text all
    /// come from the engine. This is a double click that isn't let go.
    func beginSelection(at point: CGPoint) {
        takePointer(to: point)
        button(GHOSTTY_MOUSE_PRESS)
        button(GHOSTTY_MOUSE_PRESS)
    }

    /// Take the button down at one end of the selection, so that a drag moves
    /// the other. False when that end can't be had.
    func holdSelection(at side: SelectionSpan.Side) -> Bool {
        if press(at: side) { return true }
        // Only what is shown can be clicked: go there, and back again.
        guard let from = scrollOffset, let row = lastSelectedRow else { return false }
        performBindingAction(side == .start ? "scroll_to_selection" : "scroll_to_row:\(from + row)")
        defer { performBindingAction("scroll_to_row:\(from)") }
        return press(at: side)
    }
    private func press(at side: SelectionSpan.Side) -> Bool {
        guard let grid, let span = selection?.span, let e = side == .start ? span.start : span.end else { return false }
        takePointer(to: grid.pointer(at: e))
        button(GHOSTTY_MOUSE_PRESS)
        return true
    }
    /// Counted from the first row shown, also when it is below the last.
    private var lastSelectedRow: Int? {
        guard let handle else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(handle, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        return text.tl_px_x < 0 ? nil : (Int(text.offset_start) + Int(text.offset_len)) / max(1, gridSize.columns)
    }

    func dragSelection(to point: CGPoint) { movePointer(to: point, mods: GHOSTTY_MODS_SHIFT) }

    /// Finish the selection. What is highlighted stays highlighted.
    func endSelection() {
        // Let go with nothing selected it would be a click.
        if hasSelection { button(GHOSTTY_MOUSE_RELEASE) } else { clickNothing() }
    }

    /// Drop the selection.
    func clearSelection() {
        if hasSelection { clickNothing() }
    }

    /// A click that neither the program nor the prompt hears of: a drag that
    /// returns to where it began.
    private func clickNothing() {
        guard let grid else { return }
        let home = grid.pointer(at: .init(row: 0, column: 0))
        takePointer(to: home)
        button(GHOSTTY_MOUSE_PRESS)
        dragSelection(to: grid.pointer(at: .init(row: 0, column: 1)))
        dragSelection(to: home)
        button(GHOSTTY_MOUSE_RELEASE)
    }

    /// Bring the pointer to a point, with no click before to add one to.
    ///
    /// With shift the mouse is the terminal's, also when a program has asked
    /// for it, but its moves only while a button is down: hence that first. A
    /// deep press is the one thing that forgets the clicks so far.
    private func takePointer(to point: CGPoint) {
        guard let handle else { return }
        button(GHOSTTY_MOUSE_PRESS)
        dragSelection(to: point)
        ghostty_surface_mouse_pressure(handle, 2, 1)
        ghostty_surface_mouse_pressure(handle, 0, 0)
    }
    private func button(_ state: ghostty_input_mouse_state_e) {
        guard let handle else { return }
        _ = ghostty_surface_mouse_button(handle, state, GHOSTTY_MOUSE_LEFT, GHOSTTY_MODS_SHIFT)
    }

    /// The first row shown, counted from the oldest.
    private(set) var scrollOffset: Int?
    /// Through the history only: a program is not told, unlike by a wheel.
    func scroll(rows: Int) { performBindingAction("scroll_page_lines:\(rows)") }

    func selectAll() {
        performBindingAction("select_all")
    }

    /// Whether the program in the terminal has asked for the mouse.
    var isMouseCaptured: Bool { handle.map(ghostty_surface_mouse_captured) ?? false }

    /// Move libghostty's pointer to a point in view coordinates. In points,
    /// unlike a scroll: libghostty applies the scale to a position itself.
    ///
    /// A program that has the mouse is told where it scrolls, and libghostty
    /// sends it nothing for a pointer outside the view, where it starts out.
    func movePointer(to point: CGPoint, mods: ghostty_input_mods_e = GHOSTTY_MODS_NONE) {
        guard let handle else { return }
        let b = view.bounds
        ghostty_surface_mouse_pos(handle, min(max(1, point.x), max(1, b.width - 1)), min(max(1, point.y), max(1, b.height - 1)), mods)
    }

    /// A click: for the program that has the mouse, or to move the cursor of a
    /// shell that marks its prompt.
    func click(at point: CGPoint) {
        guard let handle else { return }
        movePointer(to: point)
        _ = ghostty_surface_mouse_button(handle, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, GHOSTTY_MODS_NONE)
        _ = ghostty_surface_mouse_button(handle, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, GHOSTTY_MODS_NONE)
    }

    /// The cell a point is in, and the one the cursor is in.
    func cells(at point: CGPoint) -> (tap: Cell, cursor: Cell)? {
        guard let handle else { return nil }
        let size = ghostty_surface_size(handle), scale = view.contentScaleFactor
        let w = CGFloat(size.cell_width_px) / scale, h = CGFloat(size.cell_height_px) / scale
        guard w > 0, h > 0, size.columns > 0, size.rows > 0 else { return nil }
        // The middle of the cursor's cell, and its lower edge.
        var x = 0.0, y = 0.0, a = 0.0, b = 0.0
        ghostty_surface_ime_point(handle, &x, &y, &a, &b)
        // The space around the cells is less than one of them high, and may
        // be wider than one.
        let row = Int(y / h) - 1, left = (Self.padding + w / 2)
        let column = Int(((x - left) / w).rounded())
        let tap = Cell(x: column + Int(((point.x - x) / w + 0.5).rounded(.down)), y: row + 1 + Int(((point.y - y) / h).rounded(.down)))
        return (.init(x: min(max(0, tap.x), Int(size.columns) - 1), y: min(max(0, tap.y), Int(size.rows) - 1)), .init(x: column, y: row))
    }
    struct Cell: Equatable { var x, y: Int }
    /// `window-padding-x` of the configuration.
    static let padding: CGFloat = 12

    /// One row of what is shown.
    func line(_ row: Int) -> String? {
        guard let handle, row >= 0, row < gridSize.rows else { return nil }
        var s = ghostty_selection_s()
        s.top_left = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: 0, y: UInt32(row))
        s.bottom_right = ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: UInt32(max(0, gridSize.columns - 1)), y: UInt32(row))
        s.rectangle = false
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(handle, s, &text) else { return nil }
        defer { ghostty_surface_free_text(handle, &text) }
        guard let p = text.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(text.text_len)), as: UTF8.self)
    }

    /// Scroll the terminal by a pixel delta.
    ///
    /// `precision` tells libghostty the offset is in pixels rather than
    /// wheel ticks, which is what a finger produces — without it a drag is
    /// interpreted as a mouse wheel and jumps a screen at a time.
    ///
    /// This also does the right thing inside a full-screen program: when the
    /// far end has mouse reporting on, ghostty turns the scroll into the
    /// escape sequences `less` and `vim` expect instead of moving scrollback.
    func scroll(byPoints dy: CGFloat, dx: CGFloat = 0) {
        guard let handle, dy != 0 || dx != 0 else { return }

        // Points in, pixels out. libghostty compares the offset against
        // `size.cell.height`, which is in device pixels, and UIKit hands out
        // points — so on a 3× phone a finger asking for one screen of scroll
        // got a third of one, which reads as a heavy, sluggish terminal.
        //
        // Ghostty's own macOS view has the same mismatch and an unresolved
        // `TODO(mitchellh): do we have to scale the x/y here by window scale
        // factor?` above an arbitrary `*= 2`. At 2× that roughly cancels; it
        // is not a rule to copy. A finger should move content one for one,
        // which is what every other scrollable thing on the phone does.
        let scale = Double(view.contentScaleFactor)
        var mods = ghostty_input_scroll_mods_t()
        // Bit 0 of ghostty's ScrollMods is `precision`.
        mods |= 1
        ghostty_surface_mouse_scroll(handle, Double(dx) * scale, Double(dy) * scale, mods)
        onActivity?()
    }

    // MARK: - Geometry

    /// Push the view's size and scale down to libghostty.
    ///
    /// Driven from `layoutSubviews`, and idempotent: layout runs on every
    /// keyboard animation frame, and re-sizing the terminal 60 times a second
    /// reflows the screen 60 times a second.
    @discardableResult
    func updateSize() -> Bool {
        guard let handle else { return false }
        let scale = view.contentScaleFactor
        let bounds = view.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return false }
        guard bounds != lastPushedSize || scale != lastPushedScale else { return false }
        lastPushedSize = bounds
        lastPushedScale = scale

        ghostty_surface_set_content_scale(handle, Double(scale), Double(scale))
        ghostty_surface_set_size(handle,
                                 UInt32(bounds.width * scale),
                                 UInt32(bounds.height * scale))
        return true
    }

    var cellWidth: CGFloat { handle.map { CGFloat(ghostty_surface_size($0).cell_width_px) / view.contentScaleFactor } ?? 0 }

    /// The row of the cursor, in points of the view.
    var cursor: PaneModel.Cursor? {
        guard let handle else { return nil }
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0
        ghostty_surface_ime_point(handle, &x, &y, &w, &h)
        return .init(bottom: y, line: CGFloat(ghostty_surface_size(handle).cell_height_px) / view.contentScaleFactor)
    }

    /// Current grid, for anyone who needs to open a pty at the right size
    /// before the first resize callback fires.
    var gridSize: (columns: Int, rows: Int) {
        guard let handle else { return (80, 24) }
        let size = ghostty_surface_size(handle)
        return (Int(size.columns), Int(size.rows))
    }

    /// Whether the terminal has taken on the surface's size. It follows on
    /// another thread, in steps while the font and scale are applied.
    var gridIsCurrent: Bool { lastReportedGrid == gridSize }

    fileprivate func reportResize(_ columns: Int, _ rows: Int) {
        guard columns > 0, rows > 0 else { return }
        guard (columns, rows) != lastReportedGrid else { return }
        lastReportedGrid = (columns, rows)
        onResize?(columns, rows)
    }

    // MARK: - Lifecycle

    func setFocus(_ focused: Bool) {
        guard let handle else { return }
        ghostty_surface_set_focus(handle, focused)
    }

    /// Note the parameter is **visible**, not occluded — passing `false`
    /// parks libghostty's renderer thread. Driving this from `scenePhase` is
    /// the single biggest battery win available here.
    func setVisible(_ visible: Bool) {
        guard let handle else { return }
        ghostty_surface_set_occlusion(handle, visible)
    }

    /// Ask libghostty to schedule a frame.
    ///
    /// This only *queues* — the renderer thread does the drawing. Calling
    /// `ghostty_surface_draw` from here instead would run a full drawFrame
    /// synchronously on the main thread, in addition to the one the renderer
    /// thread is already doing.
    func markNeedsDisplay() {
        guard let handle else { return }
        ghostty_surface_refresh(handle)
    }

    /// Draw synchronously, right now, on this thread.
    ///
    /// Reserved for the one case ghostty documents it for: keeping the
    /// contents correct *during* a resize, where waiting for the renderer
    /// thread would show a stretched frame.
    func drawNow() {
        guard let handle else { return }
        ghostty_surface_draw(handle)
    }

    // MARK: - Actions

    func apply(_ action: SurfaceRegistry.DecodedAction) {
        switch action {
        case .render:
            markNeedsDisplay()
        case .scrollbar(let offset):
            scrollOffset = offset
            onActivity?()
        case .setTitle(let title):
            onTitle?(title)
        case .openURL(let url):
            // Whatever printed the link is on another machine: pages only.
            if let u = URL(string: url), ["http", "https"].contains(u.scheme?.lowercased()) { UIApplication.shared.open(u) }
        case .showKeyboard(let show):
            if show { _ = view.becomeFirstResponder() } else { _ = view.resignFirstResponder() }
        case .rendererHealth(let healthy):
            if !healthy { Ghostty.log.error("renderer reported unhealthy") }
        case .searchTotal(let total):
            onSearchCount?(total, nil)
        case .searchSelected(let selected):
            onSearchCount?(nil, selected)
        case .pwd, .desktopNotification, .commandFinished, .closeRequested:
            // Handled by the session layer, which owns the UI these drive.
            break
        }
    }
}

// MARK: - Termio callbacks
//
// The external backend's two outbound edges. Both arrive on libghostty's IO
// thread with memory that is valid only for the duration of the call, so
// each copies what it needs before hopping to the main actor.

private nonisolated func ghosttyTermioWrite(
    _ userdata: UnsafeMutableRawPointer?,
    _ data: UnsafePointer<UInt8>?,
    _ len: Int
) {
    guard let userdata, let data, len > 0 else { return }
    let bytes = Data(bytes: UnsafeRawPointer(data), count: len)
    let controller = Unmanaged<SurfaceController>.fromOpaque(userdata).takeUnretainedValue()
    DispatchQueue.main.async {
        MainActor.assumeIsolated { controller.onWrite?(bytes) }
    }
}

private nonisolated func ghosttyTermioResize(
    _ userdata: UnsafeMutableRawPointer?,
    _ columns: UInt16,
    _ rows: UInt16,
    _ widthPX: UInt32,
    _ heightPX: UInt32
) {
    guard let userdata else { return }
    let controller = Unmanaged<SurfaceController>.fromOpaque(userdata).takeUnretainedValue()
    let cols = Int(columns), rws = Int(rows)
    DispatchQueue.main.async {
        MainActor.assumeIsolated { controller.reportResize(cols, rws) }
    }
}

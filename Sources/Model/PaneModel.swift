import Foundation
import Observation
import UIKit

/// One pane's terminal here, and its connection to the shell over there.
/// It is attached only while it is shown: a pane has one size for all who show
/// it, that of the terminal in use.
@MainActor @Observable
final class PaneModel: Identifiable {
    enum State: Equatable { case connecting, live, ended(Int32), lost(String) }

    let id: String
    let view: TerminalSurfaceView
    private(set) var state = State.connecting
    private(set) var title: String?
    /// A program that draws itself anew when the size changes.
    private(set) var isFullScreen = false
    /// Where the cursor's row ends, in points from the top, and how high a row
    /// is. Kept only while `followsCursor`.
    private(set) var cursor = Cursor(bottom: 0, line: 0)
    struct Cursor: Equatable { var bottom, line: CGFloat }
    @ObservationIgnored var followsCursor = false { didSet { if followsCursor { look() } } }
    /// How far the terminal is slid up behind the top for the keyboard, and how
    /// much of that a drag has brought back to read its first lines.
    @ObservationIgnored var slide: CGFloat = 0 { didSet { if pulled > slide { pulled = slide } } }
    private(set) var pulled: CGFloat = 0
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var mode = ScreenMode() { didSet { if mode.isFullScreen != isFullScreen { isFullScreen = mode.isFullScreen } } }

    /// A message being written, instead of typing into the terminal.
    var composing = false
    var draft = ""

    @ObservationIgnored let machine: MachineModel
    /// It runs on another machine than its session is kept on.
    @ObservationIgnored var isFar = false
    @ObservationIgnored var onEnd: (() -> Void)?
    @ObservationIgnored private var channel: CxChannel?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// It has shown the terminal before; that stays while it reconnects.
    private(set) var drawn = false

    init(_ id: String, on machine: MachineModel, app: Ghostty.App) {
        self.id = id
        self.machine = machine
        view = TerminalSurfaceView(app: app)
        view.controller?.onWrite = { [weak self] d in self?.typed(d) }
        view.controller?.onResize = { [weak self] _, _ in self?.sendSize() }
        view.onDrag = { [weak self] by in
            guard let self, slide > 0 else { return by }
            let was = pulled
            pulled = min(max(0, was + by), slide)
            return by - (pulled - was)
        }
        view.controller?.onTitle = { [weak self] t in self?.title = t }
    }

    private var size: Cx.Size? {
        guard let g = view.controller?.gridSize, g.columns > 0, g.rows > 0 else { return nil }
        let px = view.bounds.size, s = view.contentScaleFactor
        return .init(cols: UInt16(clamping: g.columns), rows: UInt16(clamping: g.rows),
                     xpix: UInt16(clamping: Int(px.width * s)), ypix: UInt16(clamping: Int(px.height * s)))
    }

    /// Nothing typed while it isn't connected is kept: it would arrive later,
    /// at a prompt nobody was looking at.
    private func typed(_ d: Data) {
        // Typing goes back to the cursor, as in the history.
        if pulled != 0 { pulled = 0 }
        if state == .live { channel?.send(.input, d) }
    }
    private func sendSize() { if state == .live, let size { channel?.send(.resize, size.data) } }

    func start() {
        guard work == nil else { return }
        if case .ended = state { return }
        work = Task { [weak self] in
            var tries = 0
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    if try await follow() { return }
                    tries = 0
                } catch {
                    if Task.isCancelled { return }
                    state = .lost(error.localizedDescription)
                }
                try? await Task.sleep(for: .seconds(min(pow(2, Double(tries)) * 0.5, 15)))
                tries += 1
            }
        }
    }

    /// Lets go of the pane; what it showed stays to be read.
    func stop() {
        work?.cancel(); work = nil
        channel?.close(); channel = nil
        if state == .live { state = .connecting }
    }

    /// True when there is nothing to come back for.
    private func follow() async throws -> Bool {
        if case .lost = state {} else { state = .connecting }
        // Its place on the screen gives its size. The screen the server sends
        // must meet a terminal of that size: a shorter one pushes the first
        // lines into the history, where growing again leaves them.
        var waited = 0, steady = 0, last: Cx.Size?
        while steady < 4 {
            try await Task.sleep(for: .milliseconds(16))
            waited += 1
            let now = view.window != nil && view.controller?.gridIsCurrent == true ? size : nil
            steady = now != nil && now?.cols == last?.cols && now?.rows == last?.rows ? steady + 1 : 0
            last = now
            // A layout that never rests is taken as it is after a second.
            if waited > 60, now != nil { break }
            if waited > 600 { throw LinkError("The terminal isn't on the screen.") }
        }
        if isFar {
            // What it is, and whether it was saved, that machine has to say.
            while machine.revision == 0 {
                if case .lost(let why) = machine.state { throw LinkError(why) }
                try await Task.sleep(for: .milliseconds(100))
            }
            if machine.blocks[id] != nil { return true }
        }
        let c = try await machine.machine.open()
        try Task.checkCancellation()
        channel = c
        defer { c.close(); if channel === c { channel = nil } }
        return try await withTaskCancellationHandler {
            var r = Cx.Request(op: .attach, id: id)
            r.size = size; r.device = MachineModel.device
            // One the machine lost in a restart is brought back; one that
            // ended is not started anew.
            r.existingOnly = !machine.saved.contains(id)
            _ = try await c.ask(r)
            // The server sends the whole screen, history and all.
            mode = ScreenMode()
            if drawn { view.controller?.write(Data("\u{1b}c\u{1b}[3J".utf8)) }
            drawn = true
            state = .live
            sendSize()
            #if DEBUG
            Staging.live(self)
            #endif
            while let (kind, d) = try await c.next() {
                // What was still on its way when it was let go of is in the
                // whole screen that comes next.
                try Task.checkCancellation()
                switch kind {
                case .output:
                    view.controller?.write(d)
                    mode.read(d)
                    look()
                case .exit:
                    let code = d.count == 4 ? d.reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) } : 0
                    state = .ended(code)
                    machine.refresh()
                    onEnd?()
                    return true
                default: break
                }
            }
            throw LinkError("The connection was lost.")
        } onCancel: { c.close() }
    }

    /// The terminal takes in what was written on a thread of its own, so the
    /// cursor is asked for a moment later, once for a burst.
    private func look() {
        guard followsCursor, !looking else { return }
        looking = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self else { return }
            looking = false
            if let c = view.controller?.cursor, c != cursor { cursor = c }
        }
    }

    // MARK: Keys

    /// The text and then return, apart: together an agent takes them for
    /// something pasted.
    func sendDraft() {
        guard state == .live else { return }
        let text = draft
        view.clearSticky()
        draft = ""
        composing = false
        Task {
            if !text.isEmpty { paste(text); try? await Task.sleep(for: .milliseconds(80)) }
            // Lost in between, the message can still be sent again.
            guard state == .live else { if draft.isEmpty { draft = text }; return }
            press(.keyboardReturnOrEnter)
        }
    }

    func press(_ usage: UIKeyboardHIDUsage) {
        if view.stickyModifiers.rawValue & GHOSTTY_MODS_SUPER.rawValue != 0, view.command(usage) { return view.clearSticky() }
        guard let key = TerminalKeyMap.press(usage, mods: view.stickyModifiers, text: nil), let controller = view.controller else { return }
        controller.send(key: key)
        var up = key
        up.action = GHOSTTY_ACTION_RELEASE
        controller.send(key: up)
        view.clearSticky()
    }
    func type(_ s: String) { view.insertText(s) }
    func paste(_ s: String) { view.controller?.paste(s) }
}

import QuickLook
import SwiftUI

/// A block that is no terminal, drawn from what it says of itself. No type is
/// known here: its rows, actions and calls all come from the block.
struct BlockScreen: View {
    let machine: MachineModel
    let id: String
    /// Sideways, to the pane before or after it.
    let onSwipe: (Int) -> Void
    let onFocus: () -> Void
    @State private var view: BlockView?
    @State private var state = JSON.object([:])
    @State private var problem: String?
    @State private var asked: BlockView.Action?
    @State private var search = ""
    @State private var shown: URL?
    @State private var fetched: [String: Transfer] = [:]
    @State private var problems = Problems()

    private var rows: [BlockView.Row] {
        let all = view?.rows ?? []
        return search.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { Ground() }
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { d in
            let across = d.translation.width
            if abs(across) > 80, abs(across) > abs(d.translation.height) * 2 { onSwipe(across < 0 ? 1 : -1) }
        })
        .simultaneousGesture(TapGesture().onEnded(onFocus))
        .task(id: machine.blockChanges[id]) { await load() }
        .quickLookPreview($shown)
        .shows(problems)
        .confirmationDialog(asked?.confirm ?? "", isPresented: .init(get: { asked != nil }, set: { if !$0 { asked = nil } }),
                            titleVisibility: .visible, presenting: asked) { a in
            Button(a.title, role: .destructive) { call(a.call) }
        }
    }

    // MARK: Parts

    private var head: some View {
        HStack(spacing: 8) {
            if let back = view?.back {
                Button { call(back) } label: { RoundFace(symbol: "chevron.backward") }
                    .buttonStyle(Pressed(depth: 0.9)).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Back")
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(view?.title ?? "").font(.headline).foregroundStyle(Color.text)
                if let d = view?.detail { Text(d).font(.caption).foregroundStyle(Color.detail).contentTransition(.numericText()) }
            }
            .lineLimit(1).accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if let all = view?.actions, !all.isEmpty {
                Menu { ForEach(Array(all.enumerated()), id: \.offset) { _, a in button(a) } } label: { RoundFace(symbol: "ellipsis") }
                    .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Actions")
            }
        }
        .frame(minHeight: 44).padding(.horizontal, 16).padding(.vertical, 6)
    }

    @ViewBuilder private func button(_ a: BlockView.Action) -> some View {
        let symbol = BlockView.symbol(a.icon) ?? ""
        if let on = a.on { Toggle(isOn: .init(get: { on }, set: { _ in press(a) })) { Label(a.title, systemImage: symbol) } }
        else { Button(a.title, systemImage: symbol, role: a.confirm == nil ? nil : .destructive) { press(a) } }
    }
    private func press(_ a: BlockView.Action) { if a.confirm == nil { call(a.call) } else { asked = a } }

    @ViewBuilder private var content: some View {
        if let v = view, !v.known.isEmpty {
            BlockParts(machine: machine, parts: v.known, state: state, links: v.links != false, call: call,
                       result: { c in defer { Task { await load() } }; return try await machine.call(c, of: id) },
                       row: { r in AnyView(line(r)) })
        } else if let v = view, v.rows != nil { list }
        else if let text = view?.text {
            ScrollView {
                Text(text).font(.footnote.monospaced()).foregroundStyle(Color.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        } else if let v = view { stand(BlockView.symbol(v.icon) ?? "tray", v.note ?? "") }
        else if let problem { stand("exclamationmark.triangle", problem) }
        else { DotMark(size: 64, form: .connecting) }
    }

    private func stand(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 16) {
            Emblem(symbol: symbol)
            Text(text).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).frame(maxWidth: 300)
        }
    }

    private func line(_ r: BlockView.Row) -> some View {
        Button { touched(r) } label: { BlockRow(row: r, transfer: r.file.flatMap { fetched[$0] }) { shown = $0 } }
            .disabled(!r.isUsed)
            .contextMenu {
                if let f = r.file { Button("Copy Path", systemImage: "document.on.document") { copy(f) } }
                ForEach(Array((r.actions ?? []).enumerated()), id: \.offset) { _, a in button(a) }
            }
    }
    private var list: some View {
        List(rows) { r in
            line(r).listRowBackground(RowFill())
        }
        // On the ground of the whole screen, which goes on above it.
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, Grid.margin, for: .scrollContent)
        .contentMargins(.top, 6, for: .scrollContent)
        // A search field needs a bar, and the session has none.
        .safeAreaInset(edge: .bottom) {
            if (view?.rows?.count ?? 0) > 12 {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.detail)
                    TextField("Filter", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done)
                    if !search.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).foregroundStyle(Color.detail) }
                }
                .padding(.horizontal, 16).frame(height: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }

    // MARK: What it does

    private func load() async {
        do {
            let (new, now) = try await machine.look(at: id)
            state = now
            if new.title != view?.title { search = "" }
            view = new; problem = nil
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    private func call(_ c: BlockView.Call) { problems.run { try await machine.call(c, of: id); await load() } }

    private func touched(_ r: BlockView.Row) {
        if let c = r.call { return call(c) }
        if let p = r.pane { return problems.run { try await machine.show(pane: p) } }
        guard let path = r.file else { return }
        let all = Transfers.shared
        if let t = fetched[path] {
            switch t.state {
            case .offered, .paused, .stopped, .failed: all.start(t)
            case .waiting, .running: all.pause(t)
            case .done: if let u = t.file { shown = u } else { all.again(t) }
            }
            return
        }
        problems.run {
            // Its size and date tell whether the copy here is still the same.
            let there = try await machine.folder((path as NSString).deletingLastPathComponent).entries.first { $0.path == path }
            guard let there, there.kind == .file else { throw LinkError(String(localized: "The file is not there any more.")) }
            let t = all.fetch(path, bytes: there.bytes, changed: there.changed, on: machine.machine)
            fetched[path] = t
            if let u = t.file { shown = u }
        }
    }
}

private struct BlockRow: View {
    let row: BlockView.Row
    let transfer: Transfer?
    let show: (URL) -> Void
    var body: some View {
        Entry(title: Text(row.title), detail: detail, icon: { if let s = BlockView.symbol(row.icon) { Image(systemName: s) } }) {
            if let t = transfer, t.isActive || t.state == .paused {
                ProgressRing(fraction: t.fraction ?? 0, width: 2.5) { Image(systemName: t.isActive ? "pause.fill" : "play.fill").font(.system(size: 8, weight: .bold)) }
                    .frame(width: 22, height: 22)
            } else if row.call != nil || row.pane != nil { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail) }
            else if row.file != nil { Image(systemName: transfer?.file == nil ? "arrow.down.circle" : "eye").font(.title3) }
        }
        .lineLimit(1).truncationMode(.middle)
        // Fetched by a touch, it is shown by the same touch.
        .onChange(of: transfer?.state) { _, now in if now == .done, let u = transfer?.file { show(u) } }
    }
    private var detail: Text? {
        if case .failed(let why) = transfer?.state { return Text(why) }
        return row.detail.map { Text($0) }
    }
}

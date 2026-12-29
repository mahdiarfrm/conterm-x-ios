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
    /// What a text is asked for: a name, or a place to go to.
    @State private var naming: Naming?
    @State private var name = ""
    @State private var closer: BlockView.Row?
    /// While rows are chosen, the ids of those that are.
    @State private var chosen: Set<String>?
    @State private var search = ""
    @State private var files = BlockFiles()
    @State private var problems = Problems()

    private struct Naming { var title: String, done: String, call: BlockView.Call, into: String }

    private var rows: [BlockView.Row] {
        let all = view?.rows ?? []
        return search.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
    private var picked: [BlockView.Row] { (view?.rows ?? []).filter { chosen?.contains($0.id) == true } }
    private var canChoose: Bool { view?.rows?.isEmpty == false && (view?.choose != nil || view?.rows?.contains { $0.actions?.contains { $0.many != nil } == true } == true) }

    var body: some View {
        VStack(spacing: 0) {
            head
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { Ground() }
        .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { d in
            let across = d.translation.width
            if chosen == nil, abs(across) > 80, abs(across) > abs(d.translation.height) * 2 { onSwipe(across < 0 ? 1 : -1) }
        })
        .simultaneousGesture(TapGesture().onEnded(onFocus))
        .task(id: machine.blockChanges[id]) { await load() }
        // Each touch is no news: only what it comes to.
        .task(id: chosen) {
            guard let chosen, let its = view?.choose, chosen != said else { return }
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            _ = try? await machine.call(.init(its.call.method, its.call.filled(its.into, .list(picked.map { .text($0.id) }))), of: id)
        }
        #if DEBUG
        .task {
            for await step in Staging.steps() {
                switch step {
                case "closer": closer = rows.last { $0.view == true && $0.id.hasSuffix(".md") }
                case "choose": chosen = Set(rows.filter { $0.file != nil }.prefix(3).map(\.id))
                case "name": view?.actions?.first { $0.into != nil }.map(press)
                default: break
                }
            }
        }
        #endif
        .quickLookPreview($files.shown)
        .shows(problems)
        .sheet(item: $closer) { r in BlockCloser(machine: machine, id: id, row: r, press: press) }
        .alert(naming?.title ?? "", isPresented: .init(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { n in
            TextField("Name", text: $name).plainTyping()
            Button(n.done) {
                let text = name.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { call(.init(n.call.method, n.call.filled(n.into, text))) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(asked?.confirm ?? "", isPresented: .init(get: { asked != nil }, set: { if !$0 { asked = nil } }),
                            titleVisibility: .visible, presenting: asked) { a in
            Button(a.title, role: .destructive) { call(a.call) }
        }
    }

    // MARK: Parts

    private var head: some View {
        HStack(spacing: 8) {
            if let back = view?.back, chosen == nil {
                Button { call(back) } label: { RoundFace(symbol: "chevron.backward") }
                    .buttonStyle(Pressed(depth: 0.9)).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Back")
            }
            if chosen == nil, let p = view?.place, p.trail.count > 1 || p.call != nil { Menu { way(p) } label: { title(opens: true) } }
            else { title(opens: false) }
            Spacer(minLength: 8)
            if chosen != nil {
                Button("Done") { chosen = nil }.font(.headline).padding(.horizontal, 16).frame(height: 44).glassEffect(.regular.interactive(), in: .capsule)
            } else if view?.actions?.isEmpty == false || canChoose {
                Menu {
                    if canChoose { Button("Select", systemImage: "checkmark.circle") { chosen = said } }
                    ForEach(Array((view?.actions ?? []).enumerated()), id: \.offset) { _, a in button(a) }
                } label: { RoundFace(symbol: "ellipsis") }
                    .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Actions")
            }
        }
        .frame(minHeight: 44).padding(.horizontal, 16).padding(.vertical, 6)
    }
    private func title(opens: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(chosen.map { $0.isEmpty ? String(localized: "Select Items") : String(localized: "\($0.count) Selected") } ?? view?.title ?? "")
                    .font(.headline).foregroundStyle(Color.text).contentTransition(.numericText())
                if opens { Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.detail) }
            }
            if chosen == nil, let d = view?.detail { Text(d).font(.caption).foregroundStyle(Color.detail).contentTransition(.numericText()) }
        }
        .lineLimit(1).contentShape(.rect).accessibilityElement(children: .combine)
    }
    /// The way out of where it is, the nearest first, as the system has it.
    @ViewBuilder private func way(_ p: BlockView.Place) -> some View {
        ForEach(Array(p.trail.dropLast().reversed().enumerated()), id: \.offset) { _, s in
            Button(s.title, systemImage: BlockView.symbol(view?.icon) ?? "") { call(s.call) }
        }
        if let c = p.call, let into = p.into {
            Divider()
            Button("Go To…", systemImage: "arrow.turn.down.right") { ask(.init(title: String(localized: "Go To"), done: String(localized: "Go"), call: c, into: into), p.typed) }
        }
    }

    private func button(_ a: BlockView.Action) -> some View { BlockButton(action: a) { press(a) } }
    private func press(_ a: BlockView.Action) {
        if let into = a.into {
            let title = a.title.trimmingCharacters(in: ["…"])
            ask(.init(title: title, done: String(localized: "Done"), call: a.call, into: into), a.call.args?[into]?.text)
        } else if a.confirm == nil { call(a.call) } else { asked = a }
    }
    private func ask(_ n: Naming, _ first: String?) { name = first ?? ""; naming = n }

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

    private func face(_ r: BlockView.Row) -> BlockRow { BlockRow(row: r, transfer: r.file.flatMap { files.fetched[$0] }, leads: chosen == nil) { files.shown = $0 } }
    @ViewBuilder private func line(_ r: BlockView.Row) -> some View {
        if let all = chosen {
            let isIn = all.contains(r.id)
            Button { if isIn { chosen?.remove(r.id) } else { chosen?.insert(r.id) } } label: {
                HStack(spacing: Grid.gap) {
                    Image(systemName: isIn ? "checkmark.circle.fill" : "circle").font(.title3)
                        .foregroundStyle(isIn ? Color.text : Color.detail).contentTransition(.symbolEffect(.replace))
                    face(r)
                }
            }
            .accessibilityAddTraits(isIn ? .isSelected : [])
        } else {
            Button { touched(r) } label: { face(r) }
                .disabled(!r.isUsed && r.view != true)
                .contextMenu {
                    if let f = r.file, r.view == true { Button("Download", systemImage: "arrow.down.circle") { fetch(f) } }
                    if let f = r.item { Button("Copy Path", systemImage: "document.on.document") { copy(f) } }
                    ForEach(Array((r.actions ?? []).enumerated()), id: \.offset) { _, a in button(a) }
                }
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
            if chosen != nil { choices }
            else if (view?.rows?.count ?? 0) > 12 {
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
    /// What can be done with all that are chosen.
    private var choices: some View {
        let all = BlockView.Action.common(to: picked), isAll = chosen?.count == rows.count
        return HStack(spacing: 8) {
            Button(isAll ? "Deselect All" : "Select All") { chosen = isAll ? [] : Set(rows.map(\.id)) }
            Spacer(minLength: 8)
            Menu("Actions", systemImage: "ellipsis.circle") { ForEach(Array(all.enumerated()), id: \.offset) { _, a in button(a) } }
                .labelStyle(.iconOnly).font(.title3).disabled(all.isEmpty)
        }
        .foregroundStyle(Color.text).padding(.horizontal, 20).frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    // MARK: What it does

    /// What the block says is selected, which another screen may have chosen.
    private var said: Set<String> {
        guard let at = view?.choose?.at else { return [] }
        return Set((state[at]?.items ?? []).compactMap(\.text)).intersection((view?.rows ?? []).map(\.id))
    }
    private func load() async {
        do {
            let (new, now) = try await machine.look(at: id)
            state = now
            if new.whereabouts != view?.whereabouts { search = ""; chosen = nil }
            view = new; problem = nil
            if let c = chosen { chosen = c.intersection((new.rows ?? []).map(\.id)) }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    private func call(_ c: BlockView.Call) { problems.run { try await machine.call(c, of: id); await load() } }
    private func fetch(_ path: String) { problems.run { try await files.touch(path, on: machine) } }

    private func touched(_ r: BlockView.Row) {
        if let c = r.call { return call(c) }
        if let p = r.pane { return problems.run { try await machine.show(pane: p) } }
        // What is on its way is the next touch's, and otherwise a look is had
        // before all of it is fetched.
        if r.view == true, r.file.flatMap({ files.fetched[$0] })?.isActive != true { return closer = r }
        if let path = r.file { fetch(path) }
    }
}

private struct BlockRow: View {
    let row: BlockView.Row
    let transfer: Transfer?
    /// Not while touching it only chooses it.
    let leads: Bool
    let show: (URL) -> Void
    var body: some View {
        Entry(title: Text(row.title), detail: detail, icon: { if let s = BlockView.symbol(row.icon) { Image(systemName: s) } }) {
            if let t = transfer, t.isActive || t.state == .paused { FetchRing(transfer: t) }
            else if !leads {}
            else if row.call != nil || row.pane != nil { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail) }
            else if row.file != nil, row.view != true { Image(systemName: transfer?.file == nil ? "arrow.down.circle" : "eye").font(.title3) }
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

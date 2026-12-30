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
    /// The row that there is a closer look at.
    @State private var closer: String?
    @State private var remarks = Remarks()
    /// What is typed in its field, and in place of that for what an action asks.
    @State private var draft = ""
    @State private var reply = ""
    @State private var asking: (action: BlockView.Action, about: String)?
    /// While rows are chosen, the ids of those that are.
    @State private var chosen: Set<String>?
    @State private var search = ""
    @State private var files = BlockFiles()
    @State private var problems = Problems()
    @Environment(\.accessibilityReduceMotion) private var still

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
                .safeAreaInset(edge: .bottom) { below }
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
                case "closer": closer = (rows.last { $0.view == true && $0.id.hasSuffix(".md") } ?? rows.first { $0.view == true })?.id
                case "main": if let main { press(main) }
                case "first": if let r = rows.first(where: { $0.first != nil }) { touched(r) }
                case "add": finishWriting()
                case let s where s.hasPrefix("write@"):
                    let text = s.dropFirst(6).replacingOccurrences(of: "_", with: " ")
                    if asking == nil { draft = text } else { reply = text }
                case "choose": chosen = Set(rows.filter { $0.file != nil }.prefix(3).map(\.id))
                case "name": view?.actions?.first { $0.into != nil }.map(press)
                default: break
                }
            }
        }
        #endif
        .quickLookPreview($files.shown)
        .shows(problems)
        .sheet(isPresented: .init(get: { closer != nil }, set: { if !$0 { closer = nil } })) {
            BlockCloser(machine: machine, id: id, rows: rows.filter { $0.view == true }, at: .init(get: { closer ?? "" }, set: { closer = $0 }), remarks: remarks, press: press)
        }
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
            } else if !others.isEmpty || canChoose {
                Menu {
                    if canChoose { Button("Select", systemImage: "checkmark.circle") { chosen = said } }
                    ForEach(Array(others.enumerated()), id: \.offset) { _, a in button(a) }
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

    /// What the block is for just now: the action that it says in words, where
    /// the others have a picture.
    private var main: BlockView.Action? { view?.actions?.first { $0.icon == nil && $0.on == nil && $0.into == nil } }
    private var others: [BlockView.Action] { (view?.actions ?? []).filter { $0 != main } }

    private func button(_ a: BlockView.Action, of r: BlockView.Row? = nil) -> some View { BlockButton(action: a) { press(a, of: r) } }
    private func press(_ a: BlockView.Action) { press(a, of: nil) }
    private func press(_ a: BlockView.Action, of r: BlockView.Row?) {
        if let into = a.into, view?.field != nil {
            reply = a.call.args?[into]?.text ?? ""
            withAnimation(Motion.unless(still)) { asking = (a, r?.title ?? view?.title ?? "") }
        } else if let into = a.into {
            let title = a.title.trimmingCharacters(in: ["…"])
            ask(.init(title: title, done: String(localized: "Done"), call: a.call, into: into), a.call.args?[into]?.text)
        } else if a.confirm == nil { call(a.call) } else { asked = a }
    }
    private func ask(_ n: Naming, _ first: String?) { name = first ?? ""; naming = n }

    @ViewBuilder private var content: some View {
        if let v = view, !v.known.isEmpty {
            BlockParts(machine: machine, parts: v.known, state: state, links: v.links != false, call: call,
                       result: { c in defer { Task { await load() } }; return try await machine.call(c, of: id) },
                       row: { r in AnyView(line(r)) }, remarks: remarks)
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

    private func face(_ r: BlockView.Row) -> BlockRow {
        BlockRow(row: r, transfer: r.file.flatMap { files.fetched[$0] }, leads: chosen == nil, isWhole: isWritten, marks: chosen != nil || r.marking == nil) { files.shown = $0 }
    }
    /// Whether its rows are what somebody wrote, and not names: those are read,
    /// not recognised by how they begin.
    private var isWritten: Bool { view?.field != nil || view?.rows?.contains { $0.text != nil } == true }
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
            HStack(alignment: isWritten ? .firstTextBaseline : .center, spacing: Grid.gap) {
                if let m = r.marking {
                    Button { press(m, of: r) } label: { RowMark(icon: r.icon).padding(.vertical, 8).contentShape(.rect) }
                        .buttonStyle(.borderless).accessibilityLabel(m.title)
                }
                Button { touched(r) } label: { face(r) }
                    .buttonStyle(.borderless).disabled(!r.isUsed && r.view != true && r.first == nil)
            }
            .contextMenu {
                if let f = r.file, r.view == true { Button("Download", systemImage: "arrow.down.circle") { fetch(f) } }
                if let f = r.item { Button("Copy Path", systemImage: "document.on.document") { copy(f) } }
                if r.view == true, r.isUsed || r.first != nil { Button("Details", systemImage: "info.circle") { closer = r.id } }
                ForEach(Array((r.actions ?? []).enumerated()), id: \.offset) { _, a in button(a, of: r) }
            }
        }
    }
    /// The rows that follow each other in the same group.
    private var groups: [(title: String?, rows: [BlockView.Row])] {
        rows.reduce(into: []) { all, r in if all.last?.title == r.group, !all.isEmpty { all[all.count - 1].rows.append(r) } else { all.append((r.group, [r])) } }
    }
    private var list: some View {
        List {
            ForEach(Array(groups.enumerated()), id: \.element.rows.first?.id) { _, g in
                Section { ForEach(g.rows) { r in line(r).listRowBackground(RowFill()) } } header: { if let t = g.title { Text(t).modifier(Headed()) } }
            }
        }
        .listSectionSpacing(20)
        .moves(with: rows)
        // On the ground of the whole screen, which goes on above it.
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, Grid.margin, for: .scrollContent)
        .contentMargins(.top, 6, for: .scrollContent)
        .scrollDismissesKeyboard(.interactively)
    }
    /// At the thumb: what the block is for just now, and where it is typed.
    @ViewBuilder private var below: some View {
        if chosen != nil { choices }
        else if view != nil {
            VStack(spacing: 8) {
                if let main, asking == nil {
                    Button { press(main) } label: {
                        Text(main.title).font(.headline).lineLimit(1).contentTransition(.opacity).padding(.horizontal, 22).frame(minHeight: 48).contentShape(.capsule)
                    }
                    .buttonStyle(Pressed()).foregroundStyle(Color.text).glassEffect(.regular.interactive(), in: .capsule)
                    .transition(.swap)
                }
                if let f = view?.field {
                    BlockEntry(asked: asking.map { ($0.action.title, $0.about) }, title: asking?.action.title ?? f.title, text: asking == nil ? $draft : $reply, send: finishWriting) {
                        withAnimation(Motion.unless(still)) { asking = nil }
                    }
                } else if view?.known.isEmpty != false, (view?.rows?.count ?? 0) > 12 { filter }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
            .moves(with: main?.title)
        }
    }
    // A search field needs a bar, and the session has none.
    private var filter: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.detail)
                    TextField("Filter", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done)
                    if !search.isEmpty { Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).foregroundStyle(Color.detail) }
                }
                .padding(.horizontal, 16).frame(height: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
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
    private func call(_ c: BlockView.Call) { problems.run { try await did(c) } }
    private func did(_ c: BlockView.Call) async throws {
        let r = try await machine.call(c, of: id)
        if let text = r["copy"]?.text, !text.isEmpty { copy(text) }
        await load()
        if let pane = r["pane"]?.text { try await machine.show(pane: pane) }
    }
    /// Sends what is typed at the bottom. It is there again if it was refused:
    /// nobody writes the same twice gladly.
    private func finishWriting() {
        let was = asking, text = (was == nil ? draft : reply).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let c = was.flatMap({ w in w.action.into.map { BlockView.Call(w.action.call.method, w.action.call.filled($0, text)) } })
                ?? view?.field.map({ BlockView.Call($0.call.method, $0.call.filled($0.into, text)) }) else { return }
        if was == nil { draft = "" } else { withAnimation(Motion.unless(still)) { asking = nil } }
        problems.run {
            do { try await did(c) } catch {
                if let was { if asking == nil { reply = text; asking = was } } else if draft.isEmpty { draft = text }
                throw error
            }
        }
    }
    private func fetch(_ path: String) { problems.run { try await files.touch(path, on: machine) } }

    private func touched(_ r: BlockView.Row) {
        if let c = r.call { return call(c) }
        if let p = r.pane { return problems.run { try await machine.show(pane: p) } }
        if let a = r.first { return press(a, of: r) }
        // What is on its way is the next touch's, and otherwise a look is had
        // before all of it is fetched.
        if r.view == true, r.file.flatMap({ files.fetched[$0] })?.isActive != true { return closer = r.id }
        if let path = r.file { fetch(path) }
    }
}

/// The picture of a row. An agent at work moves, and so does what runs, in another way.
private struct RowMark: View {
    let icon: String?
    @ScaledMetric(relativeTo: .body) private var half: CGFloat = 6
    var body: some View {
        Group {
            if icon == "working" { DotSphere(size: 18) }
            else if icon == "testing" { DotMotion(.check, size: 18) }
            else if let s = BlockView.symbol(icon) { Image(systemName: s).font(.body).contentTransition(.symbolEffect(.replace)) }
        }
        .foregroundStyle(Color.detail).frame(width: Grid.icon)
        // In the middle of the first line of what is beside it.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + half }
    }
}

private struct BlockRow: View {
    let row: BlockView.Row
    let transfer: Transfer?
    /// Not while touching it only chooses it.
    let leads: Bool
    /// All of its title is shown.
    let isWhole: Bool
    /// Its picture is a part of it, and nothing to touch by itself.
    let marks: Bool
    let show: (URL) -> Void
    var body: some View {
        Group {
            if isWhole {
                HStack(alignment: .firstTextBaseline, spacing: Grid.gap) {
                    if marks { RowMark(icon: row.icon) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title).font(.body).foregroundStyle(Color.text).lineLimit(6)
                        if let t = row.text { Text(t).font(.subheadline).foregroundStyle(Color.detail).lineLimit(3) }
                        if let detail { detail.font(.footnote).foregroundStyle(Color.detail).monospacedDigit().lineLimit(1) }
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if leads, row.pane != nil { chevron }
                }
                .padding(.vertical, 6).contentShape(.rect)
            } else {
                Entry(title: Text(row.title), detail: detail, icon: { if marks { RowMark(icon: row.icon) } }) {
                    if let t = transfer, t.isActive || t.state == .paused { FetchRing(transfer: t) }
                    else if !leads {}
                    else if row.call != nil || row.pane != nil { chevron }
                    else if row.file != nil, row.view != true { Image(systemName: transfer?.file == nil ? "arrow.down.circle" : "eye").font(.title3) }
                }
                .lineLimit(1).truncationMode(.middle)
            }
        }
        // Fetched by a touch, it is shown by the same touch.
        .onChange(of: transfer?.state) { _, now in if now == .done, let u = transfer?.file { show(u) } }
    }
    private var chevron: some View { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.detail) }
    private var detail: Text? {
        if case .failed(let why) = transfer?.state { return Text(why) }
        return row.detail.map { Text($0) }
    }
}

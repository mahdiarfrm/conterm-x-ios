import QuickLook
import SwiftUI

/// More of one row of a block, over its list, with what can be done with it and
/// the way to the row before and after it.
struct BlockCloser: View {
    let machine: MachineModel
    let id: String
    /// Those of the list that there is more of, and the one that is shown.
    let rows: [BlockView.Row]
    @Binding var at: String
    let remarks: Remarks
    let press: (BlockView.Action) -> Void
    @State private var view: BlockView?
    /// Of which row that is.
    @State private var viewed: String?
    @State private var problem: String?
    @State private var files = BlockFiles()
    @State private var problems = Problems()
    /// The one shown last, which may be gone from the list since.
    @State private var last: BlockView.Row?
    @State private var asked: BlockView.Action?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still

    private var row: BlockView.Row? { rows.first { $0.id == at } ?? last }
    private var index: Int? { rows.firstIndex { $0.id == at } }
    private struct Look: Equatable { var row: String, change: Int? }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(Color.text).background { Ground().ignoresSafeArea() }
                .navigationTitle(row?.title ?? "").navigationSubtitle(under)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { tools }
                .safeAreaInset(edge: .bottom) { if remarks[at] == nil { bar } }
        }
        .task(id: Look(row: at, change: machine.blockChanges[id])) { await load() }
        .onChange(of: row, initial: true) { if let row { last = row } }
        .onChange(of: row?.file.flatMap { files.fetched[$0]?.state }) { _, now in
            if now == .done, let u = row?.file.flatMap({ files.fetched[$0]?.file }) { files.shown = u }
        }
        // What was begun isn't lost by a touch of the hand.
        .interactiveDismissDisabled(remarks[at]?.isEmpty == false)
        .quickLookPreview($files.shown)
        .confirmationDialog(asked?.confirm ?? "", isPresented: .init(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked) { a in
            Button(a.title, role: .destructive) { call(a.call) }
        }
        .shows(problems)
        #if DEBUG
        .task {
            for await step in Staging.steps() {
                switch step.split(separator: "@", maxSplits: 1).map(String.init) {
                case ["later"]: go(1)
                case ["shut"]: dismiss()
                case ["done"]: if let finish { done(finish) }
                case let s where s.first == "line":
                    guard s.count == 2, let n = Int(s[1]), let p = view?.changes, let l = Changes(p.text ?? "").lines.first(where: { $0.new == n && $0.kind != .gap }) else { continue }
                    remarks.begin(at: l, of: at)
                case let s where s.first == "write" && s.count == 2: remarks.type(s[1].replacingOccurrences(of: "_", with: " "), of: at)
                case ["comment"]: if let p = view?.changes { await remarks.finish(at, in: p) { (try? await result($0)) != nil } }
                default: break
                }
            }
        }
        #endif
    }

    @ViewBuilder private var content: some View {
        if let v = view, viewed == at, !v.known.isEmpty {
            BlockParts(machine: machine, parts: v.known, state: .object([:]), links: v.links != false, call: call, result: result,
                       row: { r in AnyView(Text(r.title)) }, remarks: remarks, of: at)
                .id(at).transition(.opacity)
        } else if viewed == at, let text = view?.text {
            ScrollView { Text(text).font(.footnote.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
        } else if let why = problem ?? (viewed == at ? view?.note : nil) {
            Text(why).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).padding(24)
        } else { DotMark(size: 40, form: .connecting) }
    }

    /// Where it is, if its title says more than the row's, and what the block
    /// says about it.
    private var under: String {
        guard let row else { return "" }
        let v = viewed == at ? view : nil
        let place = v?.title.hasSuffix("/" + row.title) == true ? String(v!.title.dropLast(row.title.count + 1)) : nil
        return [place, v?.detail ?? row.detail].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
        if let path = row?.file {
            ToolbarItem(placement: .primaryAction) {
                Button { problems.run { try await files.touch(path, on: machine) } } label: {
                    if let t = files.fetched[path], t.isActive || t.state == .paused { FetchRing(transfer: t) }
                    else { Image(systemName: files.fetched[path]?.file == nil ? "arrow.down.circle" : "eye") }
                }
                .accessibilityLabel(files.fetched[path]?.file == nil ? "Download" : "Open")
            }
        }
        if !others.isEmpty {
            ToolbarItem(placement: .primaryAction) {
                Menu("Actions", systemImage: "ellipsis") {
                    // Each leaves this for the list, where it asks and shows what came of it.
                    ForEach(Array(others.enumerated()), id: \.offset) { _, a in BlockButton(action: a) { dismiss(); press(a) } }
                }
            }
        }
    }

    // MARK: Going through them

    private var actions: [BlockView.Action] { (viewed == at ? view?.actions : nil) ?? row?.actions ?? [] }
    /// Says that one is done with it, which leads to the next.
    private var finish: BlockView.Action? { actions.first { $0.on != nil && $0.key == "cmd+enter" } }
    private var others: [BlockView.Action] { actions.filter { $0 != finish } }

    @ViewBuilder private var bar: some View {
        if rows.count > 1 || finish != nil {
            HStack(spacing: 12) {
                if rows.count > 1, let index {
                    HStack(spacing: 0) {
                        Button("Previous", systemImage: "chevron.up") { go(-1) }.disabled(index == 0).frame(width: 48, height: 48)
                        Text("\(index + 1) of \(rows.count)").font(.subheadline.weight(.medium)).monospacedDigit().contentTransition(.numericText()).fixedSize()
                        Button("Next", systemImage: "chevron.down") { go(1) }.disabled(index == rows.count - 1).frame(width: 48, height: 48)
                    }
                    .labelStyle(.iconOnly).font(.body.weight(.semibold))
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                Spacer(minLength: 0)
                if let finish {
                    Button { done(finish) } label: {
                        Label(finish.title, systemImage: finish.on == true ? "checkmark.circle.fill" : "circle")
                            .contentTransition(.symbolEffect(.replace)).font(.body.weight(.semibold)).padding(.horizontal, 18).frame(height: 48)
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityAddTraits(finish.on == true ? .isSelected : [])
                }
            }
            .buttonStyle(Pressed(depth: 0.94)).foregroundStyle(Color.text)
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
    }
    private func go(_ by: Int) {
        guard let index, rows.indices.contains(index + by) else { return }
        withAnimation(Motion.unless(still)) { at = rows[index + by].id }
    }
    private func done(_ a: BlockView.Action) {
        call(a.call)
        if a.on == false { go(1) }
    }

    // MARK: What it does

    private func load() async {
        let row = at
        do {
            let new = try await machine.look(at: id, row: row).view
            guard row == at else { return }
            withAnimation(viewed == row ? nil : Motion.fade) { view = new; viewed = row; problem = nil }
        } catch is CancellationError {} catch { if row == at { view = nil; viewed = row; problem = error.localizedDescription } }
    }
    private func call(_ c: BlockView.Call) { problems.run { _ = try await machine.call(c, of: id); await load() } }
    /// Refused, it says why, and whoever called keeps what was typed.
    private func result(_ c: BlockView.Call) async throws -> JSON {
        do {
            let r = try await machine.call(c, of: id)
            await load()
            return r
        } catch { problems.text = error.localizedDescription; throw error }
    }
}

struct BlockButton: View {
    let action: BlockView.Action, press: () -> Void
    var body: some View {
        let symbol = BlockView.symbol(action.icon) ?? ""
        if let on = action.on { Toggle(isOn: .init(get: { on }, set: { _ in press() })) { Label(action.title, systemImage: symbol) } }
        else { Button(action.title, systemImage: symbol, role: action.confirm == nil ? nil : .destructive, action: press) }
    }
}

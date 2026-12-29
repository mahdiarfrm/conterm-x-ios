import QuickLook
import SwiftUI

/// More of one row than the list shows, such as what is in a file, without
/// fetching it or leaving the list.
struct BlockCloser: View {
    let machine: MachineModel
    /// The block's, and of its rows the one.
    let id: String, row: BlockView.Row
    let press: (BlockView.Action) -> Void
    @State private var view: BlockView?
    @State private var problem: String?
    @State private var files = BlockFiles()
    @State private var problems = Problems()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                if let v = view, !v.known.isEmpty {
                    BlockParts(machine: machine, parts: v.known, state: .object([:]), links: v.links != false,
                               call: { c in problems.run { try await machine.call(c, of: id) } }, result: { try await machine.call($0, of: id) },
                               row: { r in AnyView(Text(r.title)) })
                } else if let text = view?.text {
                    ScrollView { Text(text).font(.footnote.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                } else if let why = problem ?? view?.note { Text(why).font(.subheadline).foregroundStyle(Color.detail).multilineTextAlignment(.center).padding(24) }
                else { DotMark(size: 40, form: .connecting) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color.text).background { Ground().ignoresSafeArea() }
            .navigationTitle(view?.title ?? row.title).navigationSubtitle(view?.detail ?? row.detail ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                if let path = row.file {
                    ToolbarItem(placement: .primaryAction) {
                        Button { problems.run { try await files.touch(path, on: machine) } } label: {
                            if let t = files.fetched[path], t.isActive || t.state == .paused { FetchRing(transfer: t) }
                            else { Image(systemName: files.fetched[path]?.file == nil ? "arrow.down.circle" : "eye") }
                        }
                        .accessibilityLabel(files.fetched[path]?.file == nil ? "Download" : "Open")
                    }
                }
                if let all = row.actions, !all.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("Actions", systemImage: "ellipsis") {
                            // Each leaves this for the list, where it asks and shows what came of it.
                            ForEach(Array(all.enumerated()), id: \.offset) { _, a in BlockButton(action: a) { dismiss(); press(a) } }
                        }
                    }
                }
            }
        }
        .task(id: machine.blockChanges[id]) {
            do { view = try await machine.look(at: id, row: row.id).view; problem = nil }
            catch is CancellationError {} catch { view = nil; problem = error.localizedDescription }
        }
        .onChange(of: row.file.flatMap { files.fetched[$0]?.state }) { _, now in
            if now == .done, let u = row.file.flatMap({ files.fetched[$0]?.file }) { files.shown = u }
        }
        .quickLookPreview($files.shown)
        .shows(problems)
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

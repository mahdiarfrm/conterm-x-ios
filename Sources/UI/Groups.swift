import SwiftUI

/// Puts tabs in groups and names those, for whichever view lists the tabs.
@MainActor @Observable
final class GroupEditor {
    enum Naming {
        case new(pane: String, session: String, MachineModel), old(SessionTab.Group, MachineModel)
        var isNew: Bool { if case .new = self { true } else { false } }
    }
    var naming: Naming?
    var name = ""
    let problems = Problems()

    func move(_ panes: [String], in session: String, on m: MachineModel, to group: SessionTab.Group?) {
        problems.run { try await m.move(panes, in: session, to: group) }
    }
    func rename(_ g: SessionTab.Group, on m: MachineModel) { name = g.name; naming = .old(g, m) }
    func startNew(with pane: String, in session: String, on m: MachineModel) { name = ""; naming = .new(pane: pane, session: session, m) }
    func finish(_ n: Naming) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        switch n {
        case .new(let pane, let session, let m): move([pane], in: session, on: m, to: .init(id: UUID().uuidString, name: name))
        case .old(let g, let m): if name != g.name { problems.run { try await m.rename(g, to: name) } }
        }
    }
}

/// The groups one tab can go to, with the one it is in ticked.
struct GroupMenu: View {
    let pane: String, group: SessionTab.Group?, session: String
    let machine: MachineModel
    let editor: GroupEditor

    var body: some View {
        Menu("Move to Group", systemImage: "square.stack") {
            Picker("Group", selection: Binding(get: { group?.id }, set: { id in
                guard id != group?.id else { return }
                editor.move([pane], in: session, on: machine, to: machine.groups.first { $0.id == id })
            })) {
                Text("No Group").tag(String?.none)
                ForEach(machine.groups, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
            }
            .pickerStyle(.inline).labelsHidden()
            Button("New Group…", systemImage: "plus") { editor.startNew(with: pane, in: session, on: machine) }
        }
    }
}

/// Over the tabs of a group: its name, and by holding it what can be done to it.
struct GroupHeading: View {
    let group: SessionTab.Group
    /// Its tabs, by the session they are in.
    let tabs: [(session: String, panes: [String])]
    let machine: MachineModel
    let editor: GroupEditor

    init(group: SessionTab.Group, panes: [String], session: String, machine: MachineModel, editor: GroupEditor) {
        self.group = group; tabs = [(session, panes)]; self.machine = machine; self.editor = editor
    }
    init(group: SessionTab.Group, machine: MachineModel, editor: GroupEditor) {
        self.group = group; self.machine = machine; self.editor = editor
        // Those that wait stand under another heading, and are in it too.
        tabs = machine.sessions.compactMap { s in
            let its = (machine.tabs[s.id] ?? []).filter { $0.group?.id == group.id }.map(\.id)
            return its.isEmpty ? nil : (s.id, its)
        }
    }

    var body: some View {
        // Not a label, whose icon a list would give a column of its own.
        HStack(spacing: 6) {
            Image(systemName: "square.stack").accessibilityHidden(true)
            Text(group.name)
        }
            .lineLimit(1).contentTransition(.opacity)
            .frame(minHeight: 32).contentShape(.rect)
            .contextMenu {
                Button("Rename Group", systemImage: "pencil") { editor.rename(group, on: machine) }
                Button("Ungroup Tabs", systemImage: "square.stack.3d.up.slash") { tabs.forEach { editor.move($0.panes, in: $0.session, on: machine, to: nil) } }
            }
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func names(_ e: GroupEditor) -> some View {
        @Bindable var e = e
        return shows(e.problems)
            .alert(e.naming?.isNew == false ? "Rename Group" : "New Group", isPresented: Binding(get: { e.naming != nil }, set: { if !$0 { e.naming = nil } }),
                   presenting: e.naming) { n in
                TextField("Name", text: $e.name)
                Button("Cancel", role: .cancel) {}
                Button(n.isNew ? "Create" : "Rename") { e.finish(n) }
            }
    }
}

import SwiftUI

/// Under the thumb: search, a new session, the machines. Searching, all three
/// run together into the field.
struct HomePill: View {
    let fleet: Fleet
    /// The machine that is shown alone; a new session is made there.
    let only: UUID?
    @Binding var search: String
    let new: (MachineModel) -> Void
    let machines: () -> Void
    @State private var searching = false
    @FocusState private var focused: Bool
    @Namespace private var glass
    @Environment(RowFrames.self) private var rows: RowFrames?
    @Environment(\.accessibilityReduceMotion) private var still

    private var ready: [MachineModel] { fleet.machines.filter { $0.state == .ready && (only == nil || $0.id == only) } }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                if searching {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Sessions", text: $search).focused($focused).submitLabel(.search).autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                    .padding(.horizontal, 18).frame(height: Grid.bar)
                    .glassEffect(.regular.interactive(), in: .capsule).modifier(Edged(shape: .capsule)).glassEffectID("search", in: glass)
                    round("xmark", "Stop Searching") { turn(false) }.glassEffectID("machines", in: glass)
                } else {
                    round("magnifyingglass", "Search") { turn(true) }.glassEffectID("search", in: glass)
                    newSession
                        .buttonStyle(Pressed(depth: 0.94))
                        .glassEffect(.regular.interactive(), in: .capsule).modifier(Edged(shape: .capsule)).glassEffectID("new", in: glass)
                    round("desktopcomputer", "Machines", machines).glassEffectID("machines", in: glass)
                }
            }
        }
        .padding(.horizontal, Grid.margin).padding(.top, 8).modifier(OverHome(gap: 12))
        .onChange(of: focused) { if !focused, search.isEmpty, searching { turn(false) } }
    }

    private func turn(_ on: Bool) {
        withAnimation(still ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.2)) { searching = on }
        if on { focused = true } else { search = ""; focused = false }
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).font(.body.weight(.medium)).frame(width: Grid.bar, height: Grid.bar).contentShape(.circle) }
            .buttonStyle(Pressed(depth: 0.94)).accessibilityLabel(label)
            .glassEffect(.regular.interactive(), in: .circle).modifier(Edged(shape: .circle))
    }

    private var face: some View {
        Image(systemName: "plus").font(.title3.weight(.semibold))
            .frame(maxWidth: .infinity).frame(height: Grid.bar).contentShape(.capsule)
            .accessibilityLabel("New Session")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rows?.button = $0 }
    }
    @ViewBuilder private var newSession: some View {
        if ready.count > 1 { Menu { ForEach(ready) { m in Button(m.machine.name, systemImage: "desktopcomputer") { new(m) } } } label: { face } }
        else { Button { ready.first.map(new) } label: { face }.disabled(ready.isEmpty).opacity(ready.isEmpty ? 0.5 : 1) }
    }
}

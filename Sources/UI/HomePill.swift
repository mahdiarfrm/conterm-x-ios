import SwiftUI

/// Under the thumb: search, a new session, the settings.
struct HomePill: View {
    let fleet: Fleet
    /// The machine that is shown alone; a new session is made there.
    let only: UUID?
    let isMaking: Bool
    let new: (MachineModel) -> Void
    let settings: () -> Void
    @Environment(RowFrames.self) private var rows: RowFrames?

    private var ready: [MachineModel] { fleet.machines.filter { $0.state == .ready && (only == nil || $0.id == only) } }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                round("magnifyingglass", "Search") { CommandPalette.shared.open() }
                newSession
                    .buttonStyle(Pressed(depth: 0.94))
                    .glassEffect(.regular.interactive(), in: .capsule).modifier(Edged(shape: .capsule))
                round("gear", "Settings", settings)
            }
        }
        .padding(.horizontal, Grid.margin).padding(.top, 8).modifier(OverHome(gap: 12))
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Image(systemName: symbol).font(.body.weight(.medium)).frame(width: Grid.bar, height: Grid.bar).contentShape(.circle) }
            .buttonStyle(Pressed(depth: 0.94)).accessibilityLabel(label)
            .glassEffect(.regular.interactive(), in: .circle).modifier(Edged(shape: .circle))
    }

    private var face: some View {
        ZStack {
            if isMaking { DotMark(size: 26, form: .connecting).transition(.swap) }
            else { Image(systemName: "plus").font(.title3.weight(.semibold)).transition(.swap) }
        }
            .moves(Motion.pop, with: isMaking)
            .frame(maxWidth: .infinity).frame(height: Grid.bar).contentShape(.capsule)
            .accessibilityLabel("New Session")
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rows?.button = $0 }
    }
    @ViewBuilder private var newSession: some View {
        if ready.count > 1 { Menu { ForEach(ready) { m in Button(m.machine.name, systemImage: "desktopcomputer") { new(m) } } } label: { face } }
        else { Button { ready.first.map(new) } label: { face }.disabled(ready.isEmpty).opacity(ready.isEmpty ? 0.5 : 1).animation(Motion.fade, value: ready.isEmpty) }
    }
}

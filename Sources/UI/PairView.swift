import SwiftUI

extension PairLink: Identifiable {
    public var id: String { key + code }
    var computer: PairedComputer { .init(hosts: hosts, port: port, key: key) }
}

/// Pairs with the computer of a code. The number here has to be the one it
/// shows; the yes is given there.
struct PairView: View {
    let link: PairLink
    let fleet: Fleet
    /// A link can come from anywhere, so it is asked about first; a code that
    /// was just scanned here isn't.
    var asks = true
    var paired: (UUID) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void, Never>?
    @State private var digits: String?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                if let problem {
                    Emblem(symbol: "exclamationmark.triangle")
                    text("Not Paired", problem)
                } else if let digits {
                    Text("\(digits.prefix(3)) \(digits.suffix(3))")
                        .font(.system(size: 54, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(Color.text)
                        .accessibilityLabel(digits.map(String.init).joined(separator: " "))
                    text("Is This Number on \(link.name)?", "Answer there. If it shows another one, say no.")
                } else if task != nil {
                    DotMark(size: 64, form: .connecting)
                    text("Connecting to \(link.name)", "")
                } else {
                    Emblem(symbol: "desktopcomputer")
                    text("Pair with \(link.name)?", "Go on only if you made this code yourself, with “cx pair” on your computer.")
                }
                Spacer()
                if task == nil, problem == nil {
                    Button { start() } label: { Text("Pair") }.buttonStyle(Inked())
                }
            }
            .padding(Grid.margin)
            .moves(with: digits).moves(with: problem).moves(with: task != nil)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: digits)
        .sensoryFeedback(.error, trigger: problem) { _, now in now != nil }
        .onAppear { if !asks, task == nil { start() } }
        .onDisappear { task?.cancel() }
    }

    private func text(_ title: String, _ more: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.text)
            if !more.isEmpty { Text(more).font(.subheadline).foregroundStyle(Color.detail) }
        }
        .multilineTextAlignment(.center)
    }

    private func start() {
        task = Task {
            do {
                let c = try await Pairing.pair(link, as: UIDevice.current.name) { n in Task { @MainActor in digits = n } }
                c.close()
                // Paired anew it is the same machine, perhaps elsewhere.
                var m = fleet.machines.first { if case .paired(let p) = $0.machine.way { p.key == link.key } else { false } }?.machine
                    ?? Machine(name: link.name, way: .paired(link.computer))
                m.way = .paired(link.computer)
                fleet.save(m)
                paired(m.id)
                dismiss()
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

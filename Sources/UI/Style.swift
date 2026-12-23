import SwiftUI
import UIKit

extension UIColor {
    /// Behind a terminal. Ghostty's own background is set to the same.
    static let terminal = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 11 / 255, green: 11 / 255, blue: 13 / 255, alpha: 1) : .white }
    /// X's own, for the caret and nothing else that is always there.
    static let violet = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.706, green: 0.549, blue: 1, alpha: 1) : UIColor(red: 0.478, green: 0.247, blue: 0.949, alpha: 1) }
}

/// How many columns a terminal gets on the narrow side.
enum TextSize {
    static let key = "textSize"
    static let range = -3...5
    static func columns(forWidth width: CGFloat) -> Double {
        let step = Double(UserDefaults.standard.integer(forKey: key))
        // A phone gets 54; a wide screen gets as many as the same letters fit.
        return max(54, Double(width) / 7.6) * pow(0.92, step)
    }
}

extension Fleet.Group {
    var title: LocalizedStringKey {
        switch self { case .waiting: "Waiting for you"; case .working: "Working"; case .done: "Done"; case .idle: "Shells" }
    }
    var symbol: String {
        switch self { case .waiting: "exclamationmark.bubble.fill"; case .working: "ellipsis"; case .done: "checkmark.circle.fill"; case .idle: "terminal" }
    }
    /// Colour is for state, and only the states that want something.
    var tint: Color {
        switch self { case .waiting: .orange; case .working: .primary; case .done: .green; case .idle: .secondary }
    }
}

struct StateMark: View {
    let group: Fleet.Group
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Image(systemName: group.symbol)
            .symbolEffect(.variableColor.iterative, options: .repeat(.continuous), isActive: group == .working && !still)
            .foregroundStyle(group.tint)
            .frame(width: 28)
            .accessibilityLabel(Text(group.title))
    }
}

/// Shows what went wrong with something the user asked for.
@MainActor @Observable
final class Problems {
    var text: String?
    func run(_ what: @escaping @MainActor () async throws -> Void) {
        Task { do { try await what() } catch is CancellationError {} catch { text = error.localizedDescription } }
    }
}
extension View {
    func shows(_ p: Problems) -> some View {
        alert("That didn't work", isPresented: Binding(get: { p.text != nil }, set: { if !$0 { p.text = nil } })) {} message: { Text(p.text ?? "") }
    }
}

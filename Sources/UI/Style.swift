import SwiftUI
import UIKit

extension UIColor {
    /// Behind a terminal. Ghostty's own background is set to the same.
    static let terminal = UIColor { Palette.color(($0.userInterfaceStyle == .dark ? Palette.dark : .light).background) }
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
    var name: String {
        switch self {
        case .waiting: String(localized: "Waiting for you"); case .working: String(localized: "Working")
        case .done: String(localized: "Done"); case .idle: String(localized: "Shells")
        }
    }
    var title: LocalizedStringKey { .init(name) }
    var symbol: String {
        switch self { case .waiting: "exclamationmark.bubble.fill"; case .working: "ellipsis"; case .done: "checkmark.circle.fill"; case .idle: "terminal" }
    }
    /// Colour is for state, and only the states that want something.
    var tint: Color {
        switch self { case .waiting: .orange; case .working: .primary; case .done: .green; case .idle: .secondary }
    }
}

/// The one grid all screens are on.
enum Grid {
    static let margin: CGFloat = 20, pad: CGFloat = 16, icon: CGFloat = 28, gap: CGFloat = 12
    static let corner: CGFloat = 22, line: CGFloat = 4, bar: CGFloat = 52
}

extension Color {
    /// The tint of a large sheet of glass over a terminal.
    static let frost = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .init(white: 0.34, alpha: 0.28) : .init(white: 1, alpha: 0.4) })
    /// Second to the text beside it, and still 4.5:1 or more on a card. Not a
    /// system label: those fade in a sidebar whose window isn't in front.
    static let detail = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .init(white: 0.67, alpha: 1) : .init(white: 0.36, alpha: 1) })
    static let text = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .init(white: 0.97, alpha: 1) : .init(white: 0.06, alpha: 1) })
    /// The one red for a machine that doesn't answer, on both grounds. Colour is
    /// for status alone.
    static let alarm = Color(.sRGB, red: 1.0, green: 0.16, blue: 0.14)
}

/// Behind every list: black or near white, and a little of the welcome's light.
struct Ground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            scheme == .dark ? Color(uiColor: .terminal) : Color(white: 0.965)
            Aurora(page: .ready, moves: false, strength: scheme == .dark ? 0.34 : 0.5)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// What the home indicator, or the keyboard, takes at the bottom.
    @Entry var bottomInset: CGFloat = 0
}

/// Keeps a floating bar clear of the home indicator without leaving all of
/// its space empty, as the system's own bars do.
struct OverHome: ViewModifier {
    let gap: CGFloat
    @Environment(\.bottomInset) private var inset
    func body(content: Content) -> some View { content.padding(.bottom, (16...40).contains(inset) ? 22 - inset : gap) }
}

/// The edge that keeps glass apart from a light ground.
struct Edged<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay { shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.1), lineWidth: 0.5).allowsHitTesting(false) }
    }
}

/// What the lists are made of: a quiet pane with a hairline edge.
struct Card: ViewModifier {
    var isSelected = false
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Grid.corner, style: .continuous), dark = scheme == .dark
        let fill = dark ? Color.white.opacity(isSelected ? 0.14 : 0.065) : isSelected ? Color.black.opacity(0.07) : Color.white.opacity(0.8)
        content
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08), lineWidth: 0.5) }
            .contentShape(shape)
    }
}

/// One of several rows that make up a card together.
struct CardRow: ViewModifier {
    let isFirst: Bool, isLast: Bool
    var isSelected = false
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let top = isFirst ? Grid.corner : 0, bottom = isLast ? Grid.corner : 0, dark = scheme == .dark
        let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
        content
            .background(dark ? Color.white.opacity(isSelected ? 0.16 : 0.08) : isSelected ? Color.black.opacity(0.07) : Color.white.opacity(0.8), in: shape)
            .overlay(alignment: .bottom) {
                if !isLast { Rectangle().fill(Color.text.opacity(0.1)).frame(height: 0.5).padding(.leading, Grid.pad + Grid.icon + Grid.gap) }
            }
            .contentShape(shape)
            .moves(Motion.quick, with: isSelected)
    }
}

/// A form or grouped list on the same ground and margins as the session list.
struct Grouped: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, Grid.margin, for: .scrollContent)
            .listSectionSpacing(28)
            .background { Ground() }
    }
}

/// A section's header on the edge of its card.
struct Headed: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.subheadline.weight(.semibold)).foregroundStyle(Color.detail)
            .listRowInsets(.init(top: 0, leading: 0, bottom: 8, trailing: 0))
    }
}

/// The fill of a card, for the rows of a grouped list.
struct RowFill: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { scheme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.8) }
}

/// Icon, title, one line of detail and what is at the end of the row, on the
/// columns of the session list.
struct Entry<Icon: View, Tail: View>: View {
    let title: Text
    var detail: Text?
    @ViewBuilder let icon: Icon
    @ViewBuilder let tail: Tail
    var body: some View {
        HStack(spacing: Grid.gap) {
            icon.foregroundStyle(Color.detail).frame(width: Grid.icon)
            VStack(alignment: .leading, spacing: Grid.line) {
                title.font(.headline).foregroundStyle(Color.text)
                if let detail { detail.font(.subheadline).foregroundStyle(Color.detail) }
            }
            Spacer(minLength: 8)
            tail.font(.subheadline).foregroundStyle(Color.detail)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}

/// Gives way under the finger and springs back.
struct Pressed: ButtonStyle {
    var depth = 0.97
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? depth : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.unless(still, Motion.pop), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: configuration.isPressed) { $1 }
    }
}

/// Comes in from a little below, one after the other.
struct Arriving: ViewModifier {
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0).offset(y: here || still ? 0 : 22).scaleEffect(here || still ? 1 : 0.96)
            // One further down is scrolled to, and nobody waits for it then.
            .onAppear { withAnimation(Motion.unless(still).delay(still || order > 10 ? 0 : 0.03 * Double(order))) { here = true } }
    }
}

/// A symbol in the middle of a round glass button.
struct RoundFace: View {
    let symbol: String
    var font = Font.body.weight(.semibold)
    var body: some View { Image(systemName: symbol).font(font).frame(width: 44, height: 44).contentShape(.circle) }
}

/// In the middle of a screen with nothing on it.
struct Emblem: View {
    let symbol: String
    var body: some View { Image(systemName: symbol).font(.system(size: 52, weight: .light)).foregroundStyle(Color.detail).accessibilityHidden(true) }
}

struct StateMark: View {
    let group: Fleet.Group
    var body: some View {
        ZStack {
            if group == .working { DotSphere(size: 18).transition(.swap) }
            else {
                Image(systemName: group.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(group == .idle ? Color.detail : group.tint)
                    .contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: group)
                    .transition(.swap)
            }
        }
        .frame(width: Grid.icon, height: Grid.icon)
        .moves(Motion.pop, with: group)
        .accessibilityElement()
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
    /// For what isn't prose: a name, a path or an address.
    func plainTyping() -> some View { textInputAutocapitalization(.never).autocorrectionDisabled() }
    func shows(_ p: Problems) -> some View {
        sensoryFeedback(.error, trigger: p.text) { _, now in now != nil }
        .alert("That didn't work", isPresented: Binding(get: { p.text != nil }, set: { if !$0 { p.text = nil } })) {} message: { Text(p.text ?? "") }
    }
}

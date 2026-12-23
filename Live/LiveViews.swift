import SwiftUI

// The parts of the Live Activity. It is always on black, so its colours don't
// depend on the appearance.

extension LiveState.Phase {
    var tint: Color { switch self { case .waiting: .orange; case .working: .white; case .done: .green } }
    var symbol: String { switch self { case .waiting: "exclamationmark.bubble.fill"; case .working: "ellipsis"; case .done: "checkmark.circle.fill" } }
    var name: LocalizedStringKey { switch self { case .waiting: "Waiting for you"; case .working: "Working"; case .done: "Done" } }
}

private let second = Color(white: 0.68)

/// The extension has the marks in a catalog of its own, at this size: iOS
/// shows an image that is larger than its place as a blank square.
struct LiveMark: View {
    let icon: String
    let size: CGFloat
    var body: some View {
        Group {
            if icon.hasPrefix("Mark-") { Image(icon).resizable().renderingMode(.template).scaledToFit() }
            else { Image(systemName: icon).font(.system(size: size * 0.8, weight: .medium)) }
        }
        .frame(width: size, height: size).foregroundStyle(.white).accessibilityHidden(true)
    }
}

/// How long it has worked, counted by the system, or else its state.
struct LiveTime: View {
    let row: LiveState.Row
    /// Whether what is shown is still true.
    let isLive: Bool
    var body: some View {
        if row.phase == .working, isLive, let since = row.since {
            Text(since, style: .timer).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(.white).contentTransition(.numericText())
        } else {
            Image(systemName: row.phase.symbol).foregroundStyle(row.phase == .working ? second : row.phase.tint).contentTransition(.symbolEffect(.replace))
                .accessibilityLabel(Text(row.phase.name))
        }
    }
}

/// A running time takes all the width it can get, and is given only so much.
struct TimeWidth: ViewModifier {
    let row: LiveState.Row
    let isLive: Bool
    let width: CGFloat
    func body(content: Content) -> some View {
        if row.phase == .working, isLive, row.since != nil { content.frame(width: width, alignment: .trailing) } else { content.fixedSize() }
    }
}

/// The name of a session, and under it how it is doing.
struct LiveTitle: View {
    let row: LiveState.Row
    let asOf: Date?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.name).font(.headline).foregroundStyle(.white)
            HStack(spacing: 4) {
                Text(row.phase.name).foregroundStyle(row.phase == .working ? second : row.phase.tint)
                if let asOf, row.phase == .working { Text("at \(asOf, style: .time)") }
                if let p = row.place { Text(verbatim: "·"); Text(p) }
            }
            .font(.subheadline).foregroundStyle(second)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sessions after the first, a line each.
struct LiveOthers: View {
    let state: LiveState
    let isLive: Bool
    var body: some View {
        VStack(spacing: 8) {
            // How many more there are is said in the last line: iOS cuts off
            // what is higher than 160 points.
            ForEach(state.rows.dropFirst()) { r in
                Link(destination: r.url) {
                    HStack(spacing: 8) {
                        LiveMark(icon: r.icon, size: 14).frame(width: 28)
                        Text(r.name).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                        if state.more > 0, r.id == state.rows.last?.id { Text("+\(state.more)").foregroundStyle(second).accessibilityLabel("\(state.more) more") }
                        Spacer(minLength: 0)
                        LiveTime(row: r, isLive: isLive).modifier(TimeWidth(row: r, isLive: isLive, width: 64))
                    }
                }
            }
        }
        .font(.footnote.weight(.medium))
    }
}

/// On the Lock Screen.
struct LiveCard: View {
    let state: LiveState
    var isStale = false
    private var isLive: Bool { !isStale && state.asOf == nil }
    var body: some View {
        if let first = state.rows.first {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    LiveMark(icon: first.icon, size: 26).frame(width: 28)
                    LiveTitle(row: first, asOf: state.asOf)
                    LiveTime(row: first, isLive: isLive).font(.title2.weight(.medium)).modifier(TimeWidth(row: first, isLive: isLive, width: 88))
                }
                if state.rows.count > 1 {
                    Rectangle().fill(.white.opacity(0.14)).frame(height: 0.5).padding(.leading, 36)
                    LiveOthers(state: state, isLive: isLive)
                }
            }
            .padding(16)
        }
    }
}

/// Beside the camera, on its right.
struct LiveTrailing: View {
    let state: LiveState
    let isLive: Bool
    var body: some View {
        if let first = state.rows.first {
            LiveTime(row: first, isLive: isLive).font(.subheadline.weight(.semibold)).modifier(TimeWidth(row: first, isLive: isLive, width: 48))
        }
    }
}

/// Alone, when another app has the island too.
struct LiveMinimal: View {
    let state: LiveState
    var body: some View {
        if let first = state.rows.first {
            if first.phase == .working { LiveMark(icon: first.icon, size: 18) }
            else { Image(systemName: first.phase.symbol).foregroundStyle(first.phase.tint) }
        }
    }
}

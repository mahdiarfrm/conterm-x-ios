import SwiftUI

/// The four arrows as one key. The side of its middle that the finger is on,
/// or was dragged to, is the arrow; held, it repeats.
struct ArrowKey: View {
    let press: (UIKeyboardHIDUsage) -> Void
    /// Ends by itself when the system takes the touch away.
    @GestureState private var at: CGSize?
    @State private var side: Side?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    enum Side: CaseIterable {
        case up, down, left, right
        var usage: UIKeyboardHIDUsage {
            switch self { case .up: .keyboardUpArrow; case .down: .keyboardDownArrow; case .left: .keyboardLeftArrow; case .right: .keyboardRightArrow }
        }
        var title: LocalizedStringKey { switch self { case .up: "Up"; case .down: "Down"; case .left: "Left"; case .right: "Right" } }
        var way: CGSize {
            switch self { case .up: .init(width: 0, height: -1); case .down: .init(width: 0, height: 1); case .left: .init(width: -1, height: 0); case .right: .init(width: 1, height: 0) }
        }
        var isAcross: Bool { self == .left || self == .right }
    }

    /// Nothing in the middle, and near a diagonal it stays what it was.
    static func side(_ d: CGSize, was: Side?) -> Side? {
        let x = abs(d.width), y = abs(d.height)
        guard max(x, y) >= 8 else { return nil }
        let across = was.map { $0.isAcross ? x * 1.4 > y : x > y * 1.4 } ?? (x > y)
        return across ? (d.width > 0 ? .right : .left) : (d.height > 0 ? .down : .up)
    }

    var body: some View {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.body.weight(.medium))
            .offset(x: (side?.way.width ?? 0) * 4, y: (side?.way.height ?? 0) * 4)
            .animation(Motion.quick, value: side)
            .scaleEffect(at != nil && !still ? 1.16 : 1)
            .animation(Motion.unless(still, Motion.pop), value: at != nil)
            .frame(width: 46, height: 46).contentShape(.circle)
            .opacity(enabled ? 1 : 0.35).animation(Motion.fade, value: enabled)
            .gesture(DragGesture(minimumDistance: 0).updating($at) { v, s, _ in s = .init(width: v.location.x - 23, height: v.location.y - 23) })
            .onChange(of: at) { side = at.flatMap { Self.side($0, was: side) } }
            .task(id: side) {
                guard let side else { return }
                press(side.usage)
                do {
                    try await Task.sleep(for: .milliseconds(350))
                    while true { press(side.usage); try await Task.sleep(for: .milliseconds(70)) }
                } catch {}
            }
            .sensoryFeedback(.selection, trigger: side) { _, now in now != nil }
            .accessibilityElement().accessibilityLabel("Arrow Keys")
            .accessibilityActions { ForEach(Side.allCases, id: \.self) { s in Button(s.title) { press(s.usage) } } }
    }
}

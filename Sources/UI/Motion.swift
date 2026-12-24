import SwiftUI

/// How things move here. All but the fade are springs, so one that is
/// interrupted goes on from where it is and as fast as it was.
enum Motion {
    /// What is done all the time: a key, a choice, a word that changes.
    static let quick = Animation.snappy(duration: 0.22)
    /// Something goes to another place, comes or leaves.
    static let move = Animation.spring(response: 0.38, dampingFraction: 0.82)
    /// Something small that answers a touch.
    static let pop = Animation.spring(response: 0.32, dampingFraction: 0.62)
    /// Between a row or a card and the whole screen.
    static let grow = Animation.spring(duration: 0.44, bounce: 0.12)
    /// In place of any of them with Reduce Motion, where things only fade.
    static let fade = Animation.easeInOut(duration: 0.2)

    static func unless(_ still: Bool, _ a: Animation = move) -> Animation { still ? fade : a }
}

/// From the side it is on, while the one before leaves by the other. Which side
/// that is, is asked when it moves: one that leaves was last drawn before
/// anybody knew where to.
struct Paging: Transition {
    let still: Bool
    /// 1 when the next one comes, -1 when the one before does.
    let way: @MainActor () -> Double
    func body(content: Content, phase: TransitionPhase) -> some View {
        let shift = still || phase.isIdentity ? 0 : phase == .willAppear ? way() : -way()
        content
            .visualEffect { c, g in c.offset(x: shift * g.size.width) }
            .opacity(phase.isIdentity ? 1 : still ? 0 : 0.4)
    }
}

/// Small things that take each other's place: a mark, a badge, a state.
struct Swapping: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View { content.modifier(Shrunk(isAway: !phase.isIdentity)) }
    private struct Shrunk: ViewModifier {
        let isAway: Bool
        @Environment(\.accessibilityReduceMotion) private var still
        func body(content: Content) -> some View { content.scaleEffect(isAway && !still ? 0.5 : 1).opacity(isAway ? 0 : 1) }
    }
}
extension Transition where Self == Swapping { static var swap: Swapping { .init() } }

/// Moves what is in it when the value changes, or fades it with Reduce Motion.
private struct Moving<V: Equatable>: ViewModifier {
    let value: V
    let animation: Animation
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View { content.animation(Motion.unless(still, animation), value: value) }
}
extension View {
    func moves(_ animation: Animation = Motion.move, with value: some Equatable) -> some View { modifier(Moving(value: value, animation: animation)) }
}

/// Copying shows nothing by itself, so it is felt.
@MainActor func copy(_ s: String?) {
    guard let s else { return }
    UIPasteboard.general.string = s
    UINotificationFeedbackGenerator().notificationOccurred(.success)
}

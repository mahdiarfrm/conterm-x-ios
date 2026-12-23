import SwiftUI

/// Keeps a terminal's size while the keyboard is up, and slides it so that the
/// cursor stays in sight. Made shorter, a terminal pushes its first lines into
/// the history, and made longer again it leaves them there: an agent that
/// draws in place would then have an empty space under it. Full-screen
/// programs do draw themselves anew, so those are fitted above the keyboard.
struct Raised<Content: View>: View {
    let pane: PaneModel
    let tree: PaneTree
    @ViewBuilder let content: Content
    @State private var room = CGSize.zero
    /// The size without the keyboard.
    @State private var whole = CGSize.zero
    @State private var up = false
    @State private var keyboard: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still

    private var isFitted: Bool { !up || pane.isFullScreen || whole == .zero }
    private var height: CGFloat { isFitted ? room.height : max(whole.height, room.height) }
    private var slide: CGFloat {
        guard !isFitted else { return 0 }
        return Self.slide(cursor: tree.top(of: pane.id, in: height) + pane.cursor.bottom, line: pane.cursor.line, height: height, room: room.height)
    }

    /// Under the cursor go a few lines, for the frame and the status that an
    /// agent has below its prompt.
    static func slide(cursor: CGFloat, line: CGFloat, height: CGFloat, room: CGFloat) -> CGFloat {
        min(max(0, cursor + 3 * line - room), max(0, height - room))
    }

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
            .overlay(alignment: .top) {
                content.frame(height: whole == .zero ? nil : height)
                    .offset(y: -slide)
                    .animation(still ? nil : .smooth(duration: 0.2), value: slide)
                    // Not animated: it is under a finger.
                    .offset(y: min(pane.pulled, slide))
            }
            .clipped()
            .task(id: room) {
                if up {
                    // Turned on its side with the keyboard up.
                    if whole.width != room.width { whole = .init(width: room.width, height: room.height + keyboard) }
                    return
                }
                // It may have become smaller for a keyboard that is only
                // about to say so.
                if room.height < whole.height, room.width == whole.width {
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                    if up { return }
                }
                whole = room
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { n in
                up = true
                keyboard = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.height ?? 0
            }
            // Not when it begins to hide: the space grows in steps until then.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                up = false
                whole = room
            }
            .onChange(of: slide, initial: true) { pane.slide = slide }
            .onChange(of: up, initial: true) { pane.followsCursor = up }
            .onChange(of: pane.id) { pane.followsCursor = up; pane.slide = slide }
    }
}

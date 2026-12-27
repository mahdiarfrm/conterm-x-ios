import SwiftUI

/// The icon of what runs in a pane, and a mark for what its agent wants.
struct PaneMark: View {
    let info: Cx.PaneInfo?
    /// Instead of a terminal's.
    var block: BlockInfo?
    /// Beside small text.
    var isSmall = false
    private var group: Fleet.Group { .init(info?.agent) }
    var body: some View {
        Group {
            switch block.map({ .symbol($0.symbol) }) ?? Program.icon(info) {
            case .mark(let m): Image(m).resizable().renderingMode(.template).scaledToFit().frame(width: isSmall ? 14 : 17, height: isSmall ? 14 : 17)
            case .symbol(let s): Image(systemName: s).font(.system(size: isSmall ? 12 : 15, weight: .medium))
            }
        }
        .modifier(Breathing(isOn: group == .working))
        .frame(width: isSmall ? 20 : Grid.icon, height: isSmall ? 20 : Grid.icon)
        .overlay(alignment: .topTrailing) {
            if group == .waiting || group == .done { Circle().fill(group.tint).frame(width: isSmall ? 6 : 8, height: isSmall ? 6 : 8) }
        }
        .accessibilityElement().accessibilityLabel(block.map { Text($0.type) } ?? (group == .idle ? Text("Terminal") : Text(group.title)))
    }
}

/// The icon of an agent at work fades out and in, and needs no room beside it.
private struct Breathing: ViewModifier {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        if isOn, !still { content.phaseAnimator([1, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) } } else { content }
    }
}

/// An agent at work.
struct Working: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View { Image(systemName: "ellipsis").symbolEffect(.variableColor.iterative, options: .repeat(.continuous), isActive: !still) }
}

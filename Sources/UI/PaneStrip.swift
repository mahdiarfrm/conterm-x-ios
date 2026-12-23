import SwiftUI

/// The icon of what runs in a pane, and a mark for what its agent wants.
struct PaneMark: View {
    let info: Cx.PaneInfo?
    /// Beside small text.
    var isSmall = false
    private var group: Fleet.Group { .init(info?.agent) }
    var body: some View {
        Group {
            switch Program.icon(info) {
            case .mark(let m): Image(m).resizable().renderingMode(.template).scaledToFit().frame(width: isSmall ? 14 : 17, height: isSmall ? 14 : 17)
            case .symbol(let s): Image(systemName: s).font(.system(size: isSmall ? 12 : 15, weight: .medium))
            }
        }
        .modifier(Breathing(isOn: group == .working))
        .frame(width: isSmall ? 20 : Grid.icon, height: isSmall ? 20 : Grid.icon)
        .overlay(alignment: .topTrailing) {
            if group == .waiting || group == .done { Circle().fill(group.tint).frame(width: isSmall ? 6 : 8, height: isSmall ? 6 : 8) }
        }
        .accessibilityElement().accessibilityLabel(group == .idle ? Text("Terminal") : Text(group.title))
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

/// The terminals of a session, one touch away: a tab's together, and a line
/// between tabs.
struct PaneStrip: View {
    let session: SessionModel
    static let height: CGFloat = 38
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var space

    var body: some View {
        ViewThatFits(in: .horizontal) {
            items
            ScrollViewReader { scroll in
                ScrollView(.horizontal) { items }
                    .scrollIndicators(.hidden)
                    .onChange(of: session.pane, initial: true) { was, now in
                        withAnimation(was == now || still ? nil : .snappy) { scroll.scrollTo(now, anchor: .center) }
                    }
            }
        }
    }

    private var items: some View {
        HStack(spacing: 0) {
            ForEach(session.tabs) { tab in
                if tab.id != session.tabs.first?.id { Capsule().fill(.primary.opacity(0.2)).frame(width: 1, height: 16).padding(.horizontal, 3) }
                ForEach(tab.tree.panes, id: \.self) { p in item(p, in: tab).id(p) }
            }
        }
    }

    private func item(_ p: String, in tab: SessionTab) -> some View {
        let here = p == session.pane
        return Button { withAnimation(still ? nil : .snappy) { session.pane = p } } label: {
            PaneMark(info: session.machine.panes[p])
                .frame(width: 44, height: Self.height)
                .background { if here { Capsule().fill(Color.primary.opacity(0.18)).padding(.vertical, 4).matchedGeometryEffect(id: "here", in: space) } }
                .contentShape(.rect)
        }
        .accessibilityLabel(session.title(of: p, in: tab)).accessibilityAddTraits(here ? .isSelected : [])
    }
}

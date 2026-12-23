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
    let overview: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 0) {
            Button(action: overview) { Image(systemName: "square.grid.2x2").font(.callout.weight(.medium)).frame(width: 46, height: 46).contentShape(.rect) }
                .accessibilityLabel("All Terminals")
            line
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        ForEach(session.tabs) { tab in
                            if tab.id != session.tabs.first?.id { line }
                            ForEach(tab.tree.panes, id: \.self) { p in item(p, in: tab).id(p) }
                        }
                    }
                    .padding(.horizontal, 5)
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                .onChange(of: session.pane, initial: true) { was, now in
                    withAnimation(was == now || still ? nil : .snappy) { scroll.scrollTo(now, anchor: .center) }
                }
            }
        }
        .buttonStyle(KeyStyle())
    }

    private var line: some View { Capsule().fill(.primary.opacity(0.2)).frame(width: 1, height: 18) }

    private func item(_ p: String, in tab: SessionTab) -> some View {
        let here = p == session.pane, title = session.title(of: p, in: tab)
        return Button { withAnimation(still ? nil : .snappy) { session.pane = p } } label: {
            HStack(spacing: 6) {
                PaneMark(info: session.machine.panes[p])
                if here { Text(title).font(.footnote.weight(.semibold)).lineLimit(1).frame(maxWidth: 130).fixedSize() }
            }
            .padding(.leading, 4).padding(.trailing, here ? 11 : 4)
            .frame(height: 36)
            .background { if here { Capsule().fill(.primary.opacity(0.14)) } }
            .frame(minWidth: 40, minHeight: 46).contentShape(.rect)
        }
        .accessibilityLabel(title).accessibilityAddTraits(here ? .isSelected : [])
    }
}

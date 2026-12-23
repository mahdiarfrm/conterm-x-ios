import SwiftUI

/// The icon of what runs in a pane, and a mark for what its agent wants.
struct PaneMark: View {
    let info: Cx.PaneInfo?
    private var group: Fleet.Group { .init(info?.agent) }
    var body: some View {
        Group {
            switch Program.icon(info) {
            case .mark(let m): Image(m).resizable().renderingMode(.template).scaledToFit().frame(width: 17, height: 17)
            case .symbol(let s): Image(systemName: s).font(.system(size: 15, weight: .medium))
            }
        }
        .frame(width: Grid.icon, height: Grid.icon)
        .overlay(alignment: .topTrailing) {
            switch group {
            case .waiting, .done: Circle().fill(group.tint).frame(width: 8, height: 8)
            case .working: Working().font(.system(size: 13, weight: .heavy)).offset(x: 5, y: -4)
            case .idle: EmptyView()
            }
        }
        .accessibilityElement().accessibilityLabel(group == .idle ? Text("Terminal") : Text(group.title))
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

import SwiftUI

/// What the pill of a session opens into: its terminals, or the actions that
/// are needed less often, and under both a row with the frequent ones.
struct SessionPanel: View {
    enum Page { case terminals, more }

    let model: SessionModel
    let machine: MachineModel
    let isSending: Bool
    let actions: SessionPill.Actions
    @Binding var page: Page
    /// Closes the panel, then does it. Some actions have a use for the
    /// keyboard themselves, or none at all: those don't get the old one back.
    let run: (_ keyboard: Bool, _ action: @escaping () -> Void) -> Void
    /// Whether all of the page is in sight, so that a drag on it has nothing
    /// to scroll.
    @Binding var fits: Bool
    @State private var editor = GroupEditor()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            Button { run(false) { CommandPalette.shared.open() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").frame(width: Grid.icon)
                    Text("Search or Run")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Color.detail).padding(.horizontal, 8).frame(minHeight: 44)
                .background(Color.primary.opacity(0.08), in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(Pressed()).padding(.horizontal, 8).padding(.bottom, 6)
            ZStack(alignment: .top) {
                switch page {
                case .terminals: Scrolled(fits: $fits, start: model.pane) { terminals }.transition(turn(.leading))
                case .more: Scrolled(fits: $fits, start: nil) { more }.transition(turn(.trailing))
                }
            }
            .clipped()
            bar
        }
        .moves(with: model.tabs.map { [$0.id, $0.group?.id, $0.group?.name] })
        .names(editor)
    }

    private func turn(_ edge: Edge) -> AnyTransition {
        still ? .opacity : .opacity.combined(with: .offset(x: edge == .leading ? -36 : 36))
    }

    // MARK: Terminals

    @ViewBuilder private var terminals: some View {
        let places = Dictionary(model.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        ForEach(SessionLayout.sections(model.tabs)) { section in
            if let g = section.group {
                GroupHeading(group: g, panes: section.tabs.map(\.id), session: model.ref.session, machine: machine, editor: editor)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color.detail).padding(.horizontal, 12).padding(.top, 4)
            }
            ForEach(section.tabs) { tab in
                if isSplit, tab.id != section.tabs.first?.id { Divider().padding(.horizontal, 12).padding(.vertical, 4) }
                if tab.tree.panes.count > 1, model.tabs.count > 1 {
                    Text("\(tab.title), \(tab.tree.panes.count) splits").font(.caption.weight(.semibold)).foregroundStyle(Color.detail).lineLimit(1)
                        .padding(.horizontal, 12).padding(.top, 6).accessibilityAddTraits(.isHeader)
                }
                ForEach(tab.tree.panes, id: \.self) { p in
                    Button { run(true) { model.pane = p } } label: { row(p, in: tab) }.buttonStyle(Pressed())
                        .contextMenu { GroupMenu(pane: p, group: tab.group, session: model.ref.session, machine: machine, editor: editor) }
                        .accessibilityAddTraits(p == model.pane ? .isSelected : [])
                        .modifier(Following(order: places[p] ?? 0))
                        .id(p)
                }
            }
        }
    }

    /// Tabs are told apart only where one of them holds several terminals.
    private var isSplit: Bool { model.tabs.contains { $0.tree.panes.count > 1 } }

    private func row(_ p: String, in tab: SessionTab) -> some View {
        let info = machine.info(p), here = p == model.pane, title = model.title(of: p, in: tab), group = Fleet.Group(info?.agent)
        // A command that runs by itself, only where no agent speaks for the pane.
        let work = group == .idle ? PaneActivity(info) : nil
        return HStack(spacing: 10) {
            PaneMark(info: info, block: machine.block(p))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(here ? .semibold : .regular)
                HStack(spacing: 0) {
                    // The words are for those that want something or are busy.
                    if group == .waiting || group == .working { Text(group.title).foregroundStyle(group == .waiting ? group.tint : Color.detail).layoutPriority(1) }
                    if let work {
                        HStack(spacing: 5) {
                            DotMotion(work.figure, size: 15)
                            Text(work.title)
                            Text(work.began, style: .timer).monospacedDigit()
                        }
                        .layoutPriority(1)
                        if machine.block(p) != nil || machine.host(of: p) != nil || Program.place(info, under: title) != nil { Text(verbatim: " · ").fixedSize() }
                    }
                    if let b = machine.block(p) { Text(b.type.prefix(1).uppercased() + b.type.dropFirst()) }
                    if let h = machine.host(of: p) {
                        if group == .waiting || group == .working || machine.block(p) != nil { Text(verbatim: " · ").fixedSize() }
                        Text(SessionLink(machine: h, session: "").machine).layoutPriority(1)
                        if Program.place(info, under: title) != nil, group != .waiting, group != .working { Text(verbatim: " · ").fixedSize() }
                    }
                    if let place = Program.place(info, under: title) {
                        if group == .waiting || group == .working { Text(verbatim: " · ").fixedSize() }
                        Text(place).truncationMode(.head)
                    }
                }
                .font(.caption).foregroundStyle(Color.detail)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if here { Image(systemName: "checkmark").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6).frame(minHeight: 50).contentShape(.rect)
        .background { if here { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.primary.opacity(0.12)) } }
        .accessibilityElement(children: .combine)
    }

    // MARK: More

    /// It can't be typed in, so nothing is sent to it.
    private var isBlock: Bool { model.pane.map(model.isBlock) ?? false }
    @ViewBuilder private var more: some View {
        let none = model.pane == nil, isBlock = isBlock
        wide("Review Changes", "arrow.triangle.branch", 0) { actions.open("review") }.disabled(none)
        wide("To Do", "checkmark.rectangle.stack", 1) { actions.open("todo") }.disabled(none)
        wide("Checks", "checkmark.seal", 2) { actions.open("checks") }.disabled(none)
        Divider().padding(.horizontal, 12).padding(.vertical, 4)
        wide("Split Right", "rectangle.split.2x1", 3, actions.right).disabled(none)
        wide("Split Down", "rectangle.split.1x2", 4, actions.down).disabled(none)
        Divider().padding(.horizontal, 12).padding(.vertical, 4)
        wide("Send File", "doc", 5, actions.files).disabled(isSending || none || isBlock)
        if let transfers = actions.transfers { wide("Transfers", "arrow.up.arrow.down", 6, transfers) }
        wide("Copy Tab Link", "link", 7, actions.link).disabled(none)
        if let p = model.pane {
            GroupMenu(pane: p, group: model.tab?.group, session: model.ref.session, machine: machine, editor: editor)
                .labelStyle(WideLabel()).buttonStyle(Pressed()).modifier(Following(order: 8))
        }
        wide("Rename Session", "pencil", 8, actions.rename)
        Divider().padding(.horizontal, 12).padding(.vertical, 4)
        wide("Close Terminal", "xmark", 9, role: .destructive, actions.close).foregroundStyle(.red).disabled(none)
    }

    private func wide(_ title: LocalizedStringKey, _ symbol: String, _ order: Int, role: ButtonRole? = nil, _ f: @escaping () -> Void) -> some View {
        Button(role: role) { run(true, f) } label: { Wide(title: title, symbol: symbol) }
            .buttonStyle(Pressed()).modifier(Following(order: order))
    }

    /// A menu's label, to look like the buttons around it.
    private struct WideLabel: LabelStyle {
        func makeBody(configuration c: Configuration) -> some View {
            HStack(spacing: 10) {
                c.icon.frame(width: Grid.icon)
                c.title
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(minHeight: 44).contentShape(.rect)
        }
    }

    private struct Wide: View {
        let title: LocalizedStringKey
        let symbol: String
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: Grid.icon)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(minHeight: 44).contentShape(.rect).opacity(isEnabled ? 1 : 0.4)
        }
    }

    // MARK: The bar

    private var bar: some View {
        VStack(spacing: 0) {
            Divider().padding(.horizontal, 20)
            HStack(alignment: .top, spacing: 0) {
                tool("New Tab", "plus", 0) { run(true, actions.tab) }
                tool("Message", "square.and.pencil", 1) { run(false, actions.message) }.disabled(model.pane == nil || isBlock)
                tool("Photo", "photo", 2) { run(true, actions.photos) }.disabled(isSending || model.pane == nil || isBlock).accessibilityLabel("Send Photo")
                tool("Files", "folder", 3) { run(true, actions.browse) }.accessibilityLabel("Browse Files")
                tool(page == .more ? "Terminals" : "More", page == .more ? "terminal" : "ellipsis", 4) {
                    withAnimation(still ? .easeInOut(duration: 0.2) : Motion.move) { page = page == .more ? .terminals : .more }
                }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            // The bar has to leave room for the list above it.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Capsule().fill(Color.detail.opacity(0.5)).frame(width: 36, height: 4).padding(.top, 2).padding(.bottom, 8).accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    private func tool(_ title: LocalizedStringKey, _ symbol: String, _ order: Int, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Tool(title: title, symbol: symbol) }
            .buttonStyle(Pressed(depth: 0.92)).modifier(Following(order: order + 2))
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private struct Tool: View {
        let title: LocalizedStringKey
        let symbol: String
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.body.weight(.medium)).frame(height: 24).contentTransition(.symbolEffect(.replace))
                Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect).opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// A page as high as what is on it, or as there is room, and then it scrolls
/// under soft edges.
private struct Scrolled<Content: View>: View {
    @Binding var fits: Bool
    /// What has to be in sight at first.
    let start: String?
    @ViewBuilder let content: Content
    @State private var over = Over()
    private struct Over: Equatable { var top = false, bottom = false }

    var body: some View {
        UpTo(height: 420) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) { content }.padding(.horizontal, 8).padding(.bottom, 6)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Over.self) { g in
                    .init(top: g.contentOffset.y > 1, bottom: g.contentSize.height - g.contentOffset.y - g.containerSize.height > 1)
                } action: { _, now in over = now; fits = !now.top && !now.bottom }
                .onAppear { if let start { reader.scrollTo(start) } }
            }
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(over.top ? 0 : 1), .black], startPoint: .top, endPoint: .bottom).frame(height: 24)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(over.bottom ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 24)
            }
            .animation(.easeOut(duration: 0.15), value: over)
        }
    }
}

/// As high as its content would like to be, but never higher than the room it
/// is offered. A scroll view alone always takes all of it.
struct UpTo: Layout {
    let height: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = subviews.first?.sizeThatFits(.init(width: proposal.width, height: nil)) else { return .zero }
        return .init(width: proposal.width ?? s.width, height: min(s.height, height, max(0, proposal.height ?? .infinity)))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: b.origin, proposal: .init(b.size))
    }
}

/// Pushes its content up and out by `cut`, so that its lower edge stays under
/// the finger that pushes.
struct Folding: Layout {
    var cut: CGFloat
    var animatableData: CGFloat { get { cut } set { cut = newValue } }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let s = subviews.first?.sizeThatFits(proposal) else { return .zero }
        return .init(width: s.width, height: max(0, s.height - cut))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let s = subviews.first else { return }
        let size = s.sizeThatFits(proposal)
        s.place(at: .init(x: b.minX, y: b.maxY - size.height), proposal: .init(size))
    }
}

/// Comes after the panel that it is on, one a little after the other.
private struct Following: ViewModifier {
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var still
    func body(content: Content) -> some View {
        content
            .opacity(here || still ? 1 : 0).offset(y: here || still ? 0 : -10)
            .onAppear { withAnimation(Motion.move.delay(0.04 + 0.022 * Double(min(order, 7)))) { here = true } }
    }
}

/// Fits the panel above the keyboard where there is room for both. Where there
/// isn't, as on a phone on its side, the keyboard goes while the panel is open
/// and comes back after it.
struct KeyboardAside: ViewModifier {
    let isOpen: Bool
    let room: CGFloat
    /// Whether what had the keyboard gets it back.
    let returns: Bool
    let pane: PaneModel?
    @State private var held = Held()
    private final class Held { weak var view: UIView? }
    static let least: CGFloat = 300

    func body(content: Content) -> some View {
        content
            .onChange(of: isOpen && room > 0 && room < Self.least) { _, isTight in
                guard isTight, held.view == nil, let window = pane?.view.window, let v = Self.responder(in: window) else { return }
                held.view = v
                v.resignFirstResponder()
            }
            .onChange(of: isOpen) { _, open in
                guard !open, let v = held.view else { return }
                held.view = nil
                guard returns else { return }
                // Another terminal may have been chosen meanwhile.
                if v is TerminalSurfaceView { pane?.view.focusKeyboard() } else { v.becomeFirstResponder() }
            }
    }
    private static func responder(in v: UIView) -> UIView? {
        v.isFirstResponder ? v : v.subviews.lazy.compactMap { responder(in: $0) }.first
    }
}

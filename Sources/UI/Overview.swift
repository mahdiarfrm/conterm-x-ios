import SwiftUI

/// Every terminal as a small picture of its screen: this session's by tab,
/// then the other sessions, those that wait first.
struct Overview: View {
    let fleet: Fleet
    let session: SessionModel
    let pick: (SessionRef, String) -> Void
    let close: () -> Void
    let frames: CardFrames
    static let space = "overview"

    struct Part: Identifiable {
        var id: String
        /// Over the first part of its kind.
        var heading: String?
        /// The session's name, its number and its machine.
        var title: String?
        var number: Int?
        var note: String?
        /// The group that begins here, and a pane of each tab in it.
        var group: SessionTab.Group?
        var members: [String] = []
        /// A tab with several terminals.
        var split: String?
        var ref: SessionRef
        var cells: [Cell]
    }
    struct Cell: Identifiable { var id: String, title: String, place: String?, group: SessionTab.Group? }
    @State private var editor = GroupEditor()

    var body: some View {
        ScrollViewReader { scroll in
            list.onAppear { if let p = session.pane { scroll.scrollTo(p) } }
        }
        .scrollIndicators(.hidden).scrollEdgeEffectStyle(.soft, for: .all)
        // A bar, for what scrolls under it to fade before it meets the title.
        .safeAreaBar(edge: .top, spacing: 0) {
            HStack {
                Text("Terminals").font(.title2.bold()).foregroundStyle(Color.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { RoundFace(symbol: "xmark") }.buttonStyle(Pressed(depth: 0.9))
                    .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Close").keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Grid.margin).padding(.vertical, 2)
        }
        .coordinateSpace(.named(Self.space))
        .background { Ground() }
        .accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
        .names(editor)
        // An arrangement changed on the Mac is no event of its own.
        .onAppear { fleet.machines.forEach { $0.refresh() } }
    }

    private var list: some View {
        let parts = Self.parts(session, fleet)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(parts) { p in
                    if let h = p.heading { Text(h).font(.title3.weight(.semibold)).foregroundStyle(Color.text).lineLimit(1).padding(.top, 20).accessibilityAddTraits(.isHeader) }
                    if let t = p.title {
                        HStack(spacing: 6) {
                            if let n = p.number { SessionNumber(number: n) }
                            Text(t).foregroundStyle(Color.text)
                            if let n = p.note { Text(n).foregroundStyle(Color.detail) }
                        }
                        .font(.subheadline.weight(.medium)).lineLimit(1).padding(.top, 12).accessibilityAddTraits(.isHeader)
                    }
                    if let g = p.group, let m = fleet[p.ref.machine] {
                        GroupHeading(group: g, panes: p.members, session: p.ref.session, machine: m, editor: editor)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.text).padding(.top, 10)
                    }
                    if let s = p.split { Text(s).font(.footnote.weight(.medium)).foregroundStyle(Color.detail).lineLimit(1).padding(.top, 10).accessibilityAddTraits(.isHeader) }
                    if let m = fleet[p.ref.machine] {
                        LazyVGrid(columns: [.init(.adaptive(minimum: 150, maximum: 260), spacing: 12, alignment: .top)], spacing: 16) {
                            ForEach(p.cells) { c in
                                let here = p.ref == session.ref && c.id == session.pane
                                Button { pick(p.ref, c.id) } label: { PaneCard(machine: m, cell: c, isHere: here, frames: frames) }
                                    .buttonStyle(Pressed()).accessibilityAddTraits(here ? .isSelected : []).id(c.id).transition(.swap)
                                    .contextMenu {
                                        GroupMenu(pane: c.id, group: c.group, session: p.ref.session, machine: m, editor: editor)
                                        Button("Copy Tab Link", systemImage: "link") { copy(m.link(to: p.ref.session, pane: c.id)) }
                                    }
                            }
                        }
                        .padding(.top, 10)
                    }
                }
            }
            .moves(with: parts.flatMap { [$0.id] + $0.cells.map(\.id) })
            .padding(.horizontal, Grid.margin).padding(.bottom, 32)
        }
    }

    static func parts(_ s: SessionModel, _ fleet: Fleet) -> [Part] {
        var all = parts(of: s.tabs, s.ref, s.machine)
        if !all.isEmpty { all[0].heading = s.name.isEmpty ? String(localized: "This Session") : s.name }
        for (g, items) in Fleet.grouped(fleet.items().filter { $0.ref != s.ref }) {
            var first = true
            for i in items {
                guard let m = fleet[i.machine] else { continue }
                var its = parts(of: m.tabs[i.session.id] ?? [], i.ref, m)
                guard !its.isEmpty else { continue }
                if first { its[0].heading = g.name }
                its[0].title = m.name(of: i.session)
                its[0].number = i.session.number
                its[0].note = fleet.machines.count > 1 ? m.machine.name : nil
                all += its
                first = false
            }
        }
        return all
    }

    /// Group by group. A tab gets a heading of its own where there are several
    /// terminals in it; the others are together.
    private static func parts(of tabs: [SessionTab], _ ref: SessionRef, _ m: MachineModel) -> [Part] {
        var all: [Part] = []
        for section in SessionLayout.sections(tabs) {
            var group = section.group, joins = false
            for t in section.tabs {
                let cells = t.tree.panes.map { p in
                    let title = m.title(of: p, in: t)
                    return Cell(id: p, title: title, place: Program.place(m.info(p), under: title), group: t.group)
                }
                if cells.count == 1, joins { all[all.count - 1].cells += cells; continue }
                joins = cells.count == 1
                all.append(.init(id: "\(ref) \(t.id)", group: group, members: section.tabs.map(\.id), split: joins ? nil : String(localized: "\(t.title), \(cells.count) splits"), ref: ref, cells: cells))
                group = nil
            }
        }
        return all
    }
}

/// Where the pictures are, for a terminal to shrink into and grow out of.
@MainActor
final class CardFrames {
    private var all: [String: CGRect] = [:]
    subscript(_ pane: String) -> CGRect? { get { all[pane] } set { all[pane] = newValue } }
}

/// A terminal between its picture in the overview and the whole screen.
struct Zooming: ViewModifier, @preconcurrency Animatable {
    let card: CGRect?
    /// 0 is in the card, 1 is the screen.
    var open: Double
    /// What is over the terminal's first line, and not in the picture.
    let top: Double
    let still: Bool
    var animatableData: Double { get { open } set { open = newValue } }

    func body(content: Content) -> some View {
        GeometryReader { g in
            let safe = g.safeAreaInsets
            let whole = CGRect(x: -safe.leading, y: -safe.top, width: g.size.width + safe.leading + safe.trailing, height: g.size.height + safe.top + safe.bottom)
            // One that has scrolled away is met in the middle.
            let from = card.flatMap { $0.intersects(whole) ? $0 : nil } ?? whole.insetBy(dx: whole.width * 0.25, dy: whole.height * 0.35)
            let p = still ? 1 : open
            let r = CGRect(x: from.minX + (whole.minX - from.minX) * p, y: from.minY + (whole.minY - from.minY) * p,
                           width: max(1, from.width + (whole.width - from.width) * p), height: max(1, from.height + (whole.height - from.height) * p))
            let small = r.width / whole.width, first = top + (-safe.top - top) * p
            content
                .scaleEffect(small, anchor: .topLeading)
                .offset(x: r.minX + safe.leading * small, y: r.minY - first * small)
                .mask {
                    RoundedRectangle(cornerRadius: p > 0.995 ? 0 : Grid.corner + 26 * max(0, p), style: .continuous)
                        .frame(width: r.width, height: r.height).position(x: r.midX + safe.leading, y: r.midY + safe.top).ignoresSafeArea()
                }
                // Black grows over black: its edge tells it apart until it is there.
                .overlay {
                    RoundedRectangle(cornerRadius: Grid.corner + 26 * max(0, p), style: .continuous).strokeBorder(Color.text.opacity(0.22 * min(1, max(0, 1 - p) * 8)), lineWidth: 1)
                        .frame(width: r.width, height: r.height).position(x: r.midX + safe.leading, y: r.midY + safe.top).ignoresSafeArea().allowsHitTesting(false)
                }
                // The last of it is the picture.
                .opacity(min(1, max(0, still ? open : open * 6)))
        }
    }
}

private struct PaneCard: View {
    let machine: MachineModel
    let cell: Overview.Cell
    let isHere: Bool
    let frames: CardFrames
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Grid.corner, style: .continuous)
        VStack(spacing: 6) {
            Glance(machine: machine, pane: cell.id)
                .frame(height: 176).frame(maxWidth: .infinity)
                .background(Color(uiColor: .terminal), in: shape).clipShape(shape)
                .overlay { shape.strokeBorder(Color.text.opacity(isHere ? 0.9 : 0.14), lineWidth: isHere ? 2 : 0.5).moves(Motion.quick, with: isHere) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Overview.space)) } action: { frames[cell.id] = $0 }
            VStack(spacing: 1) {
                HStack(spacing: 4) {
                    PaneMark(info: machine.info(cell.id), block: machine.block(cell.id))
                    Text(cell.title).font(.footnote.weight(isHere ? .semibold : .medium))
                }
                .foregroundStyle(Color.text)
                // The folder is at the end of it.
                if let p = cell.place { Text(p).font(.caption).foregroundStyle(Color.detail).truncationMode(.head) }
            }
            .lineLimit(1)
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

/// The end of a terminal's screen, small, read again when it prints.
private struct Glance: View {
    let machine: MachineModel
    let pane: String
    @State private var text: String?
    var body: some View {
        GeometryReader { g in
            // As wide as the terminal is; a very wide one is cut rather than
            // made too small to tell anything.
            let columns = Double(min(max(machine.info(pane)?.size.cols ?? 54, 40), 90)), size = (g.size.width - 20) / columns / 0.602
            let rows = max(1, Int((g.size.height - 20) / (size * 1.2)))
            Text(text ?? "").font(.system(size: size, design: .monospaced)).foregroundStyle(Color.text.opacity(0.85))
                // Only the first one fades in; later ones just are there.
                .opacity(text == nil ? 0 : 1).animation(Motion.fade, value: text == nil)
                .lineLimit(rows).fixedSize()
                .padding(10).frame(width: g.size.width, height: g.size.height, alignment: .topLeading).clipped()
                .task(id: machine.info(pane)?.changed) {
                    if text != nil { do { try await Task.sleep(for: .seconds(1)) } catch { return } }
                    if let t = try? await machine.screen(pane, last: rows) { text = t }
                }
        }
        .accessibilityHidden(true)
    }
}

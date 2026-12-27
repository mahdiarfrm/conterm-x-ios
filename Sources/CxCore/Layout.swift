import Foundation

/// How a session's panes are arranged, read from the record the Mac app keeps.
/// The names of the fields are those of `SessionStore` in conterm-x.
indirect enum PaneTree: Equatable, Sendable {
    case pane(String)
    case split(axis: Cx.Axis, fraction: Double, PaneTree, PaneTree)

    var panes: [String] {
        switch self {
        case .pane(let id): [id]
        case .split(_, _, let a, let b): a.panes + b.panes
        }
    }

    /// Without the panes that are gone; nil when none is left.
    func keeping(_ ids: Set<String>) -> PaneTree? {
        switch self {
        case .pane(let id): return ids.contains(id) ? self : nil
        case .split(let axis, let f, let a, let b):
            guard let a = a.keeping(ids) else { return b.keeping(ids) }
            guard let b = b.keeping(ids) else { return a }
            return .split(axis: axis, fraction: f, a, b)
        }
    }

    /// How far down a pane begins when all of it is `height` high, with a
    /// line of one point between splits.
    func top(of id: String, in height: Double) -> Double {
        guard case .split(let axis, let f, let a, let b) = self else { return 0 }
        guard axis == .vertical else { return (a.panes.contains(id) ? a : b).top(of: id, in: height) }
        let first = (height - 1) * f
        return a.panes.contains(id) ? a.top(of: id, in: first) : first + 1 + b.top(of: id, in: height - 1 - first)
    }
    func splitting(_ id: String, _ axis: Cx.Axis, with new: String) -> PaneTree? {
        switch self {
        case .pane(let mine): return mine == id ? .split(axis: axis, fraction: 0.5, self, .pane(new)) : nil
        case .split(let x, let f, let a, let b):
            if let a = a.splitting(id, axis, with: new) { return .split(axis: x, fraction: f, a, b) }
            if let b = b.splitting(id, axis, with: new) { return .split(axis: x, fraction: f, a, b) }
            return nil
        }
    }
}

struct SessionTab: Identifiable, Equatable, Sendable {
    var title: String
    /// The user named it, so what runs in it doesn't.
    var named: Bool
    var tree: PaneTree
    /// The group it is in, the same one on every device.
    var group: Group?
    struct Group: Equatable, Sendable, Decodable { var id, name: String }
    /// By its first pane: tabs have no ID of their own in the record.
    var id: String { tree.panes[0] }
}

/// Tabs that follow each other in one group, or in none.
struct TabSection: Identifiable, Equatable, Sendable {
    var group: SessionTab.Group?
    var tabs: [SessionTab]
    var name: String? { group?.name }
    var id: String { tabs[0].id }
}

enum SessionLayout {
    /// `groups` are in the Mac's order. An app from before it was in the record
    /// leaves it out, and its tabs then are in no group.
    private struct Window: Decodable { var tabs: [Tab]; var selectedIndex: Int?; var groups: [SessionTab.Group]? }
    private struct Tab: Decodable { var title: String; var customTitle: Bool?; var tree: Node?; var groupID: String? }
    private indirect enum Node: Decodable {
        case leaf(String?), split(String, Double, Node, Node)
        private enum Key: String, CodingKey { case kind, paneID, axis, fraction, first, second }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            if try c.decode(String.self, forKey: .kind) == "split" {
                self = .split(try c.decode(String.self, forKey: .axis), try c.decode(Double.self, forKey: .fraction),
                              try c.decode(Node.self, forKey: .first), try c.decode(Node.self, forKey: .second))
            } else { self = .leaf(try c.decodeIfPresent(String.self, forKey: .paneID)) }
        }
        var tree: PaneTree? {
            switch self {
            case .leaf(let id): return id.map(PaneTree.pane)
            case .split(let axis, let f, let a, let b):
                guard let a = a.tree else { return b.tree }
                guard let b = b.tree else { return a }
                return .split(axis: Cx.Axis(rawValue: axis) ?? .horizontal, fraction: min(max(f, 0.1), 0.9), a, b)
            }
        }
    }

    /// The tabs of a session in the order the Mac shows them: those in no group,
    /// then group by group. `live` are the panes with a shell; one that has
    /// none but is saved comes back when it is opened, so it is in there too.
    static func tabs(_ s: Cx.SessionInfo, live: Set<String>) -> [SessionTab] {
        // Of one on another machine the server knows only the place.
        let live = live.union((s.hosts ?? [:]).keys)
        let window = s.layout.flatMap { try? JSONDecoder().decode(Window.self, from: $0) }
        var groups = window?.groups ?? []
        var tabs = (window?.tabs ?? []).compactMap { t in
            t.tree?.tree?.keeping(live).map { SessionTab(title: t.title, named: t.customTitle ?? false, tree: $0, group: groups.first { $0.id == t.groupID }) }
        }
        var placed = Set(tabs.flatMap(\.tree.panes))
        // Made since the app last wrote the layout.
        for p in s.added ?? [] where live.contains(p.pane) && !placed.contains(p.pane) {
            placed.insert(p.pane)
            if let beside = p.beside, let i = tabs.firstIndex(where: { $0.tree.panes.contains(beside) }),
               let t = tabs[i].tree.splitting(beside, p.axis ?? .horizontal, with: p.pane) {
                tabs[i].tree = t
            } else { tabs.append(.init(title: folder(p.cwd) ?? s.title, named: false, tree: .pane(p.pane))) }
        }
        for id in s.panes where live.contains(id) && !placed.contains(id) {
            placed.insert(id)
            tabs.append(.init(title: s.title, named: false, tree: .pane(id)))
        }
        // Changed on some device since the app last wrote the layout.
        for r in s.regroups ?? [] {
            if let id = r.group, let name = r.name {
                if let i = groups.firstIndex(where: { $0.id == id }) { if r.panes == nil { groups[i].name = name } }
                else if r.panes != nil { groups.append(.init(id: id, name: name)) }
            }
            for i in tabs.indices {
                if let panes = r.panes {
                    if tabs[i].tree.panes.contains(where: panes.contains) { tabs[i].group = groups.first { $0.id == r.group } }
                } else if tabs[i].group?.id == r.group, let name = r.name { tabs[i].group?.name = name }
            }
        }
        return tabs.filter { $0.group == nil } + groups.flatMap { g in tabs.filter { $0.group?.id == g.id } }
    }

    static func sections(_ tabs: [SessionTab]) -> [TabSection] {
        var all: [TabSection] = []
        for (i, t) in tabs.enumerated() {
            if i > 0, tabs[i - 1].group?.id == t.group?.id { all[all.count - 1].tabs.append(t) } else { all.append(.init(group: t.group, tabs: [t])) }
        }
        return all
    }

    /// The end of a path: the folder, and the one it is in, which tells the
    /// project when the folder is only a part of one.
    static func place(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        var parts = path.split(separator: "/").map(String.init)
        if parts.count > 1, ["Users", "home"].contains(parts[0]) { parts.replaceSubrange(0..<2, with: ["~"]) }
        else if parts.first == "root" { parts[0] = "~" }
        else if parts.count < 3 { return "/" + parts.joined(separator: "/") }
        return parts.suffix(2).joined(separator: "/")
    }

    static func folder(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        return (path as NSString).lastPathComponent
    }
}

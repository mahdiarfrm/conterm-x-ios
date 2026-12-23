import Foundation
#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
import ActivityKit
#endif

/// What a Live Activity shows: the agents that want something, those at work,
/// and those that just finished. Built into the app and its extension.
struct LiveState: Codable, Hashable, Sendable {
    enum Phase: String, Codable, Sendable { case waiting, working, done }
    struct Row: Codable, Hashable, Sendable, Identifiable {
        /// The session's.
        var id: String
        var machine: UUID
        var name: String
        /// Its machine, where there are several.
        var place: String?
        /// `Mark-` and a name is an image, anything else a symbol.
        var icon: String
        var phase: Phase
        /// Nil when it was at work before the app looked.
        var since: Date?
        var url: URL { LiveLink.url(machine: machine, session: id) }
    }
    /// Those who wait first, and no more than there is room for.
    var rows: [Row]
    var more = 0
    /// When the app stopped looking. Nothing counts on after it.
    var asOf: Date?
}

/// Opens a session from outside the app.
enum LiveLink {
    static func url(machine: UUID, session: String) -> URL {
        var c = URLComponents()
        c.scheme = "conterm-x"; c.host = "session"
        c.queryItems = [.init(name: "machine", value: machine.uuidString), .init(name: "id", value: session)]
        return c.url!
    }
    static func read(_ url: URL) -> (machine: UUID, session: String)? {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.scheme == "conterm-x", c.host == "session" else { return nil }
        func value(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        guard let m = value("machine").flatMap(UUID.init), let s = value("id"), !s.isEmpty else { return nil }
        return (m, s)
    }
}

#if canImport(ActivityKit) && !targetEnvironment(macCatalyst)
struct LiveAttributes: ActivityAttributes { typealias ContentState = LiveState }
#endif

import Foundation

/// How well something fits what is being searched for.
enum Finder {
    /// Nil when a word of the query is nowhere in it. The title counts for more
    /// than what else is known, the beginning of a word for more than its middle.
    static func score(_ query: String, title: String, also: [String] = []) -> Double? {
        let words = plain(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return 0 }
        let title = plain(title), also = also.map(plain)
        var sum = 0.0
        for w in words {
            guard let s = Self.title(w, title) ?? also.compactMap({ other(w, $0) }).max() else { return nil }
            sum += s
        }
        // Of two that fit as well, the shorter one is nearer to what was typed.
        return sum / Double(words.count) - min(9, Double(title.count) / 10)
    }

    /// The best first, and those that fit as well in the order they came.
    static func best<T>(_ all: [T], for query: String, title: (T) -> String, also: (T) -> [String] = { _ in [] }) -> [T] {
        var found: [(place: Int, score: Double, item: T)] = []
        for (n, x) in all.enumerated() {
            if let s = score(query, title: title(x), also: also(x)) { found.append((n, s, x)) }
        }
        found.sort { $0.score == $1.score ? $0.place < $1.place : $0.score > $1.score }
        return found.map(\.item)
    }

    private static func title(_ w: String, _ t: String) -> Double? {
        if t.hasPrefix(w) { return 100 }
        if begins(w, t) { return 80 }
        if t.contains(w) { return 60 }
        // `nt` for New Tab: letters left out, but not the first of a word.
        return w.count > 1 && initials(w, t) ? 45 : nil
    }
    private static func other(_ w: String, _ t: String) -> Double? { begins(w, t) ? 40 : t.contains(w) ? 25 : nil }

    private static func parts(_ t: String) -> [Substring] { t.split { !$0.isLetter && !$0.isNumber } }
    private static func begins(_ w: String, _ t: String) -> Bool { t.hasPrefix(w) || parts(t).contains { $0.hasPrefix(w) } }
    private static func initials(_ w: String, _ t: String) -> Bool { String(parts(t).compactMap(\.first)).hasPrefix(w) }
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}

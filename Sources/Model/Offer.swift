import Foundation

/// A page that a program on a machine wants the user to see, by `cx open`. A
/// file it offers that way is a `Transfer`.
struct Offer: Identifiable {
    enum What: Equatable {
        case file(String), page(URL)
        /// A page that only the machine itself can open.
        case local(URL)
    }
    let id = UUID()
    let what: What
    let machine: String

    static func read(_ s: String?) -> What? {
        guard let s else { return nil }
        if s.hasPrefix("/") { return fileName(s) == nil ? nil : .file(s) }
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased()), let h = u.host()?.lowercased(), !h.isEmpty else { return nil }
        return ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(h) || h.hasSuffix(".localhost") ? .local(u) : .page(u)
    }
    /// The last part of a path, as a name that is safe to save under here.
    static func fileName(_ path: String) -> String? {
        let n = String((path.split(separator: "/").last ?? "").unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        return n.isEmpty || n == "." || n == ".." ? nil : n
    }
}

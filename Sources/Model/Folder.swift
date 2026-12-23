import Foundation

/// A folder of a machine, as it was when it was read.
struct Folder: Equatable, Sendable {
    struct Entry: Identifiable, Hashable, Sendable {
        enum Kind: Sendable { case folder, file, other }
        var path: String
        var kind: Kind
        var bytes: Int64
        var changed: Date
        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
        var isHidden: Bool { name.hasPrefix(".") }
    }
    var path: String
    var entries: [Entry]

    /// Lists a folder, or the home folder. macOS and Linux have different
    /// `stat`s, made to say the same here: mode, bytes, time and name. No name
    /// holds a slash, so one ends each, whatever else is in it.
    static func command(_ path: String?) -> String {
        """
        cd \(path.map(MachineModel.quoted) ?? "") && ls -A . > /dev/null && printf '%s/\\n' "$(pwd)" || exit 1
        if stat -c %f . > /dev/null 2>&1; then set -- -c '%f %s %Y %n/'; else set -- -f '%Xp %z %m %N/'; fi
        find . -maxdepth 1 ! -name . -exec stat -L "$@" {} + 2> /dev/null
        exit 0
        """
    }

    static func read(_ data: Data) -> Folder? {
        var parts = String(decoding: data, as: UTF8.self).components(separatedBy: "/\n")
        guard parts.count > 1 else { return nil }
        // Of the top folder, whose path is a slash, only that is left.
        let path = parts.removeFirst(), at = path.hasPrefix("/") && path != "/" ? path : "/"
        let entries = parts.compactMap { p -> Entry? in
            let f = p.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
            guard f.count == 4, let mode = Int(f[0], radix: 16), let bytes = Int64(f[1]), let time = Double(f[2]), f[3].hasPrefix("./"), f[3].count > 2 else { return nil }
            let kind: Entry.Kind = switch mode & 0o170000 { case 0o040000: .folder; case 0o100000: .file; default: .other }
            return .init(path: (at == "/" ? "/" : at + "/") + f[3].dropFirst(2), kind: kind, bytes: bytes, changed: Date(timeIntervalSince1970: time))
        }
        return .init(path: at, entries: entries)
    }

    enum Order: String, CaseIterable, Identifiable { case name, newest, largest; var id: Self { self } }

    /// Folders first, but among the newest everything is.
    func sorted(by order: Order, hidden: Bool, search: String = "") -> [Entry] {
        entries.filter { (hidden || !$0.isHidden) && (search.isEmpty || $0.name.localizedStandardContains(search)) }.sorted { a, b in
            if order != .newest, (a.kind == .folder) != (b.kind == .folder) { return a.kind == .folder }
            if order == .newest, a.changed != b.changed { return a.changed > b.changed }
            if order == .largest, a.kind != .folder, a.bytes != b.bytes { return a.bytes > b.bytes }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// The folders above one and itself, without the top.
    static func trail(_ path: String) -> [String] {
        var all: [String] = [], at = ""
        for p in path.split(separator: "/") { at += "/" + p; all.append(at) }
        return all
    }
}

extension MachineModel {
    /// What is in a folder there; nil is the home folder.
    func folder(_ path: String?) async throws -> Folder {
        let c = try await machine.open()
        defer { c.close() }
        return try await withTaskCancellationHandler {
            var r = Cx.Request(op: .pipe)
            r.text = Folder.command(path)
            _ = try await c.ask(r)
            c.send(.input, Data())
            var said = Data()
            while let (kind, d) = try await c.next() {
                try Task.checkCancellation()
                if kind == .output { said += d }
                if kind == .json {
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                    guard r.ok, r.exitCode == 0, let f = Folder.read(said) else { throw LinkError(Self.why(r.text ?? r.error ?? "")) }
                    return f
                }
            }
            try Task.checkCancellation()
            throw LinkError("The connection was lost.")
        } onCancel: { c.close() }
    }
    private static func why(_ said: String) -> String {
        if said.contains("not permitted") { return String(localized: "The computer doesn't let Conterm X read this folder. On a Mac, allow it in System Settings, under Privacy & Security, Files & Folders.") }
        if said.contains("denied") { return String(localized: "Your account there may not read this folder.") }
        if said.contains("No such file") || said.contains("can't cd") { return String(localized: "The folder is not there any more.") }
        return said.isEmpty ? String(localized: "The folder could not be read.") : said
    }
}

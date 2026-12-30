import Foundation

/// Blocks that are no terminals, on a machine whose server has them.
extension MachineModel {
    private func block(_ q: BlockRequest) async throws -> Cx.Reply {
        let c = try await machine.open()
        defer { c.close() }
        var r = Cx.Request(op: .block)
        r.block = q
        return try await c.ask(r)
    }

    func view(of id: String) async throws -> BlockView { try await look(at: id).view }
    /// With its state, which a page of its own may want. `row`: more of that one
    /// instead, for a row that says there is a view of it.
    func look(at id: String, row: String? = nil) async throws -> (view: BlockView, state: JSON) {
        let info = try await block(.init(.inspect, id: id))
        guard let contract = info.contract, contract.isVisible,
              let v = try await block(.init(.call, id: id, method: BlockView.method.name, args: row.map { .object(["of": .text($0)]) })).result
        else { throw LinkError(String(localized: "It has nothing to show.")) }
        do { return (try BlockView(v, of: contract), info.blocks?.first?.state ?? .object([:])) } catch { throw LinkError("\(error)") }
    }
    @discardableResult func call(_ c: BlockView.Call, of id: String) async throws -> JSON {
        try await block(.init(.call, id: id, method: c.method, args: c.args)).result ?? .null
    }
    /// What an image in a view is made of.
    func picture(_ p: BlockView.Part) async throws -> Data {
        if let d = p.data { return Data(base64Encoded: d) ?? Data() }
        guard let file = p.file else { return Data() }
        let to = try await copy(of: file)
        defer { try? FileManager.default.removeItem(at: to.deletingLastPathComponent()) }
        return try Data(contentsOf: to)
    }
    /// A file of the machine in a folder of its own, under its name, by which
    /// others know what it is. Whoever asks for it removes the folder.
    func copy(of file: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("block-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var isWhole = false
        defer { if !isWhole { try? FileManager.default.removeItem(at: folder) } }
        let to = folder.appendingPathComponent((file as NSString).lastPathComponent), most: Int64 = 64 << 20
        try await withThrowingTaskGroup(of: Void.self) { g in
            let (sizes, size) = AsyncStream<Int64>.makeStream()
            g.addTask { [machine] in
                defer { size.finish() }
                try await machine.fetch(file, into: to, stamp: nil, began: { _, n, _ in size.yield(n); size.finish() }, progress: { _ in })
            }
            // Known before the first of it comes.
            for await n in sizes where n > most { g.cancelAll(); throw LinkError(String(localized: "It is too large to look into.")) }
            try await g.waitForAll()
        }
        isWhole = true
        return to
    }
    /// Its folder is that of the pane it opens beside.
    func open(_ type: String, beside pane: String) async throws -> String? {
        guard host(of: pane) != nil else { return try await block(.init(.open, type: type, beside: pane)).block }
        let far = try asked(for: pane)
        let r = try await far.block(.init(.open, type: type, folder: far.folder(of: pane)))
        guard let new = r.block else { return nil }
        try await place(new, from: far, beside: pane, .horizontal, type: r.contract?.isAttachable == true ? nil : type)
        return new
    }
}

extension BlockInfo {
    var symbol: String { switch type { case "review": "arrow.triangle.branch"; case "todo": "checkmark.rectangle.stack"; case "checks": "checkmark.seal"; default: state["folder"] == nil ? "square.dashed" : "folder" } }
    /// What it is called before it has said so itself.
    var name: String {
        state["folder"]?.text.map { $0 == "/" ? $0 : ($0 as NSString).lastPathComponent } ?? type.prefix(1).uppercased() + type.dropFirst()
    }
}
extension BlockView {
    /// Its beginning, where only text can be shown.
    func text(last: Int) -> String {
        ([title] + (parts != nil ? known.flatMap(\.lines) : rows?.map(\.title) ?? [text ?? note ?? ""])).prefix(last).joined(separator: "\n")
    }
}
private extension BlockView.Part {
    var lines: [String] { (text.map { [$0] } ?? rows?.map(\.title) ?? [title ?? about ?? ""]).filter { !$0.isEmpty } }
}

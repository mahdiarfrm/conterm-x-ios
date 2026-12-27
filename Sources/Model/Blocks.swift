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

    func view(of id: String) async throws -> BlockView {
        guard let contract = try await block(.init(.inspect, id: id)).contract, contract.isVisible,
              let v = try await block(.init(.call, id: id, method: BlockView.method.name)).result
        else { throw LinkError(String(localized: "It has nothing to show.")) }
        do { return try BlockView(v, of: contract) } catch { throw LinkError("\(error)") }
    }
    func call(_ c: BlockView.Call, of id: String) async throws {
        _ = try await block(.init(.call, id: id, method: c.method, args: c.args))
    }
    /// Its folder is that of the pane it opens beside.
    func open(_ type: String, beside pane: String) async throws -> String? {
        guard host(of: pane) != nil else { return try await block(.init(.open, type: type, beside: pane)).block }
        let far = try asked(for: pane)
        guard let new = try await far.block(.init(.open, type: type, folder: far.folder(of: pane))).block else { return nil }
        try await place(new, from: far, beside: pane, .horizontal, type: type)
        return new
    }
}

extension BlockInfo {
    var symbol: String { state["folder"] == nil ? "square.dashed" : "folder" }
    /// What it is called before it has said so itself.
    var name: String {
        state["folder"]?.text.map { $0 == "/" ? $0 : ($0 as NSString).lastPathComponent } ?? type.prefix(1).uppercased() + type.dropFirst()
    }
}
extension BlockView {
    /// Its beginning, where only text can be shown.
    func text(last: Int) -> String {
        ([title] + (rows?.map(\.title) ?? [text ?? note ?? ""])).prefix(last).joined(separator: "\n")
    }
}

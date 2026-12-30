import Foundation
import Observation

/// What is being said about the changes of files, by the row that each is of. It
/// stays while other files are looked at, and follows its line: whoever makes
/// the changes may go on meanwhile.
@MainActor @Observable final class Remarks {
    struct Draft: Equatable {
        enum About: Equatable { case line(Changes.Line), note(String) }
        var about: About, text = ""
        var isSending = false
        var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    }
    private var drafts: [String: Draft] = [:]

    subscript(row: String) -> Draft? { drafts[row] }

    func begin(at l: Changes.Line, of row: String) {
        guard l.kind != .gap, drafts[row]?.isSending != true else { return }
        // What was typed goes along to the line that is meant.
        if case .line = drafts[row]?.about { drafts[row]?.about = .line(l) } else { drafts[row] = .init(about: .line(l)) }
    }
    func begin(_ a: BlockView.Action, in n: BlockView.Note, of row: String) {
        guard let into = a.into, drafts[row]?.isSending != true else { return }
        drafts[row] = .init(about: .note(n.id), text: a.call.args?[into]?.text ?? n.text)
    }
    func type(_ s: String, of row: String) { if drafts[row]?.isSending == false { drafts[row]?.text = s } }
    func cancel(_ row: String) { drafts[row] = nil }

    /// The changes, or what was said about them, are others now.
    func follow(_ part: BlockView.Part, _ changes: Changes, of row: String) {
        switch drafts[row]?.about {
        case .line(let l): if let i = changes.place(of: l) { drafts[row]?.about = .line(changes.lines[i]) } else { drafts[row] = nil }
        case .note(let id): if part.notes?.contains(where: { $0.id == id }) != true { drafts[row] = nil }
        case nil: break
        }
    }

    func finish(_ row: String, in part: BlockView.Part, send: (BlockView.Call) async -> Bool) async {
        guard let d = drafts[row], !d.isSending, !d.isEmpty, let call = call(for: d, in: part) else { return }
        drafts[row]?.isSending = true
        // Refused, it stays, or it would have to be typed again.
        if await send(call) { drafts[row] = nil } else { drafts[row]?.isSending = false }
    }
    private func call(for d: Draft, in part: BlockView.Part) -> BlockView.Call? {
        let text = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch d.about {
        case .line(let l): return part.call(saying: text, about: l)
        case .note(let id):
            guard let a = part.notes?.first(where: { $0.id == id })?.actions?.first(where: { $0.into != nil }), let into = a.into else { return nil }
            return .init(a.call.method, a.call.filled(into, text))
        }
    }
}

import UIKit

/// The keyboard repeats a held delete only while there is text before the
/// cursor, and only a text input can say that there is. What is really there
/// belongs to the program at the other end, so the keyboard is told of a long
/// text that stands for it: deleting shortens it, typing makes it longer.
struct StandInText {
    static let full = 20_000
    private(set) var length = Self.full

    mutating func typed(_ n: Int) { length = min(length + n, 2 * Self.full) }
    mutating func deleted(_ n: Int) { length = max(length - n, 0) }
    /// Not in the middle of a repeat, which a sudden change could end.
    mutating func refill() { length = Self.full }

    /// Words of two letters, since a long hold deletes by the word. With
    /// hyphens: after a space the keyboard could make a full stop of the next.
    func text(_ r: Range<Int>) -> String {
        String(r.clamped(to: 0..<length).map { $0 % 3 == 2 ? "-" : "x" })
    }
}

final class StandInPosition: UITextPosition {
    let at: Int
    init(_ at: Int) { self.at = at }
}
final class StandInRange: UITextRange {
    let range: Range<Int>
    init(_ r: Range<Int>) { range = r }
    override var start: UITextPosition { StandInPosition(range.lowerBound) }
    override var end: UITextPosition { StandInPosition(range.upperBound) }
    override var isEmpty: Bool { range.isEmpty }
}

extension TerminalSurfaceView: UITextInput {
    private func at(_ p: UITextPosition?) -> Int { min(max(0, (p as? StandInPosition)?.at ?? standIn.length), standIn.length) }
    private func range(_ r: UITextRange?) -> Range<Int> {
        let a = at(r?.start), b = at(r?.end)
        return min(a, b)..<max(a, b)
    }

    func text(in range: UITextRange) -> String? { standIn.text(self.range(range)) }
    func replace(_ range: UITextRange, withText text: String) {
        let r = self.range(range)
        // Only the end is where the cursor is.
        if r.upperBound == standIn.length { delete(r.count) }
        if !text.isEmpty { insertText(text) }
    }

    var selectedTextRange: UITextRange? {
        get { StandInRange(marked ?? standIn.length..<standIn.length) }
        set { marked = newValue.map(range).flatMap { $0.isEmpty ? nil : $0 } }
    }

    // What is being composed isn't shown: it is typed once it is settled.
    var markedTextRange: UITextRange? { composed.isEmpty ? nil : StandInRange(standIn.length..<standIn.length) }
    var markedTextStyle: [NSAttributedString.Key: Any]? { get { nil } set { _ = newValue } }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange) { composed = markedText ?? "" }
    func unmarkText() {
        let s = composed
        composed = ""
        if !s.isEmpty { insertText(s) }
    }

    var beginningOfDocument: UITextPosition { StandInPosition(0) }
    var endOfDocument: UITextPosition { StandInPosition(standIn.length) }
    func textRange(from a: UITextPosition, to b: UITextPosition) -> UITextRange? { StandInRange(min(at(a), at(b))..<max(at(a), at(b))) }
    func position(from p: UITextPosition, offset: Int) -> UITextPosition? {
        let to = at(p) + offset
        return to < 0 || to > standIn.length ? nil : StandInPosition(to)
    }
    func position(from p: UITextPosition, in d: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        position(from: p, offset: d == .left || d == .up ? -offset : offset)
    }
    func compare(_ a: UITextPosition, to b: UITextPosition) -> ComparisonResult { at(a) < at(b) ? .orderedAscending : at(a) > at(b) ? .orderedDescending : .orderedSame }
    func offset(from a: UITextPosition, to b: UITextPosition) -> Int { at(b) - at(a) }
    func position(within r: UITextRange, farthestIn d: UITextLayoutDirection) -> UITextPosition? { d == .left || d == .up ? r.start : r.end }
    func characterRange(byExtending p: UITextPosition, in d: UITextLayoutDirection) -> UITextRange? {
        let i = at(p)
        return d == .left || d == .up ? StandInRange(max(0, i - 1)..<i) : StandInRange(i..<min(standIn.length, i + 1))
    }
    func baseWritingDirection(for p: UITextPosition, in d: UITextStorageDirection) -> NSWritingDirection { .leftToRight }
    func setBaseWritingDirection(_ w: NSWritingDirection, for r: UITextRange) {}

    /// Where the cursor is, for what the system places beside it.
    func caretRect(for p: UITextPosition) -> CGRect {
        guard let c = controller?.cursor else { return .zero }
        return CGRect(x: 0, y: c.bottom - c.line, width: 1, height: c.line)
    }
    func firstRect(for r: UITextRange) -> CGRect { caretRect(for: r.end) }
    func selectionRects(for r: UITextRange) -> [UITextSelectionRect] { [] }
    func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
    func closestPosition(to point: CGPoint, within r: UITextRange) -> UITextPosition? { r.end }
    func characterRange(at point: CGPoint) -> UITextRange? { nil }

    // The space bar, held and moved, moves the cursor by a character at a time.
    func beginFloatingCursor(at point: CGPoint) { floated = point.x }
    func updateFloatingCursor(at point: CGPoint) {
        guard let from = floated, let w = controller?.cellWidth, w > 0 else { return }
        let n = Int((point.x - from) / w)
        guard n != 0 else { return }
        floated = from + CGFloat(n) * w
        moveCursor(by: n)
    }
    func endFloatingCursor() { floated = nil }
}

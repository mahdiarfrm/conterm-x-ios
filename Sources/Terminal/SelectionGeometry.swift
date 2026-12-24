import CoreGraphics
import Foundation

/// Where the cells of a terminal are, in points of its view.
struct CellGrid: Equatable {
    /// A place between two cells: before `column`, or after the last one of
    /// the row when it is the number of columns. Rows count from the first
    /// one shown.
    struct Edge: Equatable { var row, column: Int }

    var origin: CGPoint
    var cell: CGSize
    var columns, rows: Int

    /// The edge nearest to a point, always one that is shown.
    func edge(at p: CGPoint) -> Edge {
        .init(row: min(max(0, Int(((p.y - origin.y) / cell.height).rounded(.down))), rows - 1),
              column: min(max(0, Int(((p.x - origin.x) / cell.width).rounded())), columns))
    }

    /// Where the pointer has to be for libghostty to begin or end a selection
    /// at an edge. It takes a cell in when the pointer is past 60 % of it, so
    /// the left of a cell is the edge before it, from either side. `nudged` is
    /// the same edge at another point: it ignores a pointer that hasn't moved.
    func pointer(at e: Edge, nudged: Bool = false) -> CGPoint {
        let isLast = e.column >= columns
        let part = isLast ? (nudged ? 0.75 : 0.9) : (nudged ? 0.35 : 0.2)
        return .init(x: origin.x + (CGFloat(isLast ? columns - 1 : e.column) + part) * cell.width,
                     y: origin.y + (CGFloat(e.row) + 0.5) * cell.height)
    }

    /// The line between the two cells.
    func line(at e: Edge) -> CGRect {
        .init(x: origin.x + CGFloat(e.column) * cell.width, y: origin.y + CGFloat(e.row) * cell.height, width: 0, height: cell.height)
    }
}

/// The part of a selection that can be seen.
struct SelectionSpan: Equatable {
    enum Side { case start, end }

    /// Nil when it is scrolled out above.
    var start: CellGrid.Edge?
    /// Nil when it is scrolled out below.
    var end: CellGrid.Edge?

    /// From what libghostty tells: the first cell shown of those selected, and
    /// how many further the last one is, which may be below the last row.
    init(offset: Int, length: Int, startsAbove: Bool, columns: Int, rows: Int) {
        let last = offset + length
        start = startsAbove ? nil : .init(row: offset / columns, column: offset % columns)
        end = last / columns >= rows ? nil : .init(row: last / columns, column: last % columns + 1)
    }

    /// Which end is at an edge, after a drag that may have taken one past the
    /// other. The end of a row and the start of the next are one place.
    func side(at e: CellGrid.Edge, columns: Int) -> Side {
        func place(_ e: CellGrid.Edge) -> Int { e.row * columns + e.column }
        guard let start else { return .end }
        guard let end else { return .start }
        return abs(place(start) - place(e)) < abs(place(end) - place(e)) ? .start : .end
    }

    /// The rows it covers, or the cells of a single one.
    func rect(in grid: CellGrid, visible: CGRect) -> CGRect {
        let top = start.map { grid.line(at: $0) }, bottom = end.map { grid.line(at: $0) }
        let minY = top?.minY ?? visible.minY, maxY = max(minY, bottom?.maxY ?? visible.maxY)
        if let top, let bottom, start?.row == end?.row { return .init(x: top.minX, y: minY, width: bottom.minX - top.minX, height: maxY - minY) }
        return .init(x: visible.minX, y: minY, width: visible.width, height: maxY - minY)
    }
}

/// Where the menu points: over the selection, or else under it, and only when
/// there is no room at either in the middle of it.
struct MenuPlace: Equatable {
    enum Side { case above, below, within }
    static let room: CGFloat = 60

    var side: Side
    var point: CGPoint

    /// `covered` is by the selection and its handles.
    init(beside covered: CGRect, in visible: CGRect) {
        let x = min(max(covered.midX, visible.minX), visible.maxX)
        if covered.minY - visible.minY >= Self.room {
            side = .above; point = .init(x: x, y: min(covered.minY, visible.maxY))
        } else if visible.maxY - covered.maxY >= Self.room {
            side = .below; point = .init(x: x, y: max(covered.maxY, visible.minY))
        } else {
            side = .within; point = .init(x: visible.midX, y: visible.midY)
        }
    }
}

/// How fast the history goes by while a finger is near an edge.
enum EdgeScroll {
    /// Rows a second, more than none towards the older ones.
    static func speed(at y: CGFloat, from began: CGFloat, in visible: CGRect) -> CGFloat {
        let zone = min(40, visible.height / 4)
        guard zone > 0 else { return 0 }
        func rate(_ depth: CGFloat) -> CGFloat { let d = min(depth / zone, 1.5); return 4 + 24 * d * d }
        // A handle may be there already when it is touched.
        if y < visible.minY + zone, began - y > 8 { return rate(visible.minY + zone - y) }
        if y > visible.maxY - zone, y - began > 8 { return -rate(y - visible.maxY + zone) }
        return 0
    }
}

/// Programs draw over what is selected, and libghostty keeps the cells.
enum SelectedText {
    /// Whether most of its lines are still there. Not all: a clock or a
    /// spinner among them is no reason to lose the rest.
    static func holds(_ old: String, in new: String) -> Bool {
        func lines(_ s: String) -> [String] {
            s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let was = lines(old), now = Set(lines(new))
        return was.filter(now.contains).count * 2 >= was.count
    }
}

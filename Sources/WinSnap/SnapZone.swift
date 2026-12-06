import AppKit

/// Where a dragged window lands. Frames are computed in Cocoa coordinates.
enum SnapZone: Equatable {
    case maximize
    case leftHalf, rightHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird
    /// Any grid cell, from the top-edge layout picker: `span` columns starting at `col`
    /// out of `cols`, in row `row` of `rows` (row 0 is the bottom row).
    case cell(col: Int, span: Int, cols: Int, row: Int, rows: Int)

    /// Screens at least this wide relative to their height count as ultrawide (21:9 is 2.39).
    static let wideAspect: CGFloat = 1.9

    /// The zone for a cursor position, or nil when the cursor is not at an edge.
    /// `screenFrame` is the full screen frame (including menu bar and Dock area).
    static func detect(mouse m: CGPoint, screenFrame f: CGRect) -> SnapZone? {
        let t = Settings.edgeThreshold
        let cornerH = f.height * Settings.cornerFraction
        let cornerW = f.width * Settings.cornerFraction / 2

        let atLeft = m.x <= f.minX + t
        let atRight = m.x >= f.maxX - t - 1
        let atTop = m.y >= f.maxY - t - 1
        let atBottom = m.y <= f.minY + t

        if atLeft {
            if m.y >= f.maxY - cornerH { return .topLeft }
            if m.y <= f.minY + cornerH { return .bottomLeft }
            return .leftHalf
        }
        if atRight {
            if m.y >= f.maxY - cornerH { return .topRight }
            if m.y <= f.minY + cornerH { return .bottomRight }
            return .rightHalf
        }
        if atTop {
            if m.x <= f.minX + cornerW { return .topLeft }
            if m.x >= f.maxX - cornerW { return .topRight }
            return .maximize
        }
        if atBottom, Settings.bottomEdgeThirds, f.width / f.height >= wideAspect {
            let third = f.width / 3
            if m.x < f.minX + third { return .leftThird }
            if m.x < f.minX + 2 * third { return .centerThird }
            return .rightThird
        }
        return nil
    }

    /// The target frame inside `visible` (the screen's visibleFrame, which excludes the
    /// menu bar and Dock when they are shown). Column and row edges are rounded from the
    /// same grid lines, so neighbouring zones share an edge exactly with no overlap.
    func frame(in visible: CGRect, gap: CGFloat) -> CGRect {
        // (column, span, columns, row, rows); Cocoa y grows upwards, so row 0 is the bottom row.
        let (col, span, cols, row, rows): (Int, Int, Int, Int, Int) = switch self {
        case .maximize:    (0, 1, 1, 0, 1)
        case .leftHalf:    (0, 1, 2, 0, 1)
        case .rightHalf:   (1, 1, 2, 0, 1)
        case .topLeft:     (0, 1, 2, 1, 2)
        case .topRight:    (1, 1, 2, 1, 2)
        case .bottomLeft:  (0, 1, 2, 0, 2)
        case .bottomRight: (1, 1, 2, 0, 2)
        case .leftThird:   (0, 1, 3, 0, 1)
        case .centerThird: (1, 1, 3, 0, 1)
        case .rightThird:  (2, 1, 3, 0, 1)
        case let .cell(col, span, cols, row, rows): (col, span, cols, row, rows)
        }
        let x0 = (visible.minX + visible.width * CGFloat(col) / CGFloat(cols)).rounded()
        let x1 = (visible.minX + visible.width * CGFloat(col + span) / CGFloat(cols)).rounded()
        let y0 = (visible.minY + visible.height * CGFloat(row) / CGFloat(rows)).rounded()
        let y1 = (visible.minY + visible.height * CGFloat(row + 1) / CGFloat(rows)).rounded()
        let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        return rect.insetBy(dx: gap / 2, dy: gap / 2)
    }
}

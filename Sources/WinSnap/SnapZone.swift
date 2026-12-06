import AppKit

/// Where a dragged window lands. Frames are computed in Cocoa coordinates.
enum SnapZone: Equatable {
    case maximize
    case leftHalf, rightHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird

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
    /// menu bar and Dock when they are shown).
    func frame(in visible: CGRect, gap: CGFloat) -> CGRect {
        let v = visible.insetBy(dx: gap / 2, dy: gap / 2)
        let halfW = v.width / 2
        let halfH = v.height / 2
        let thirdW = v.width / 3

        let rect: CGRect
        switch self {
        case .maximize:    rect = v
        case .leftHalf:    rect = CGRect(x: v.minX, y: v.minY, width: halfW, height: v.height)
        case .rightHalf:   rect = CGRect(x: v.midX, y: v.minY, width: halfW, height: v.height)
        case .topLeft:     rect = CGRect(x: v.minX, y: v.midY, width: halfW, height: halfH)
        case .topRight:    rect = CGRect(x: v.midX, y: v.midY, width: halfW, height: halfH)
        case .bottomLeft:  rect = CGRect(x: v.minX, y: v.minY, width: halfW, height: halfH)
        case .bottomRight: rect = CGRect(x: v.midX, y: v.minY, width: halfW, height: halfH)
        case .leftThird:   rect = CGRect(x: v.minX, y: v.minY, width: thirdW, height: v.height)
        case .centerThird: rect = CGRect(x: v.minX + thirdW, y: v.minY, width: thirdW, height: v.height)
        case .rightThird:  rect = CGRect(x: v.minX + 2 * thirdW, y: v.minY, width: thirdW, height: v.height)
        }
        return rect.insetBy(dx: gap / 2, dy: gap / 2).integral
    }
}

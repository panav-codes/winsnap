import AppKit

/// One layout in the picker: the zones its cells snap to.
struct SnapLayout {
    let cells: [SnapZone]

    /// Mostly side-by-side layouts. Ultrawide screens get thirds and a wide centre;
    /// other screens get a quarters grid instead.
    static func layouts(forAspect aspect: CGFloat) -> [SnapLayout] {
        func col(_ c: Int, _ span: Int, of cols: Int) -> SnapZone {
            .cell(col: c, span: span, cols: cols, row: 0, rows: 1)
        }
        let halves = SnapLayout(cells: [col(0, 1, of: 2), col(1, 1, of: 2)])
        let twoThirdsLeft = SnapLayout(cells: [col(0, 2, of: 3), col(2, 1, of: 3)])
        let twoThirdsRight = SnapLayout(cells: [col(0, 1, of: 3), col(1, 2, of: 3)])
        if aspect >= SnapZone.wideAspect {
            let thirds = SnapLayout(cells: [col(0, 1, of: 3), col(1, 1, of: 3), col(2, 1, of: 3)])
            let wideCentre = SnapLayout(cells: [col(0, 1, of: 4), col(1, 2, of: 4), col(3, 1, of: 4)])
            return [halves, thirds, twoThirdsLeft, twoThirdsRight, wideCentre]
        }
        let quarters = SnapLayout(cells: [
            .cell(col: 0, span: 1, cols: 2, row: 1, rows: 2), .cell(col: 1, span: 1, cols: 2, row: 1, rows: 2),
            .cell(col: 0, span: 1, cols: 2, row: 0, rows: 2), .cell(col: 1, span: 1, cols: 2, row: 0, rows: 2),
        ])
        return [halves, twoThirdsLeft, twoThirdsRight, quarters]
    }
}

/// Windows 11 snap layouts: drag a window to the top edge and a small bar of layouts
/// drops down below the menu bar. Release over a cell to snap the window there.
@MainActor
final class LayoutPicker {
    private let panel: NSPanel
    private let view = LayoutPickerView()
    private(set) var isShowing = false
    private var screen: NSScreen?
    /// All cells of the layout under the cursor, after `zone(at:)`; Snap Assist fills the rest.
    private(set) var hitLayout: [SnapZone]?
    /// Where the panel sits once shown (Cocoa coordinates), for hit testing.
    private var shownFrame: CGRect = .zero

    init() {
        panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        view.autoresizingMask = [.width, .height]
        blur.addSubview(view)
        panel.contentView = blur
    }

    /// Drops the picker down at the top centre of `screen`.
    func show(on screen: NSScreen) {
        if isShowing, self.screen == screen { return }
        let aspect = screen.frame.width / max(screen.frame.height, 1)
        view.layouts = SnapLayout.layouts(forAspect: aspect)
        view.tileSize = CGSize(width: 96, height: max(36, (96 / aspect).rounded()))
        view.highlighted = nil
        let size = view.contentSize
        // Sit below the menu bar even when it auto-hides: it slides down while the
        // pointer is at the top edge and would otherwise cover the picker.
        let menuBar = max(screen.frame.maxY - screen.visibleFrame.maxY,
                          NSApp.mainMenu?.menuBarHeight ?? 0, NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        let top = screen.frame.maxY - menuBar - 8
        shownFrame = CGRect(x: (screen.frame.midX - size.width / 2).rounded(), y: top - size.height,
                            width: size.width, height: size.height)
        self.screen = screen
        isShowing = true

        panel.setFrame(shownFrame.offsetBy(dx: 0, dy: 10), display: false)
        view.frame = CGRect(origin: .zero, size: size)
        view.needsDisplay = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(shownFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    func hide() {
        guard isShowing else { return }
        isShowing = false
        screen = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShowing else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    /// Whether the cursor is on or around the picker, or between it and the top edge,
    /// so it stays open while the cursor travels down to it.
    func isNear(_ mouse: CGPoint) -> Bool {
        guard isShowing, let screen else { return false }
        let f = shownFrame
        let area = CGRect(x: f.minX - 40, y: f.minY - 30, width: f.width + 80,
                          height: screen.frame.maxY - (f.minY - 30))
        return area.contains(mouse)
    }

    /// The zone of the cell under the cursor, if any, and highlights that cell.
    func zone(at mouse: CGPoint) -> SnapZone? {
        guard isShowing else { return nil }
        let local = CGPoint(x: mouse.x - shownFrame.minX, y: mouse.y - shownFrame.minY)
        let hit = view.cell(at: local)
        if hit != view.highlighted {
            view.highlighted = hit
            view.needsDisplay = true
        }
        hitLayout = hit.map { view.layouts[$0.layout].cells }
        return hit.map { view.layouts[$0.layout].cells[$0.cell] }
    }
}

/// Draws the layout tiles, each split into its cells.
final class LayoutPickerView: NSView {
    struct Hit: Equatable {
        let layout: Int
        let cell: Int
    }

    var layouts: [SnapLayout] = []
    var tileSize = CGSize(width: 96, height: 40)
    var highlighted: Hit?

    private let padding: CGFloat = 10
    private let spacing: CGFloat = 10
    private let cellInset: CGFloat = 1.5

    var contentSize: CGSize {
        let n = CGFloat(layouts.count)
        return CGSize(width: padding * 2 + n * tileSize.width + max(0, n - 1) * spacing,
                      height: padding * 2 + tileSize.height)
    }

    private func tileRect(_ index: Int) -> CGRect {
        CGRect(x: padding + CGFloat(index) * (tileSize.width + spacing), y: padding,
               width: tileSize.width, height: tileSize.height)
    }

    private func cellRect(_ layout: Int, _ cell: Int) -> CGRect {
        layouts[layout].cells[cell].frame(in: tileRect(layout), gap: 0).insetBy(dx: cellInset, dy: cellInset)
    }

    func cell(at point: CGPoint) -> Hit? {
        for l in layouts.indices {
            for c in layouts[l].cells.indices
            where cellRect(l, c).insetBy(dx: -cellInset, dy: -cellInset).contains(point) {
                return Hit(layout: l, cell: c)
            }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        for l in layouts.indices {
            for c in layouts[l].cells.indices {
                let path = NSBezierPath(roundedRect: cellRect(l, c), xRadius: 4, yRadius: 4)
                let isHit = highlighted == Hit(layout: l, cell: c)
                (isHit ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.18)).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(isHit ? 0.8 : 0.35).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
        }
    }
}

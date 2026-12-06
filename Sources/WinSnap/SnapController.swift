import AppKit

/// Watches mouse drags anywhere on screen. When a window is dragged by its title bar to a
/// screen edge, it shows a preview and snaps the window there on release.
///
/// How a title-bar drag is told apart from a resize: after the mouse has moved a few
/// pixels, the window under the cursor is checked. If its origin moved and its size did
/// not, it is being moved. If a snapped window's size changes instead, the other snapped
/// windows that share the edge being dragged are resized along with it (linked resize).
@MainActor
final class SnapController {
    private struct Drag {
        let window: AXWindow
        let startFrame: CGRect      // Accessibility coordinates
        let startMouse: CGPoint     // Cocoa coordinates
        var decided = false
        var isMove = false
        var lastCheck: TimeInterval = 0
        var zone: SnapZone?
        var screen: NSScreen?
    }

    private struct SnapRecord {
        let window: AXWindow
        var snappedFrame: CGRect    // Accessibility coordinates, as the app actually applied it
        let originalSize: CGSize    // size before it was snapped
    }

    private let preview = PreviewOverlay()
    private var monitors: [Any] = []
    private var drag: Drag?
    private var records: [SnapRecord] = []
    private var link: LinkedResize?

    /// A resize of one snapped window that drags its snapped neighbours along.
    private struct LinkedResize {
        struct Entry {
            let window: AXWindow
            let start: CGRect       // Accessibility coordinates, at mouse down
            var applied: CGRect
        }
        var entries: [Entry]        // every window still sitting where it was snapped
        var source: Int?            // the entry the user is resizing, once known
        var lastApply: TimeInterval = 0
    }

    /// Pixels the mouse must travel before we look at the window.
    private let dragSlop: CGFloat = 4
    /// Seconds between window checks while deciding move vs resize.
    private let checkInterval: TimeInterval = 0.03

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }
        let dragged = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated { self?.mouseDragged(at: time) }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }
        monitors = [down, dragged, up].compactMap { $0 }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        drag = nil
        preview.hide()
    }

    // MARK: - Mouse events

    private func mouseDown() {
        drag = nil
        link = nil
        guard Settings.enabled else { return }
        let mouse = NSEvent.mouseLocation
        startLinkSession()
        guard let window = AXWindow.at(point: Coords.toAX(point: mouse)),
              window.pid != getpid(),
              window.isStandard,
              !window.isFullScreen,
              let frame = window.frame else { return }
        drag = Drag(window: window, startFrame: frame, startMouse: mouse)
    }

    private func mouseDragged(at time: TimeInterval) {
        if link != nil, drag?.isMove != true {
            updateLinkedResize(at: time)
        }
        guard var d = drag else { return }
        let mouse = NSEvent.mouseLocation

        if !d.decided {
            guard hypot(mouse.x - d.startMouse.x, mouse.y - d.startMouse.y) >= dragSlop,
                  time - d.lastCheck >= checkInterval else { return }
            d.lastCheck = time
            guard let now = d.window.frame else { drag = nil; return }
            let sizeChanged = abs(now.width - d.startFrame.width) > 1 || abs(now.height - d.startFrame.height) > 1
            let moved = abs(now.minX - d.startFrame.minX) > 1 || abs(now.minY - d.startFrame.minY) > 1
            if sizeChanged {
                drag = nil          // a resize: handled by the linked-resize session, if any
                return
            }
            if moved {
                d.decided = true
                d.isMove = true
                link = nil
                restoreIfSnapped(d, current: now)
            }
        }

        if d.isMove {
            updateZone(&d, mouse: mouse)
        }
        drag = d
    }

    private func mouseUp() {
        finishLinkedResize()
        defer { drag = nil }
        guard let d = drag, d.isMove else { return }
        preview.hide()
        guard let zone = d.zone, let screen = d.screen else { return }

        let sizeBefore = d.window.frame?.size ?? d.startFrame.size
        let target = Coords.toAX(zone.frame(in: screen.visibleFrame, gap: Settings.gap))
        d.window.setFrame(target)

        // Remember what the app actually applied (it may enforce a minimum size).
        let applied = d.window.frame ?? target
        records.removeAll { $0.window.isSame(as: d.window) }
        records.append(SnapRecord(window: d.window, snappedFrame: applied, originalSize: sizeBefore))
        if records.count > 64 { records.removeFirst(records.count - 64) }
    }

    // MARK: - Linked resize

    /// Snapshots the snapped windows that are still exactly where they were snapped.
    private func startLinkSession() {
        guard records.count >= 2 else { return }
        var entries: [LinkedResize.Entry] = []
        records.removeAll { $0.window.frame == nil }        // closed windows
        for record in records {
            guard let frame = record.window.frame, Self.close(frame, record.snappedFrame) else { continue }
            entries.append(.init(window: record.window, start: frame, applied: frame))
        }
        if entries.count >= 2 { link = LinkedResize(entries: entries) }
    }

    private func updateLinkedResize(at time: TimeInterval) {
        guard var l = link, time - l.lastApply >= 1.0 / 60 else { return }
        l.lastApply = time

        if l.source == nil {
            // Find which snapped window the user is resizing: the one whose size changed.
            for (i, e) in l.entries.enumerated() {
                guard let now = e.window.frame else { continue }
                if abs(now.width - e.start.width) > 1 || abs(now.height - e.start.height) > 1 {
                    l.source = i
                    break
                }
                if abs(now.minX - e.start.minX) > 1 || abs(now.minY - e.start.minY) > 1 {
                    link = nil      // it is being moved, not resized
                    return
                }
            }
            guard l.source != nil else { link = l; return }
        }

        let src = l.entries[l.source!]
        guard let now = src.window.frame else { link = nil; return }
        let s = src.start
        let tol = 3 + Settings.gap
        let screen = Self.axScreenFrame(containing: s)

        for i in l.entries.indices where i != l.source {
            let p = l.entries[i].start
            if let screen, !screen.contains(CGPoint(x: p.midX, y: p.midY)) { continue }
            var minX = p.minX, maxX = p.maxX, minY = p.minY, maxY = p.maxY

            if abs(now.maxX - s.maxX) > 0.5 {            // right edge dragged
                if abs(p.minX - s.maxX) <= tol { minX = now.maxX + (p.minX - s.maxX) }
                else if abs(p.maxX - s.maxX) <= tol { maxX = now.maxX }
            }
            if abs(now.minX - s.minX) > 0.5 {            // left edge dragged
                if abs(p.maxX - s.minX) <= tol { maxX = now.minX - (s.minX - p.maxX) }
                else if abs(p.minX - s.minX) <= tol { minX = now.minX }
            }
            if abs(now.maxY - s.maxY) > 0.5 {            // bottom edge dragged (AX y grows down)
                if abs(p.minY - s.maxY) <= tol { minY = now.maxY + (p.minY - s.maxY) }
                else if abs(p.maxY - s.maxY) <= tol { maxY = now.maxY }
            }
            if abs(now.minY - s.minY) > 0.5 {            // top edge dragged
                if abs(p.maxY - s.minY) <= tol { maxY = now.minY - (s.minY - p.maxY) }
                else if abs(p.minY - s.minY) <= tol { minY = now.minY }
            }

            let target = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).integral
            guard target.width >= 50, target.height >= 50, target != l.entries[i].applied else { continue }
            l.entries[i].window.setFrame(target)
            l.entries[i].applied = target
        }
        link = l
    }

    /// After a linked resize, the new frames count as snapped, so the windows stay linked
    /// and still restore their old size when dragged away.
    private func finishLinkedResize() {
        defer { link = nil }
        guard let l = link, l.source != nil else { return }
        for e in l.entries {
            guard let frame = e.window.frame,
                  let index = records.firstIndex(where: { $0.window.isSame(as: e.window) }) else { continue }
            records[index].snappedFrame = frame
        }
    }

    private static func close(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The full frame, in Accessibility coordinates, of the screen holding most of `rect`.
    private static func axScreenFrame(containing rect: CGRect) -> CGRect? {
        let center = Coords.toCocoa(rect).origin.applying(.init(translationX: rect.width / 2, y: rect.height / 2))
        return Coords.screen(containing: center).map { Coords.toAX($0.frame) }
    }

    // MARK: - Helpers

    private func updateZone(_ d: inout Drag, mouse: CGPoint) {
        guard let screen = Coords.screen(containing: mouse) else { return }
        let zone = SnapZone.detect(mouse: mouse, screenFrame: screen.frame)
        guard zone != d.zone || screen != d.screen else { return }
        d.zone = zone
        d.screen = screen
        if let zone {
            preview.show(frame: zone.frame(in: screen.visibleFrame, gap: Settings.gap), growingFrom: mouse)
        } else {
            preview.hide()
        }
    }

    /// Windows behaviour: dragging a snapped window away gives it back its old size, with
    /// the cursor kept at the same relative spot along the title bar.
    private func restoreIfSnapped(_ d: Drag, current: CGRect) {
        guard Settings.restoreOnUnsnap,
              let index = records.firstIndex(where: { $0.window.isSame(as: d.window) }) else { return }
        let record = records.remove(at: index)
        guard abs(d.startFrame.minX - record.snappedFrame.minX) <= 3,
              abs(d.startFrame.minY - record.snappedFrame.minY) <= 3,
              abs(d.startFrame.width - record.snappedFrame.width) <= 3,
              abs(d.startFrame.height - record.snappedFrame.height) <= 3 else { return }

        let mouseAX = Coords.toAX(point: NSEvent.mouseLocation)
        let fraction = current.width > 0 ? (mouseAX.x - current.minX) / current.width : 0.5
        let newSize = record.originalSize
        let newOrigin = CGPoint(x: mouseAX.x - fraction * newSize.width, y: current.minY)
        d.window.setSize(newSize)
        d.window.setPosition(newOrigin)
    }
}

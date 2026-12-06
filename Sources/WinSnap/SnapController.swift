import AppKit

/// Watches mouse drags anywhere on screen. When a window is dragged by its title bar to a
/// screen edge, it shows a preview and snaps the window there on release.
///
/// How a title-bar drag is told apart from a resize: after the mouse has moved a few
/// pixels, the window under the cursor is checked. If its origin moved and its size did
/// not, it is being moved. If its size changed, it is being resized and is left alone
/// (linked resize is Phase 3).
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
        let snappedFrame: CGRect    // Accessibility coordinates, as the app actually applied it
        let originalSize: CGSize    // size before it was snapped
    }

    private let preview = PreviewOverlay()
    private var monitors: [Any] = []
    private var drag: Drag?
    private var records: [SnapRecord] = []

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
        guard Settings.enabled else { return }
        let mouse = NSEvent.mouseLocation
        guard let window = AXWindow.at(point: Coords.toAX(point: mouse)),
              window.pid != getpid(),
              window.isStandard,
              !window.isFullScreen,
              let frame = window.frame else { return }
        drag = Drag(window: window, startFrame: frame, startMouse: mouse)
    }

    private func mouseDragged(at time: TimeInterval) {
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
                drag = nil          // a resize: not ours to handle yet
                return
            }
            if moved {
                d.decided = true
                d.isMove = true
                restoreIfSnapped(d, current: now)
            }
        }

        if d.isMove {
            updateZone(&d, mouse: mouse)
        }
        drag = d
    }

    private func mouseUp() {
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

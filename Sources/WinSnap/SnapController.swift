import AppKit

/// Watches mouse drags anywhere on screen. When a window is dragged by its title bar to a
/// screen edge, it shows a preview and snaps the window there on release.
///
/// How a title-bar drag is told apart from a resize: after the mouse has moved a few
/// pixels, the window under the cursor is checked. If its origin moved and its size did
/// not, it is being moved. If a snapped window's size changes instead, the other snapped
/// windows that share the edge being dragged are resized along with it (linked resize).
@MainActor
final class SnapController: NSObject {
    private struct Drag {
        let window: AXWindow
        let startFrame: CGRect      // Accessibility coordinates
        let startMouse: CGPoint     // Cocoa coordinates
        var decided = false
        var isMove = false
        var lastCheck: TimeInterval = 0
        var zone: SnapZone?
        var screen: NSScreen?
        var unsnapped = false       // a snapped window being dragged away
        var layoutCells: [SnapZone]? // the picker layout the zone came from, if any
    }

    private struct SnapRecord {
        let window: AXWindow
        var snappedFrame: CGRect    // Accessibility coordinates, as the app actually applied it
        let originalSize: CGSize    // size before it was snapped
        var repairs = 0             // times it was put back after an app shrank it
    }

    private let preview = PreviewOverlay()
    private let picker = LayoutPicker()
    private let resizeCover = ResizeOverlay()
    private let assist = SnapAssist()
    /// Zones still empty after a snap, filled one at a time through Snap Assist.
    private var assistQueue: [SnapZone] = []
    private var assistScreen: NSScreen?
    private var assistPlaced: [AXWindow] = []   // windows already placed in this layout
    private var monitors: [Any] = []
    private var drag: Drag?
    private var records: [SnapRecord] = []
    private var link: LinkedResize?
    let dock = DockController()
    private var dockTimer: Timer?
    /// Snapping hides the Dock; dragging a snapped window away brings it back, even if
    /// other windows stay snapped (they keep their full height and sit under the Dock).
    private var dockHidden = false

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
        /// Which edges of the source are being dragged, and how far each sits from the
        /// cursor. After the first check the edges follow the cursor directly, so the
        /// neighbours keep up without waiting to read the source window back each time.
        var right: CGFloat?, left: CGFloat?, bottom: CGFloat?, top: CGFloat?
        /// Apps whose AXEnhancedUserInterface was switched off for the resize, to restore.
        var enhancedUIOff: [pid_t] = []
        /// Blur-and-icon mode: the windows still resize live, under a blur with their icon.
        let effect: Bool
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
        // Notice snapped windows being closed, minimized, moved away or shrunk by their app.
        dockTimer = Timer.scheduledTimer(timeInterval: 0.5, target: self, selector: #selector(dockTick),
                                         userInfo: nil, repeats: true)
        refreshDock()
    }

    func stop() {
        dockTimer?.invalidate()
        dockTimer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        drag = nil
        preview.hide()
        picker.hide()
        resizeCover.hideAll(after: 0)
        assist.dismiss()
    }

    // MARK: - Mouse events

    private func mouseDown() {
        drag = nil
        link = nil
        picker.hide()
        resizeCover.hideAll(after: 0)
        if assist.isShowing, !assist.contains(NSEvent.mouseLocation) {
            assist.dismiss()            // a click anywhere else closes Snap Assist
            assistQueue = []
        }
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
                // A resize: handled by the linked-resize session, if any. A lone snapped
                // window resized by hand no longer counts as snapped.
                if link == nil { records.removeAll { $0.window.isSame(as: d.window) } }
                drag = nil
                return
            }
            if moved {
                d.decided = true
                d.isMove = true
                d.unsnapped = records.contains { $0.window.isSame(as: d.window) }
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
        picker.hide()
        guard let zone = d.zone, let screen = d.screen else {
            if d.unsnapped {    // dragged out of its snap: the Dock comes back
                records.removeAll { $0.window.isSame(as: d.window) }
                dockHidden = false
                refreshDock()
            }
            return
        }

        let sizeBefore = d.window.frame?.size ?? d.startFrame.size
        let target = Coords.toAX(zone.frame(in: dock.snapArea(for: screen), gap: Settings.gap))
        // Free the Dock's space before resizing: some apps keep their windows clear of a
        // visible Dock and would otherwise stop short of the bottom.
        dockHidden = true
        if Settings.hideDockWhenSnapped { dock.update(anySnapped: true) }
        d.window.setFrame(target)

        // Remember what the app actually applied (it may enforce a minimum size).
        let applied = d.window.frame ?? target
        records.removeAll { $0.window.isSame(as: d.window) }
        records.append(SnapRecord(window: d.window, snappedFrame: applied, originalSize: sizeBefore))
        if records.count > 64 { records.removeFirst(records.count - 64) }
        settle(d.window, target: target)
        if Settings.snapAssist { startAssist(after: zone, layout: d.layoutCells, screen: screen, snapped: d.window) }
    }

    // MARK: - Snap Assist

    /// Queues the zones the snap left empty: the other half, the other thirds, or the
    /// other cells of the picked layout. Quarters and maximize leave nothing to fill.
    private func startAssist(after zone: SnapZone, layout: [SnapZone]?, screen: NSScreen, snapped: AXWindow) {
        let rest: [SnapZone]
        if let layout {
            rest = layout.filter { $0 != zone }
        } else {
            switch zone {
            case .leftHalf: rest = [.rightHalf]
            case .rightHalf: rest = [.leftHalf]
            case .leftThird: rest = [.centerThird, .rightThird]
            case .centerThird: rest = [.leftThird, .rightThird]
            case .rightThird: rest = [.leftThird, .centerThird]
            default: rest = []
            }
        }
        assistQueue = rest
        assistScreen = screen
        assistPlaced = [snapped]
        showNextAssist()
    }

    private func showNextAssist() {
        guard let screen = assistScreen, !assistQueue.isEmpty else { return }
        let zone = assistQueue.removeFirst()
        let candidates = SnapAssist.candidates(on: screen, excluding: assistPlaced)
        guard !candidates.isEmpty else {
            assistQueue = []
            return
        }
        let frame = zone.frame(in: dock.snapArea(for: screen), gap: Settings.gap)
        assist.show(in: frame, candidates: candidates) { [weak self] window in
            self?.assistPicked(window, zone: zone, screen: screen)
        }
    }

    private func assistPicked(_ window: AXWindow, zone: SnapZone, screen: NSScreen) {
        let sizeBefore = window.frame?.size ?? .zero
        let target = Coords.toAX(zone.frame(in: dock.snapArea(for: screen), gap: Settings.gap))
        window.setFrame(target)
        AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: window.pid)?.activate(options: [])
        let applied = window.frame ?? target
        records.removeAll { $0.window.isSame(as: window) }
        records.append(SnapRecord(window: window, snappedFrame: applied, originalSize: sizeBefore))
        settle(window, target: target)
        assistPlaced.append(window)
        showNextAssist()
    }

    /// The Dock takes a moment to slide away, and an app that kept its window clear of it
    /// stays short. Once the Dock is gone, apply the snap again, unless the user has
    /// already touched the window.
    private func settle(_ window: AXWindow, target: CGRect) {
        Task { @MainActor [weak self] in
            for wait in [0.35, 0.5] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, self.drag?.isMove != true, self.link == nil,
                      let index = self.records.firstIndex(where: { $0.window.isSame(as: window) }),
                      let frame = window.frame,
                      Self.close(frame, self.records[index].snappedFrame, tolerance: 6) else { return }
                if Self.close(frame, target, tolerance: 1) { return }
                window.setFrame(target)
                self.records[index].snappedFrame = window.frame ?? target
            }
        }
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
        if entries.count >= 2 { link = LinkedResize(entries: entries, effect: Settings.resizeEffect) }
    }

    private func updateLinkedResize(at time: TimeInterval) {
        guard var l = link, time - l.lastApply >= 1.0 / 120 else { return }
        l.lastApply = time
        let mouse = Coords.toAX(point: NSEvent.mouseLocation)

        if l.source == nil {
            // Find which snapped window the user is resizing: the one whose size changed.
            for (i, e) in l.entries.enumerated() {
                guard let now = e.window.frame else { continue }
                if abs(now.width - e.start.width) > 1 || abs(now.height - e.start.height) > 1 {
                    l.source = i
                    let s = e.start
                    if abs(now.maxX - s.maxX) > 0.5 { l.right = now.maxX - mouse.x }
                    if abs(now.minX - s.minX) > 0.5 { l.left = now.minX - mouse.x }
                    if abs(now.maxY - s.maxY) > 0.5 { l.bottom = now.maxY - mouse.y }
                    if abs(now.minY - s.minY) > 0.5 { l.top = now.minY - mouse.y }
                    break
                }
                if abs(now.minX - e.start.minX) > 1 || abs(now.minY - e.start.minY) > 1 {
                    link = nil      // it is being moved, not resized
                    return
                }
            }
            guard l.source != nil else { link = l; return }
            disableEnhancedUI(&l)
        }

        // The source's live frame, predicted from the cursor.
        let s = l.entries[l.source!].start
        var minX = s.minX, maxX = s.maxX, minY = s.minY, maxY = s.maxY
        if let o = l.right { maxX = mouse.x + o }
        if let o = l.left { minX = mouse.x + o }
        if let o = l.bottom { maxY = mouse.y + o }
        if let o = l.top { minY = mouse.y + o }
        let now = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        if l.effect, now.width >= 50, now.height >= 50 {
            let source = l.entries[l.source!]
            resizeCover.show(l.source!, frame: Coords.toCocoa(now), pid: source.window.pid)
        }
        applyNeighbours(&l, now: now)
        link = l
    }

    /// Moves the edges of every snapped neighbour that shares an edge (or an edge line)
    /// with the source to where the source's edge is now.
    private func applyNeighbours(_ l: inout LinkedResize, now: CGRect) {
        guard let source = l.source else { return }
        let s = l.entries[source].start
        let tol = 3 + Settings.gap
        let screen = Self.axScreenFrame(containing: s)

        for i in l.entries.indices where i != source {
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
            let old = l.entries[i].applied
            guard target.width >= 50, target.height >= 50, target != old else { continue }
            l.entries[i].applied = target
            Self.setFrameQuickly(l.entries[i].window, from: old, to: target)
            if l.effect {
                if target == p { resizeCover.hide(i) }
                else { resizeCover.show(i, frame: Coords.toCocoa(target), pid: l.entries[i].window.pid) }
            }
        }
    }

    /// As few Accessibility calls as possible, since each one waits on the other app.
    /// When the window shrinks, resize before moving so it never pokes past the screen
    /// edge; when it grows, move first.
    private static func setFrameQuickly(_ window: AXWindow, from old: CGRect, to new: CGRect) {
        let moves = new.origin != old.origin
        let resizes = new.size != old.size
        if moves && resizes {
            if new.width < old.width || new.height < old.height {
                window.setSize(new.size)
                window.setPosition(new.origin)
            } else {
                window.setPosition(new.origin)
                window.setSize(new.size)
            }
        } else if moves {
            window.setPosition(new.origin)
        } else if resizes {
            window.setSize(new.size)
        }
    }

    /// Some apps (Chrome, Electron, anything that turns on AXEnhancedUserInterface for
    /// VoiceOver) animate every frame change, which makes them trail the cursor. Rectangle
    /// switches the attribute off while it resizes; so does this.
    private func disableEnhancedUI(_ l: inout LinkedResize) {
        var seen = Set<pid_t>()
        for (i, e) in l.entries.enumerated() where i != l.source {
            let pid = e.window.pid
            guard seen.insert(pid).inserted else { continue }
            let app = AXUIElementCreateApplication(pid)
            if app.bool("AXEnhancedUserInterface") == true {
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
                l.enhancedUIOff.append(pid)
            }
        }
    }

    /// After a linked resize, one last exact pass using the source's real frame (the app
    /// may have stopped it at a minimum size), then the new frames count as snapped, so
    /// the windows stay linked and still restore their old size when dragged away.
    private func finishLinkedResize() {
        defer { link = nil }
        guard var l = link, let source = l.source else { return }
        if let real = l.entries[source].window.frame {
            applyNeighbours(&l, now: real)
        }
        // The windows resized live under the blur; let them catch up, then fade it out.
        resizeCover.hideAll(after: 0.12)
        for pid in l.enhancedUIOff {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid),
                                         "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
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

    // MARK: - Dock

    @objc private func dockTick() {
        guard drag == nil, link == nil else { return }   // never mid-drag
        refreshDock()
    }

    /// Forgets snapped windows that were closed, minimized or moved, puts back any that an
    /// app shrank to clear a visible Dock, and applies the Dock state.
    func refreshDock() {
        guard Settings.hideDockWhenSnapped else { return }
        for i in records.indices {
            let r = records[i]
            guard r.repairs < 3, let frame = r.window.frame, !r.window.isMinimized else { continue }
            let s = r.snappedFrame
            // Same top, sides and width, bottom pulled up by about a Dock's height: some apps
            // (Electron, when activated) keep clear of a visible Dock. Snapped stays snapped.
            if abs(frame.minX - s.minX) <= 2, abs(frame.minY - s.minY) <= 2, abs(frame.width - s.width) <= 2,
               frame.height < s.height - 6, frame.height > s.height - 200 {
                r.window.setFrame(s)
                records[i].repairs += 1
            }
        }
        let before = records.count
        records.removeAll { record in
            guard let frame = record.window.frame, !record.window.isMinimized else { return true }
            return !Self.close(frame, record.snappedFrame, tolerance: 6)
        }
        // A snapped window was closed, minimized or moved away: same as unsnapping it.
        if records.count < before || records.isEmpty { dockHidden = false }
        dock.update(anySnapped: dockHidden)
    }

    // MARK: - Helpers

    private func updateZone(_ d: inout Drag, mouse: CGPoint) {
        guard let screen = Coords.screen(containing: mouse) else { return }
        var zone = SnapZone.detect(mouse: mouse, screenFrame: screen.frame)
        d.layoutCells = nil
        if Settings.layoutPicker {
            // Touching the top edge drops the layouts down; they stay while the cursor
            // is on or near them.
            if zone == .maximize || picker.isNear(mouse) {
                picker.show(on: screen)
                if let cell = picker.zone(at: mouse) {
                    zone = cell
                    d.layoutCells = picker.hitLayout
                }
            } else {
                picker.hide()
            }
        }
        guard zone != d.zone || screen != d.screen else { return }
        d.zone = zone
        d.screen = screen
        if let zone {
            preview.show(frame: zone.frame(in: dock.snapArea(for: screen), gap: Settings.gap), growingFrom: mouse)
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

import AppKit
import ScreenCaptureKit

/// Windows 11 Snap Assist: after a window snaps, the empty part of the layout shows your
/// other windows as tiles. Click one and it fills that space. Esc or a click elsewhere
/// dismisses it.
///
/// Tiles show the app icon and window title. If WinSnap has Screen Recording permission
/// (macOS 14 or later), they show a picture of each window instead.
@MainActor
final class SnapAssist {
    private var panel: NSPanel?
    private var tiles: [AssistTile] = []
    private var keyMonitor: Any?
    private var generation = 0

    var isShowing: Bool { panel != nil }

    /// The other windows on `screen` worth offering, front to back.
    static func candidates(on screen: NSScreen, excluding excluded: [AXWindow]) -> [AXWindow] {
        let screenAX = Coords.toAX(screen.frame)
        var list: [AXWindow] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != getpid() && !app.isHidden {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, 0.2)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
                  let elements = value as? [AXUIElement] else { continue }
            for element in elements {
                let window = AXWindow(element: element)
                guard window.isStandard, !window.isMinimized, !window.isFullScreen,
                      let frame = window.frame, frame.width > 120, frame.height > 80,
                      frame.intersects(screenAX),
                      !excluded.contains(where: { $0.isSame(as: window) }) else { continue }
                list.append(window)
            }
        }
        return Array(sortedFrontToBack(list).prefix(12))
    }

    /// Orders windows the way they are stacked on screen, using the window server's list
    /// (bounds and owner only, which need no permission).
    private static func sortedFrontToBack(_ windows: [AXWindow]) -> [AXWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return windows }
        let stack: [(pid: pid_t, bounds: CGRect)] = info.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return (pid, bounds)
        }
        func rank(_ window: AXWindow) -> Int {
            guard let frame = window.frame else { return Int.max }
            let pid = window.pid
            return stack.firstIndex { $0.pid == pid && abs($0.bounds.minX - frame.minX) < 3
                && abs($0.bounds.minY - frame.minY) < 3 && abs($0.bounds.width - frame.width) < 3 } ?? Int.max
        }
        return windows.map { ($0, rank($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Shows the tiles over `frame` (Cocoa coordinates). `onPick` gets the chosen window.
    func show(in frame: CGRect, candidates: [AXWindow], onPick: @escaping (AXWindow) -> Void) {
        dismiss()
        generation += 1
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true

        let blur = NSVisualEffectView(frame: CGRect(origin: .zero, size: frame.size))
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        panel.contentView = blur
        // Darken what shows through, so the tiles stand out from the window behind.
        let tint = NSView(frame: blur.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        blur.addSubview(tint)

        // Grid: the column count that gives the largest tiles (4:3 picture plus a title
        // line, up to 45% of the space wide) while every candidate still fits.
        let pad: CGFloat = 20
        let n = candidates.count
        let usableH = frame.height - 40                // room for the hint line at the top
        var cols = 1, tileW: CGFloat = 0, tileH: CGFloat = 0
        for c in 1...max(1, n) {
            let rows = (n + c - 1) / c
            var w = min(frame.width * 0.45, (frame.width - pad * CGFloat(c + 1)) / CGFloat(c))
            let maxH = (usableH - pad * CGFloat(rows + 1)) / CGFloat(rows)
            if w * 0.75 + 28 > maxH { w = (maxH - 28) / 0.75 }
            if w > tileW { cols = c; tileW = w; tileH = w * 0.75 + 28 }
        }
        let rows = (n + cols - 1) / cols
        let gridW = CGFloat(cols) * tileW + CGFloat(cols - 1) * pad
        let gridH = CGFloat(rows) * tileH + CGFloat(rows - 1) * pad
        let originX = (frame.width - gridW) / 2
        let originY = (frame.height + gridH) / 2      // top of the grid, Cocoa y up

        tiles = []
        for (i, window) in candidates.enumerated() {
            let col = i % cols, row = i / cols
            let tileFrame = CGRect(x: originX + CGFloat(col) * (tileW + pad),
                                   y: originY - CGFloat(row + 1) * tileH - CGFloat(row) * pad,
                                   width: tileW, height: tileH)
            let app = NSRunningApplication(processIdentifier: window.pid)
            let title = window.element.string(kAXTitleAttribute).flatMap { $0.isEmpty ? nil : $0 }
                ?? app?.localizedName ?? ""
            let tile = AssistTile(frame: tileFrame, title: title,
                                  icon: app?.icon ?? NSImage(named: NSImage.applicationIconName) ?? NSImage())
            tile.onPick = { [weak self] in
                self?.dismiss()
                onPick(window)
            }
            blur.addSubview(tile)
            tiles.append(tile)
        }

        if !Self.previewsAllowed {
            let hint = NSTextField(labelWithString:
                "For live window previews, choose “Show window previews in suggestions…” in the WinSnap menu.")
            hint.textColor = NSColor.white.withAlphaComponent(0.6)
            hint.font = .systemFont(ofSize: 11)
            hint.alignment = .center
            hint.lineBreakMode = .byTruncatingTail
            hint.frame = CGRect(x: 12, y: frame.height - 30, width: frame.width - 24, height: 16)
            blur.addSubview(hint)
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }       // Esc
            MainActor.assumeIsolated { self?.dismiss() }
        }

        loadThumbnails(for: candidates)
    }

    func dismiss() {
        generation += 1                     // stops the preview refresh
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        tiles = []
    }

    /// Whether a point (Cocoa coordinates) is on the assist panel.
    func contains(_ point: CGPoint) -> Bool {
        panel?.frame.contains(point) ?? false
    }

    static var previewsAllowed: Bool {
        if #available(macOS 14.0, *) { return CGPreflightScreenCaptureAccess() }
        return false
    }

    /// Pictures of the windows, refreshed about once a second while Snap Assist is open,
    /// so videos and changing pages stay live.
    private func loadThumbnails(for windows: [AXWindow]) {
        guard #available(macOS 14.0, *), Self.previewsAllowed else { return }
        let specs = windows.map { (pid: $0.pid, frame: $0.frame ?? .zero) }
        let current = generation
        Task { @MainActor [weak self] in
            while true {
                let images = await WindowThumbnails.capture(specs)
                guard let self, self.generation == current, self.isShowing else { return }
                for (i, image) in images where i < self.tiles.count {
                    self.tiles[i].setThumbnail(image)
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

/// Pictures of windows, through ScreenCaptureKit. Needs Screen Recording permission.
@available(macOS 14.0, *)
enum WindowThumbnails {
    @MainActor
    static func capture(_ specs: [(pid: pid_t, frame: CGRect)]) async -> [Int: NSImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [:] }
        var result: [Int: NSImage] = [:]
        for (i, spec) in specs.enumerated() {
            let sameApp = content.windows.filter { $0.owningApplication?.processID == spec.pid }
            guard let window = sameApp.first(where: {
                abs($0.frame.minX - spec.frame.minX) < 4 && abs($0.frame.minY - spec.frame.minY) < 4
                    && abs($0.frame.width - spec.frame.width) < 4
            }) ?? sameApp.first(where: { abs($0.frame.width - spec.frame.width) < 4 && abs($0.frame.height - spec.frame.height) < 4 })
            else { continue }
            let config = SCStreamConfiguration()
            let width = min(window.frame.width, 1200)
            config.width = Int(width)
            config.height = Int(width * window.frame.height / max(window.frame.width, 1))
            config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: window)
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                result[i] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            }
        }
        return result
    }
}

/// One window in Snap Assist: its picture (or app icon) and title. Highlights on hover.
final class AssistTile: NSView {
    var onPick: (() -> Void)?
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(frame: CGRect, title: String, icon: NSImage) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10

        let labelHeight: CGFloat = 24
        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = CGRect(x: 10, y: labelHeight + 6, width: frame.width - 20,
                                 height: frame.height - labelHeight - 16)
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)

        label.stringValue = title
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.textColor = .white
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.frame = CGRect(x: 8, y: 4, width: frame.width - 16, height: labelHeight - 4)
        addSubview(label)

        // An icon reads better smaller than a full picture.
        imageView.frame = imageView.frame.insetBy(dx: imageView.frame.width * 0.25,
                                                  dy: imageView.frame.height * 0.2)
    }

    required init?(coder: NSCoder) { nil }

    func setThumbnail(_ image: NSImage) {
        imageView.frame = CGRect(x: 8, y: 28, width: bounds.width - 16, height: bounds.height - 34)
        imageView.image = image
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onPick?()
    }
}

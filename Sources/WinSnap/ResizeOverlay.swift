import AppKit

/// The Windows 11 resize effect: while snapped windows are resized together, each one is
/// covered by a plain panel with its app icon in the middle, and the real windows are
/// resized once, on release. Slow apps (Chrome, Electron) then never trail the cursor.
@MainActor
final class ResizeOverlay {
    private var panels: [Int: NSPanel] = [:]
    private var fading: [NSPanel] = []

    /// Shows or moves the cover for window `key` to `frame` (Cocoa coordinates).
    func show(_ key: Int, frame: CGRect, pid: pid_t) {
        let panel = panels[key] ?? makePanel(pid: pid)
        panels[key] = panel
        panel.setFrame(frame, display: true)
        if !panel.isVisible {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    func hide(_ key: Int) {
        panels.removeValue(forKey: key)?.orderOut(nil)
    }

    /// Fades every cover out after `delay`, giving the apps time to redraw at their new
    /// size underneath.
    func hideAll(after delay: TimeInterval) {
        let closing = Array(panels.values)
        panels = [:]
        guard !closing.isEmpty else { return }
        fading.append(contentsOf: closing)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                for panel in self.fading { panel.animator().alphaValue = 0 }
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.finishFading() }
            })
        }
    }

    private func finishFading() {
        for panel in fading { panel.orderOut(nil) }
        fading = []
    }

    private func makePanel(pid: pid_t) -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false

        // A solid cover in the system window colour (light or dark mode). A see-through
        // blur would show the desktop wherever a window is about to grow into.
        let cover = CoverView()
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 10
        cover.layer?.masksToBounds = true
        cover.layer?.borderWidth = 1
        cover.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        let image = NSRunningApplication(processIdentifier: pid)?.icon
            ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
        let icon = NSImageView(image: image)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
        ])
        panel.contentView = cover
        return panel
    }
}

/// Fills itself with the window background colour, following light and dark mode.
private final class CoverView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }
}

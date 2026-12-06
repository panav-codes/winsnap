import AppKit

/// The translucent rectangle that shows where a window will land, like the Windows 11
/// snap preview. It never takes clicks and floats above normal windows.
@MainActor
final class PreviewOverlay {
    private let window: NSPanel
    private var isShowing = false

    init() {
        window = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 10
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = 1
        blur.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        window.contentView = blur
    }

    /// Shows or moves the preview to `frame` (Cocoa coordinates). When it first appears it
    /// grows out of `origin`, the cursor position, the way Windows does.
    func show(frame: CGRect, growingFrom origin: CGPoint) {
        if !isShowing {
            isShowing = true
            let start = CGRect(x: origin.x - 40, y: origin.y - 40, width: 80, height: 80)
            window.setFrame(start, display: false)
            window.alphaValue = 0
            window.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(frame, display: true)
            window.animator().alphaValue = 1
        }
    }

    func hide() {
        guard isShowing else { return }
        isShowing = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.1
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShowing else { return }
                self.window.orderOut(nil)
            }
        })
    }
}

import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let snap = SnapController()
    private var permissionTimer: Timer?

    private let sensitivityOptions: [(title: String, px: CGFloat)] = [
        ("Low (2 px)", 2), ("Medium (5 px)", 5), ("High (12 px)", 12),
    ]
    private let gapOptions: [(title: String, px: CGFloat)] = [
        ("None (edge to edge)", 0), ("Small (4 px)", 4), ("Medium (8 px)", 8),
    ]

    /// The menu bar glyph, matching the app icon: a snapped window on the left and a
    /// dashed space on the right waiting to be filled. A template, so it follows the
    /// menu bar's light or dark appearance.
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { _ in
            NSColor.black.set()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 7.5, height: 12), xRadius: 2, yRadius: 2).fill()
            let space = NSBezierPath(roundedRect: NSRect(x: 10.6, y: 1.6, width: 6.4, height: 10.8),
                                     xRadius: 2, yRadius: 2)
            space.lineWidth = 1.2
            let dash: [CGFloat] = [2.2, 1.4]
            space.setLineDash(dash, count: 2, phase: 0)
            space.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.setAccessibilityLabel("WinSnap")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        requestPermissionAndStart()
        handleTerminationSignals()
    }

    /// `pkill` (used by the build script) sends SIGTERM, which skips
    /// applicationWillTerminate. Catch it so the user's Dock setting is still put back.
    private var signalSources: [DispatchSourceSignal] = []
    private func handleTerminationSignals() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.snap.dock.restoreUserSetting()
                    exit(0)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Accessibility permission

    private func requestPermissionAndStart() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            snap.start()
            return
        }
        // Poll until the user ticks WinSnap in Privacy & Security > Accessibility.
        permissionTimer = Timer.scheduledTimer(timeInterval: 1, target: self,
                                               selector: #selector(checkPermission),
                                               userInfo: nil, repeats: true)
    }

    @objc private func checkPermission() {
        guard AXIsProcessTrusted() else { return }
        permissionTimer?.invalidate()
        permissionTimer = nil
        snap.start()
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if AXIsProcessTrusted() {
            menu.addItem(disabledItem("WinSnap is running"))
        } else {
            menu.addItem(item("Grant Accessibility permission…", #selector(openAccessibilitySettings)))
        }
        menu.addItem(.separator())

        menu.addItem(item("Snap windows by dragging", #selector(toggleEnabled), on: Settings.enabled))
        if snap.dock.isAvailable {
            menu.addItem(item("Hide Dock while windows are snapped", #selector(toggleDock),
                              on: Settings.hideDockWhenSnapped))
        }
        menu.addItem(item("Show layouts at the top edge", #selector(toggleLayoutPicker), on: Settings.layoutPicker))
        menu.addItem(item("Blur windows while resizing", #selector(toggleResizeEffect), on: Settings.resizeEffect))
        menu.addItem(item("Suggest windows for the empty space", #selector(toggleSnapAssist), on: Settings.snapAssist))
        if Settings.snapAssist, !CGPreflightScreenCaptureAccess() {
            menu.addItem(item("Show window previews in suggestions…", #selector(requestScreenRecording)))
        }
        menu.addItem(item("Restore size when dragged away", #selector(toggleRestore), on: Settings.restoreOnUnsnap))
        menu.addItem(item("Bottom edge snaps to thirds (ultrawide)", #selector(toggleThirds), on: Settings.bottomEdgeThirds))

        let sensitivity = NSMenu()
        for (index, option) in sensitivityOptions.enumerated() {
            let entry = item(option.title, #selector(setSensitivity(_:)), on: Settings.edgeThreshold == option.px)
            entry.tag = index
            sensitivity.addItem(entry)
        }
        let sensitivityItem = NSMenuItem(title: "Edge sensitivity", action: nil, keyEquivalent: "")
        sensitivityItem.submenu = sensitivity
        menu.addItem(sensitivityItem)

        let gaps = NSMenu()
        for (index, option) in gapOptions.enumerated() {
            let entry = item(option.title, #selector(setGap(_:)), on: Settings.gap == option.px)
            entry.tag = index
            gaps.addItem(entry)
        }
        let gapItem = NSMenuItem(title: "Gap between windows", action: nil, keyEquivalent: "")
        gapItem.submenu = gaps
        menu.addItem(gapItem)

        menu.addItem(.separator())
        menu.addItem(item("Launch at login", #selector(toggleLaunchAtLogin),
                          on: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())
        menu.addItem(item("Quit WinSnap", #selector(quit)))
    }

    private func item(_ title: String, _ action: Selector, on: Bool? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        if let on { entry.state = on ? .on : .off }
        return entry
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    // MARK: - Actions

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleEnabled() { Settings.enabled.toggle() }
    @objc private func toggleDock() {
        Settings.hideDockWhenSnapped.toggle()
        if Settings.hideDockWhenSnapped {
            snap.refreshDock()
        } else {
            snap.dock.restoreUserSetting()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        snap.dock.restoreUserSetting()
    }

    @objc private func toggleRestore() { Settings.restoreOnUnsnap.toggle() }
    @objc private func toggleThirds() { Settings.bottomEdgeThirds.toggle() }
    @objc private func toggleLayoutPicker() { Settings.layoutPicker.toggle() }
    @objc private func toggleResizeEffect() { Settings.resizeEffect.toggle() }
    @objc private func toggleSnapAssist() { Settings.snapAssist.toggle() }

    /// Window pictures in Snap Assist need Screen Recording. Ask once; if macOS has
    /// already been asked, open the settings page instead.
    @objc private func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func setSensitivity(_ sender: NSMenuItem) {
        Settings.edgeThreshold = sensitivityOptions[sender.tag].px
    }

    @objc private func setGap(_ sender: NSMenuItem) {
        Settings.gap = gapOptions[sender.tag].px
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            NSLog("WinSnap: launch at login change failed: \(error)")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

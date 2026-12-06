import AppKit

/// Windows-taskbar-like Dock behaviour: the Dock stays visible while nothing is snapped,
/// slides away as soon as a window is snapped, and comes back once no snapped windows
/// are left.
///
/// It switches the Dock's own auto-hide setting through CoreDock, the private function
/// pair System Settings itself uses. That is instant, needs no extra permission and does
/// not restart the Dock. If a future macOS removes those functions, this does nothing.
@MainActor
final class DockController {
    private typealias GetAutoHide = @convention(c) () -> Bool
    private typealias SetAutoHide = @convention(c) (Bool) -> Void

    private let getAutoHide: GetAutoHide?
    private let setAutoHide: SetAutoHide?
    /// The user's own auto-hide setting when WinSnap started, put back on quit or when
    /// the feature is turned off.
    private let userAutoHide: Bool?

    init() {
        let path = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        let handle = dlopen(path, RTLD_LAZY)
        getAutoHide = dlsym(handle, "CoreDockGetAutoHideEnabled").map { unsafeBitCast($0, to: GetAutoHide.self) }
        setAutoHide = dlsym(handle, "CoreDockSetAutoHideEnabled").map { unsafeBitCast($0, to: SetAutoHide.self) }
        userAutoHide = getAutoHide?()
    }

    var isAvailable: Bool { getAutoHide != nil && setAutoHide != nil }

    /// Applies the right Dock state for whether any window is snapped.
    func update(anySnapped: Bool) {
        guard Settings.hideDockWhenSnapped, let getAutoHide, let setAutoHide else { return }
        if getAutoHide() != anySnapped {
            setAutoHide(anySnapped)
        }
    }

    /// Puts the user's own setting back (feature turned off, or WinSnap quitting).
    func restoreUserSetting() {
        guard let userAutoHide, let getAutoHide, let setAutoHide else { return }
        if getAutoHide() != userAutoHide {
            setAutoHide(userAutoHide)
        }
    }

    /// The area snapped windows should fill on `screen`. When the Dock hides on snap,
    /// windows use the space the Dock frees up straight away, instead of waiting for
    /// macOS to report the new visible area.
    func snapArea(for screen: NSScreen) -> CGRect {
        guard Settings.hideDockWhenSnapped, isAvailable else { return screen.visibleFrame }
        let full = screen.frame
        let visible = screen.visibleFrame
        // Keep the menu bar out (top), give back any Dock area (bottom, left or right).
        return CGRect(x: full.minX, y: full.minY, width: full.width, height: visible.maxY - full.minY)
    }
}

import AppKit
import ApplicationServices

/// A window that belongs to another app, controlled through the Accessibility API.
/// All frames here are in Accessibility coordinates: origin at the top-left of the
/// primary display, y growing downwards.
struct AXWindow {
    let element: AXUIElement

    /// The window the user is working in: the frontmost app's focused window.
    static func focused() -> AXWindow? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let element = AXUIElementCreateApplication(pid).element(kAXFocusedWindowAttribute)
        else { return nil }
        return AXWindow(element: element)
    }

    /// The window under a point (Accessibility coordinates), if any.
    static func at(point: CGPoint) -> AXWindow? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              let element = hit else { return nil }
        if element.string(kAXRoleAttribute) == kAXWindowRole {
            return AXWindow(element: element)
        }
        if let window = element.element(kAXWindowAttribute) {
            return AXWindow(element: window)
        }
        return nil
    }

    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    /// Normal document/app windows only: skips sheets, dialogs, palettes and popovers.
    var isStandard: Bool {
        element.string(kAXSubroleAttribute) == kAXStandardWindowSubrole
    }

    var isMinimized: Bool {
        element.bool(kAXMinimizedAttribute) ?? false
    }

    var isFullScreen: Bool {
        element.bool("AXFullScreen") ?? false
    }

    var frame: CGRect? {
        guard let posValue = element.axValue(kAXPositionAttribute),
              let sizeValue = element.axValue(kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue, .cgPoint, &position),
              AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }

    func setPosition(_ point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        }
    }

    func setSize(_ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        }
    }

    /// Size, then position, then size again: the same order Rectangle uses, so a window
    /// that could not grow at its old position gets its full size once it has moved.
    func setFrame(_ rect: CGRect) {
        setSize(rect.size)
        setPosition(rect.origin)
        setSize(rect.size)
    }

    func isSame(as other: AXWindow) -> Bool {
        CFEqual(element, other.element)
    }
}

extension AXUIElement {
    fileprivate func raw(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else { return nil }
        return value
    }

    func string(_ name: String) -> String? {
        raw(name) as? String
    }

    func bool(_ name: String) -> Bool? {
        raw(name) as? Bool
    }

    func element(_ name: String) -> AXUIElement? {
        guard let value = raw(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func axValue(_ name: String) -> AXValue? {
        guard let value = raw(name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }
}

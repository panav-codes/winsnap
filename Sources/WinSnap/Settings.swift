import Foundation

/// User settings, stored in UserDefaults under the app's bundle id.
enum Settings {
    private static let defaults = UserDefaults.standard

    static func register() {
        defaults.register(defaults: [
            "enabled": true,
            "edgeThreshold": 5.0,      // px from the screen edge that counts as "at the edge"
            "cornerFraction": 0.06,    // share of an edge that counts as a corner (quarters)
            "gap": 0.0,                // px between snapped windows; 0 = edge to edge like Windows
            "restoreOnUnsnap": true,   // drag a snapped window away -> it gets its old size back
            "bottomEdgeThirds": true,  // on wide screens, the bottom edge snaps to thirds
            "hideDockWhenSnapped": true, // Dock visible until a window is snapped, like a taskbar
            "layoutPicker": true,      // top edge shows Windows 11 style snap layouts
            "resizeEffect": true,      // blur + app icon over windows resized together
            "snapAssist": true,        // after a snap, offer other windows for the empty space
        ])
    }

    static var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    static var edgeThreshold: CGFloat {
        get { CGFloat(defaults.double(forKey: "edgeThreshold")) }
        set { defaults.set(Double(newValue), forKey: "edgeThreshold") }
    }

    static var cornerFraction: CGFloat {
        CGFloat(defaults.double(forKey: "cornerFraction"))
    }

    static var gap: CGFloat {
        get { CGFloat(defaults.double(forKey: "gap")) }
        set { defaults.set(Double(newValue), forKey: "gap") }
    }

    static var restoreOnUnsnap: Bool {
        get { defaults.bool(forKey: "restoreOnUnsnap") }
        set { defaults.set(newValue, forKey: "restoreOnUnsnap") }
    }

    static var bottomEdgeThirds: Bool {
        get { defaults.bool(forKey: "bottomEdgeThirds") }
        set { defaults.set(newValue, forKey: "bottomEdgeThirds") }
    }

    static var layoutPicker: Bool {
        get { defaults.bool(forKey: "layoutPicker") }
        set { defaults.set(newValue, forKey: "layoutPicker") }
    }

    static var snapAssist: Bool {
        get { defaults.bool(forKey: "snapAssist") }
        set { defaults.set(newValue, forKey: "snapAssist") }
    }

    static var resizeEffect: Bool {
        get { defaults.bool(forKey: "resizeEffect") }
        set { defaults.set(newValue, forKey: "resizeEffect") }
    }

    static var hideDockWhenSnapped: Bool {
        get { defaults.bool(forKey: "hideDockWhenSnapped") }
        set { defaults.set(newValue, forKey: "hideDockWhenSnapped") }
    }
}

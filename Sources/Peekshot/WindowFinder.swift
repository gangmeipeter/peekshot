import AppKit

/// A window on screen. The frame is in AppKit's global coordinates
/// (origin at the bottom-left of the main screen).
struct WindowInfo {
    let id: CGWindowID
    let frame: CGRect
}

enum WindowFinder {
    /// Normal app windows that are on screen, front-most first.
    /// Peekshot's own windows are left out.
    static func visibleWindows() -> [WindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        // Core Graphics measures from the top-left of the main screen.
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        let ownProcess = Int(ProcessInfo.processInfo.processIdentifier)

        var result: [WindowInfo] = []
        for entry in list {
            let layer = entry[kCGWindowLayer as String] as? Int ?? -1
            let owner = entry[kCGWindowOwnerPID as String] as? Int ?? 0
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            if layer != 0 || owner == ownProcess || alpha <= 0.01 {
                continue
            }
            guard let number = entry[kCGWindowNumber as String] as? Int,
                  let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else {
                continue
            }
            if bounds.width < 40 || bounds.height < 40 {
                continue
            }

            let frame = CGRect(
                x: bounds.minX,
                y: mainScreenHeight - bounds.maxY,
                width: bounds.width,
                height: bounds.height
            )
            result.append(WindowInfo(id: CGWindowID(number), frame: frame))
        }
        return result
    }

    /// The front-most window under a point given in global coordinates.
    static func window(at point: NSPoint, in windows: [WindowInfo]) -> WindowInfo? {
        for window in windows where window.frame.contains(point) {
            return window
        }
        return nil
    }
}

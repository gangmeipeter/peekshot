import AppKit
import ScreenCaptureKit

/// A captured image plus the pixel density it was captured at.
struct Capture {
    let image: CGImage
    let scale: CGFloat

    /// Cuts out part of a full-screen capture. `rect` is in points measured
    /// from the screen's bottom-left corner.
    func cropped(to rect: CGRect) -> Capture? {
        let imageHeightInPoints = CGFloat(image.height) / scale
        let pixelRect = CGRect(
            x: rect.minX * scale,
            y: (imageHeightInPoints - rect.maxY) * scale,
            width: rect.width * scale,
            height: rect.height * scale
        ).integral
        guard let part = image.cropping(to: pixelRect) else {
            return nil
        }
        return Capture(image: part, scale: scale)
    }

    var pointSize: CGSize {
        return CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }
}

enum CaptureError: Error {
    case displayNotFound
    case windowNotFound
}

/// Grabs the same part of one screen again and again.
struct RegionGrabber {
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration
    let scale: CGFloat

    func grab() async throws -> CGImage {
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

enum ScreenCapturer {
    /// `rect` is in points relative to the screen, origin bottom-left.
    /// Peekshot's own windows are left out of the pictures.
    static func makeRegionGrabber(screen: NSScreen, rect: CGRect) async throws -> RegionGrabber {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else {
            throw CaptureError.displayNotFound
        }
        let displayID = CGDirectDisplayID(number.uint32Value)

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }

        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == ownProcess }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)

        // ScreenCaptureKit measures from the top-left corner.
        let topLeftRect = CGRect(
            x: rect.minX,
            y: screen.frame.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )

        let config = SCStreamConfiguration()
        config.sourceRect = topLeftRect
        config.width = Int(rect.width * scale)
        config.height = Int(rect.height * scale)
        config.showsCursor = false
        config.captureResolution = .best

        return RegionGrabber(filter: filter, configuration: config, scale: scale)
    }

    /// Captures one window by itself, even when other windows cover it.
    /// Rounded corners come out transparent and the shadow is left off.
    static func captureWindow(id: CGWindowID) async throws -> Capture {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else {
            throw CaptureError.windowNotFound
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)

        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.backgroundColor = CGColor.clear

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Capture(image: image, scale: scale)
    }

    static func hasPermission() -> Bool {
        return CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    /// Captures one whole screen at full resolution.
    static func capture(screen: NSScreen) async throws -> Capture {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber else {
            throw CaptureError.displayNotFound
        }
        let displayID = CGDirectDisplayID(number.uint32Value)

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)

        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale)
        config.height = Int(filter.contentRect.height * scale)
        config.showsCursor = false
        config.captureResolution = .best

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Capture(image: image, scale: scale)
    }
}

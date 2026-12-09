import AppKit

/// The screen's pixels as plain sRGB bytes, for fast color lookups.
final class PixelBuffer {
    let width: Int
    let height: Int
    private var bytes: [UInt8]

    init?(image: CGImage) {
        width = image.width
        height = image.height
        bytes = [UInt8](repeating: 0, count: width * height * 4)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        let imageWidth = width
        let imageHeight = height
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: imageWidth,
                height: imageHeight,
                bitsPerComponent: 8,
                bytesPerRow: imageWidth * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            return true
        }
        if !drawn {
            return nil
        }
    }

    func contains(x: Int, y: Int) -> Bool {
        return x >= 0 && y >= 0 && x < width && y < height
    }

    /// Red, green, blue from 0 to 255. `y` counts down from the top.
    func rgb(x: Int, y: Int) -> (Int, Int, Int) {
        if !contains(x: x, y: y) {
            return (0, 0, 0)
        }
        let index = (y * width + x) * 4
        return (Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
    }

    /// How far apart two colors are: 0 for the same, 765 for black against white.
    static func distance(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int {
        return abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2)
    }
}

enum InspectMode {
    case color
    case ruler
}

/// The edges found around the mouse, in pixels, top-left origin.
struct RulerMeasurement {
    let left: Int
    let right: Int
    let top: Int
    let bottom: Int

    var width: Int { return right - left + 1 }
    var height: Int { return bottom - top + 1 }
}

enum Ruler {
    /// A sharp step between two neighboring pixels counts as an edge.
    private static let stepLimit = 18
    /// So does drifting this far from the starting color, which catches soft edges
    /// while still letting gentle gradients through.
    private static let driftLimit = 90

    /// Walks from a pixel in one direction and returns how many steps it can
    /// take before hitting an edge.
    private static func walk(in buffer: PixelBuffer, x: Int, y: Int, dx: Int, dy: Int) -> Int {
        let start = buffer.rgb(x: x, y: y)
        var previous = start
        var steps = 0
        var nextX = x + dx
        var nextY = y + dy

        while buffer.contains(x: nextX, y: nextY) {
            let pixel = buffer.rgb(x: nextX, y: nextY)
            if PixelBuffer.distance(pixel, previous) > stepLimit {
                break
            }
            if PixelBuffer.distance(pixel, start) > driftLimit {
                break
            }
            previous = pixel
            steps += 1
            nextX += dx
            nextY += dy
        }
        return steps
    }

    /// Finds the edges to the left, right, top and bottom of a pixel.
    static func measure(in buffer: PixelBuffer, x: Int, y: Int) -> RulerMeasurement {
        return RulerMeasurement(
            left: x - walk(in: buffer, x: x, y: y, dx: -1, dy: 0),
            right: x + walk(in: buffer, x: x, y: y, dx: 1, dy: 0),
            top: y - walk(in: buffer, x: x, y: y, dx: 0, dy: -1),
            bottom: y + walk(in: buffer, x: x, y: y, dx: 0, dy: 1)
        )
    }
}

/// Frozen screen with either a color loupe or a ruler under the mouse.
final class InspectView: NSView {
    private let capture: Capture
    private let buffer: PixelBuffer?
    private let mode: InspectMode
    private var mousePoint: NSPoint?
    private var trackingArea: NSTrackingArea?

    /// Called with the text that was copied, or nil when cancelled.
    var onFinish: ((String?) -> Void)?

    init(capture: Capture, mode: InspectMode, frame: NSRect) {
        self.capture = capture
        self.mode = mode
        self.buffer = PixelBuffer(image: capture.image)
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var acceptsFirstResponder: Bool { return true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingArea {
            removeTrackingArea(old)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func updateMouse() {
        guard let window = window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) {
            mousePoint = point
        } else {
            mousePoint = nil
        }
        needsDisplay = true
    }

    /// For the developer self-test, which has no real mouse.
    func setMouseForTesting(_ point: NSPoint) {
        mousePoint = point
    }

    override func mouseMoved(with event: NSEvent) {
        updateMouse()
    }

    override func mouseEntered(with event: NSEvent) {
        updateMouse()
    }

    override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        needsDisplay = true
    }

    // MARK: Coordinates

    private var pixelsPerPoint: CGFloat {
        return CGFloat(capture.image.width) / bounds.width
    }

    /// The pixel under a view point. Pixel rows count down from the top.
    private func pixel(at point: NSPoint) -> (Int, Int) {
        let x = Int(point.x * pixelsPerPoint)
        let y = Int((bounds.height - point.y) * pixelsPerPoint)
        let maxX = (buffer?.width ?? 1) - 1
        let maxY = (buffer?.height ?? 1) - 1
        return (min(max(0, x), maxX), min(max(0, y), maxY))
    }

    static func hexString(_ rgb: (Int, Int, Int)) -> String {
        return String(format: "#%02X%02X%02X", rgb.0, rgb.1, rgb.2)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.draw(capture.image, in: bounds)

        guard let point = mousePoint, let buffer = buffer else { return }
        switch mode {
        case .color:
            drawLoupe(at: point, buffer: buffer)
        case .ruler:
            drawRuler(at: point, buffer: buffer, context: context)
        }
    }

    private func drawLoupe(at point: NSPoint, buffer: PixelBuffer) {
        let cells = 13
        let cellSize: CGFloat = 10
        let side = CGFloat(cells) * cellSize
        let labelHeight: CGFloat = 26
        let gap: CGFloat = 22

        // Sits below and to the right of the mouse, flipping near the edges.
        var origin = NSPoint(x: point.x + gap, y: point.y - gap - side - labelHeight)
        if origin.x + side > bounds.maxX {
            origin.x = point.x - gap - side
        }
        if origin.y < bounds.minY {
            origin.y = point.y + gap
        }

        let (centerX, centerY) = pixel(at: point)
        let half = cells / 2
        let gridRect = NSRect(x: origin.x, y: origin.y + labelHeight, width: side, height: side)

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: gridRect, xRadius: 8, yRadius: 8).addClip()
        for row in 0..<cells {
            for column in 0..<cells {
                let rgb = buffer.rgb(x: centerX - half + column, y: centerY - half + row)
                NSColor(srgbRed: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1).setFill()
                // Row 0 is the top of the grid.
                let cellRect = NSRect(
                    x: gridRect.minX + CGFloat(column) * cellSize,
                    y: gridRect.maxY - CGFloat(row + 1) * cellSize,
                    width: cellSize,
                    height: cellSize
                )
                cellRect.fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        // Frame and the box around the middle pixel.
        NSColor.white.setStroke()
        let frame = NSBezierPath(roundedRect: gridRect, xRadius: 8, yRadius: 8)
        frame.lineWidth = 2
        frame.stroke()

        let centerRect = NSRect(
            x: gridRect.minX + CGFloat(half) * cellSize,
            y: gridRect.maxY - CGFloat(half + 1) * cellSize,
            width: cellSize,
            height: cellSize
        )
        NSColor.black.setStroke()
        NSBezierPath(rect: centerRect.insetBy(dx: -1, dy: -1)).stroke()
        NSColor.white.setStroke()
        NSBezierPath(rect: centerRect).stroke()

        let hex = InspectView.hexString(buffer.rgb(x: centerX, y: centerY))
        drawLabel(hex, in: NSRect(x: origin.x, y: origin.y, width: side, height: labelHeight - 4))
    }

    private func drawRuler(at point: NSPoint, buffer: PixelBuffer, context: CGContext) {
        let (x, y) = pixel(at: point)
        let measurement = Ruler.measure(in: buffer, x: x, y: y)
        let scale = pixelsPerPoint

        // Pixel edges back to view points.
        let leftX = CGFloat(measurement.left) / scale
        let rightX = CGFloat(measurement.right + 1) / scale
        let topY = bounds.height - CGFloat(measurement.top) / scale
        let bottomY = bounds.height - CGFloat(measurement.bottom + 1) / scale

        context.setStrokeColor(NSColor.systemRed.cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: leftX, y: point.y))
        context.addLine(to: CGPoint(x: rightX, y: point.y))
        context.move(to: CGPoint(x: point.x, y: bottomY))
        context.addLine(to: CGPoint(x: point.x, y: topY))

        // Small end caps.
        let cap: CGFloat = 4
        context.move(to: CGPoint(x: leftX, y: point.y - cap))
        context.addLine(to: CGPoint(x: leftX, y: point.y + cap))
        context.move(to: CGPoint(x: rightX, y: point.y - cap))
        context.addLine(to: CGPoint(x: rightX, y: point.y + cap))
        context.move(to: CGPoint(x: point.x - cap, y: bottomY))
        context.addLine(to: CGPoint(x: point.x + cap, y: bottomY))
        context.move(to: CGPoint(x: point.x - cap, y: topY))
        context.addLine(to: CGPoint(x: point.x + cap, y: topY))
        context.strokePath()

        let text = rulerText(measurement)
        let labelSize = NSSize(width: 110, height: 22)
        var labelOrigin = NSPoint(x: point.x + 12, y: point.y - 12 - labelSize.height)
        if labelOrigin.x + labelSize.width > bounds.maxX {
            labelOrigin.x = point.x - 12 - labelSize.width
        }
        if labelOrigin.y < bounds.minY {
            labelOrigin.y = point.y + 12
        }
        drawLabel(text, in: NSRect(origin: labelOrigin, size: labelSize))
    }

    /// Width and height in points, the unit layouts are designed in.
    private func rulerText(_ measurement: RulerMeasurement) -> String {
        let scale = pixelsPerPoint
        let width = CGFloat(measurement.width) / scale
        let height = CGFloat(measurement.height) / scale
        return "\(formatted(width)) × \(formatted(height))"
    }

    private func formatted(_ value: CGFloat) -> String {
        if value == value.rounded() {
            return "\(Int(value))"
        }
        return String(format: "%.1f", value)
    }

    private func drawLabel(_ text: String, in rect: NSRect) {
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let origin = NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        text.draw(at: origin, withAttributes: attributes)
    }

    // MARK: Input

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let buffer = buffer else {
            onFinish?(nil)
            return
        }
        let (x, y) = pixel(at: point)

        switch mode {
        case .color:
            onFinish?(InspectView.hexString(buffer.rgb(x: x, y: y)))
        case .ruler:
            onFinish?(rulerText(Ruler.measure(in: buffer, x: x, y: y)))
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onFinish?(nil)
    }

    override func keyDown(with event: NSEvent) {
        let escapeKeyCode: UInt16 = 53
        if event.keyCode == escapeKeyCode {
            onFinish?(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Runs the color picker or the ruler across every screen.
final class InspectController {
    private var windows: [NSWindow] = []
    private(set) var isActive = false

    func begin(mode: InspectMode) {
        if isActive { return }
        isActive = true

        let previousApp = NSWorkspace.shared.frontmostApplication
        let screens = NSScreen.screens

        Task { @MainActor in
            var captures: [(NSScreen, Capture)] = []
            for screen in screens {
                do {
                    let capture = try await ScreenCapturer.capture(screen: screen)
                    captures.append((screen, capture))
                } catch {
                    NSLog("Peekshot: capture failed for a screen: \(error)")
                }
            }
            if captures.isEmpty {
                self.isActive = false
                return
            }
            self.showOverlays(captures, mode: mode, previousApp: previousApp)
        }
    }

    private func showOverlays(_ captures: [(NSScreen, Capture)], mode: InspectMode, previousApp: NSRunningApplication?) {
        let mouseLocation = NSEvent.mouseLocation
        var keyWindow: NSWindow?

        for (screen, capture) in captures {
            let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.isOpaque = true
            window.hasShadow = false
            window.animationBehavior = .none
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = InspectView(capture: capture, mode: mode, frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] copied in
                self?.finish(copied: copied, mode: mode, previousApp: previousApp)
            }
            window.contentView = view
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            windows.append(window)

            if screen.frame.contains(mouseLocation) {
                keyWindow = window
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        let target = keyWindow ?? windows.first
        target?.makeKeyAndOrderFront(nil)
        target?.makeFirstResponder(target?.contentView)
        (target?.contentView as? InspectView)?.updateMouse()
    }

    private func finish(copied: String?, mode: InspectMode, previousApp: NSRunningApplication?) {
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        isActive = false
        previousApp?.activate()

        guard let copied = copied else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(copied, forType: .string)
        Toast.show("Copied \(copied)")
    }
}

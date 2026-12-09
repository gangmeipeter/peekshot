import AppKit

/// Borderless windows cannot take keyboard focus unless we say so.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return true }
}

/// What the user picked: the cropped image and where it sits on which screen.
struct SelectionResult {
    let capture: Capture
    let screen: NSScreen
    /// In points, relative to the screen, origin bottom-left.
    let rect: CGRect
}

/// Shows a frozen copy of the screen and lets the user drag out an area.
final class SelectionView: NSView {
    private let capture: Capture
    private let screen: NSScreen
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?
    var onFinish: ((SelectionResult?) -> Void)?

    /// Windows that can be picked with a click, front-most first. Empty turns picking off.
    var windows: [WindowInfo] = []
    /// Called when the user clicks a window. The second value is a plain crop
    /// of the frozen screen, used if the window itself cannot be captured.
    var onPickWindow: ((WindowInfo, SelectionResult?) -> Void)?
    private var hoveredWindow: WindowInfo?
    private var trackingArea: NSTrackingArea?

    init(capture: Capture, screen: NSScreen, frame: NSRect) {
        self.capture = capture
        self.screen = screen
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

    // MARK: Window hover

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

    /// Works out which window is under the mouse right now.
    func updateHover() {
        let global = NSEvent.mouseLocation
        var found: WindowInfo?
        if screen.frame.contains(global) {
            found = WindowFinder.window(at: global, in: windows)
        }
        if found?.id != hoveredWindow?.id {
            hoveredWindow = found
            needsDisplay = true
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover()
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredWindow != nil {
            hoveredWindow = nil
            needsDisplay = true
        }
    }

    /// The hovered window's frame in this view's coordinates, cut to the screen.
    private var hoveredRect: NSRect? {
        guard let hovered = hoveredWindow else { return nil }
        let origin = screen.frame.origin
        let rect = hovered.frame.offsetBy(dx: -origin.x, dy: -origin.y).intersection(bounds)
        if rect.isEmpty {
            return nil
        }
        return rect
    }

    private var isDragging: Bool {
        guard let selection = selectionRect else { return false }
        return selection.width >= 3 || selection.height >= 3
    }

    private func drawWindowHighlight(_ rect: NSRect, in context: CGContext) {
        context.saveGState()
        context.clip(to: rect)
        context.draw(capture.image, in: bounds)
        context.setFillColor(NSColor.systemBlue.withAlphaComponent(0.18).cgColor)
        context.fill(rect)
        context.restoreGState()

        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(2)
        context.stroke(rect.insetBy(dx: 1, dy: 1))
    }

    private var selectionRect: NSRect? {
        guard let start = startPoint, let current = currentPoint else {
            return nil
        }
        let rect = NSRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(start.x - current.x),
            height: abs(start.y - current.y)
        )
        return rect.intersection(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            return
        }

        // Frozen screen, dimmed.
        context.draw(capture.image, in: bounds)
        context.setFillColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        context.fill(bounds)

        // Before a drag starts, show which window a click would capture.
        if !isDragging, let windowRect = hoveredRect {
            drawWindowHighlight(windowRect, in: context)
            return
        }

        guard let selection = selectionRect, selection.width > 0, selection.height > 0 else {
            return
        }

        // Selected area at full brightness.
        context.saveGState()
        context.clip(to: selection)
        context.draw(capture.image, in: bounds)
        context.restoreGState()

        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1)
        context.stroke(selection.insetBy(dx: -0.5, dy: -0.5))

        drawSizeLabel(for: selection)
    }

    private func drawSizeLabel(for selection: NSRect) {
        let text = "\(Int(selection.width)) × \(Int(selection.height))"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        let padding: CGFloat = 5

        var labelRect = NSRect(
            x: selection.minX,
            y: selection.minY - textSize.height - padding * 2 - 4,
            width: textSize.width + padding * 2,
            height: textSize.height + padding * 2
        )
        if labelRect.minY < 0 {
            labelRect.origin.y = selection.minY + 4
        }
        if labelRect.maxX > bounds.maxX {
            labelRect.origin.x = bounds.maxX - labelRect.width
        }

        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 4, yRadius: 4).fill()
        text.draw(at: NSPoint(x: labelRect.minX + padding, y: labelRect.minY + padding), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        guard let selection = selectionRect, selection.width >= 3, selection.height >= 3 else {
            // A click without a drag picks the window under the mouse.
            if let hovered = hoveredWindow, let windowRect = hoveredRect {
                let rounded = windowRect.integral.intersection(bounds)
                var fallback: SelectionResult?
                if let cropped = crop(to: rounded) {
                    fallback = SelectionResult(capture: cropped, screen: screen, rect: rounded)
                }
                onPickWindow?(hovered, fallback)
            } else {
                onFinish?(nil)
            }
            return
        }
        let rounded = selection.integral.intersection(bounds)
        guard let cropped = crop(to: rounded) else {
            onFinish?(nil)
            return
        }
        onFinish?(SelectionResult(capture: cropped, screen: screen, rect: rounded))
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

    /// Converts the selection from view points to image pixels and crops.
    private func crop(to selection: NSRect) -> Capture? {
        let scaleX = CGFloat(capture.image.width) / bounds.width
        let scaleY = CGFloat(capture.image.height) / bounds.height

        // The view's origin is bottom-left; the image's is top-left.
        let pixelRect = CGRect(
            x: selection.minX * scaleX,
            y: (bounds.height - selection.maxY) * scaleY,
            width: selection.width * scaleX,
            height: selection.height * scaleY
        ).integral

        guard let cropped = capture.image.cropping(to: pixelRect) else {
            return nil
        }
        return Capture(image: cropped, scale: scaleX)
    }
}

/// Runs one area selection across every screen.
final class SelectionController {
    private var windows: [NSWindow] = []
    private var completion: ((SelectionResult?) -> Void)?
    private var pickableWindows: [WindowInfo] = []
    private(set) var isActive = false

    /// With `allowWindows`, a click on a window captures that window.
    func begin(allowWindows: Bool = true, completion: @escaping (SelectionResult?) -> Void) {
        if isActive { return }
        isActive = true
        self.completion = completion

        // Listed before the overlay goes up, so the overlay is not in the list.
        pickableWindows = allowWindows ? WindowFinder.visibleWindows() : []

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
                self.finish(with: nil)
                return
            }
            self.showOverlays(captures)
        }
    }

    private func showOverlays(_ captures: [(NSScreen, Capture)]) {
        let mouseLocation = NSEvent.mouseLocation
        var keyWindow: NSWindow?

        for (screen, capture) in captures {
            let window = OverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.isOpaque = true
            window.hasShadow = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = SelectionView(capture: capture, screen: screen, frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] result in
                self?.finish(with: result)
            }
            view.windows = pickableWindows
            view.onPickWindow = { [weak self] picked, fallback in
                self?.capturePickedWindow(picked, fallback: fallback)
            }
            window.acceptsMouseMovedEvents = true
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

        for window in windows {
            (window.contentView as? SelectionView)?.updateHover()
        }
    }

    /// Takes a clean picture of the clicked window. If that fails, uses the
    /// crop of the frozen screen instead.
    private func capturePickedWindow(_ picked: WindowInfo, fallback: SelectionResult?) {
        closeOverlays()

        Task { @MainActor in
            var result = fallback
            do {
                let capture = try await ScreenCapturer.captureWindow(id: picked.id)
                if let fallback = fallback {
                    result = SelectionResult(capture: capture, screen: fallback.screen, rect: fallback.rect)
                }
            } catch {
                NSLog("Peekshot: window capture failed, using the screen crop: \(error)")
            }
            self.finish(with: result)
        }
    }

    private func closeOverlays() {
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
    }

    private func finish(with result: SelectionResult?) {
        closeOverlays()
        isActive = false

        let callback = completion
        completion = nil
        callback?(result)
    }
}

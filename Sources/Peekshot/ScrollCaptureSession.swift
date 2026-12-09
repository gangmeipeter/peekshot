import AppKit

/// Draws a frame just outside the area being captured.
final class RegionBorderView: NSView {
    static let thickness: CGFloat = 3

    override func draw(_ dirtyRect: NSRect) {
        let inset = RegionBorderView.thickness / 2
        let path = NSBezierPath(rect: bounds.insetBy(dx: inset, dy: inset))
        path.lineWidth = RegionBorderView.thickness
        NSColor.systemRed.setStroke()
        path.stroke()
    }
}

/// One scrolling capture: watches an area while the user scrolls, then hands
/// back the stitched image.
final class ScrollCaptureSession: NSObject {
    private let selection: SelectionResult
    private let completion: (Capture?) -> Void
    private let stitcher = Stitcher()

    private var borderWindow: NSWindow?
    private var panel: NSPanel?
    private let statusLabel = NSTextField(labelWithString: "Starting…")

    private var captureTask: Task<Void, Never>?
    private var isRunning = false

    private let autoButton = NSButton(title: "Auto-scroll", target: nil, action: nil)
    private var autoScrollTimer: Timer?
    /// Frames in a row that added nothing while auto-scrolling. Many means the page ended.
    private var idleFrames = 0
    private var scale: CGFloat = 2

    init(selection: SelectionResult, completion: @escaping (Capture?) -> Void) {
        self.selection = selection
        self.completion = completion
        super.init()
    }

    func start(returningFocusTo previousApp: NSRunningApplication?) {
        isRunning = true
        showBorder()
        showPanel()

        // Give the keyboard back to the app being captured.
        previousApp?.activate()

        captureTask = Task { @MainActor [weak self] in
            await self?.runCaptureLoop()
        }
    }

    /// Stops and opens the result.
    @objc func finish() {
        if !isRunning { return }
        let image = stitcher.makeImage()
        tearDown()

        if let image = image {
            completion(Capture(image: image, scale: scale))
        } else {
            completion(nil)
        }
    }

    @objc func cancel() {
        if !isRunning { return }
        tearDown()
        completion(nil)
    }

    // MARK: Auto-scroll

    /// Starts or stops scrolling the page for the user.
    @objc private func toggleAutoScroll() {
        if autoScrollTimer != nil {
            stopAutoScroll()
            statusLabel.stringValue = "Auto-scroll stopped"
            return
        }

        // Sending scroll events to other apps needs the Accessibility permission.
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let trusted = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        if !trusted {
            statusLabel.stringValue = "Allow Accessibility, then try again"
            statusLabel.textColor = .systemOrange
            return
        }

        // Scroll events go to whatever is under the mouse, so park it in the area.
        let area = globalRect
        let mainScreenHeight = NSScreen.screens.first?.frame.height ?? 0
        let center = CGPoint(x: area.midX, y: mainScreenHeight - area.midY)
        CGWarpMouseCursorPosition(center)

        idleFrames = 0
        autoButton.title = "Stop"
        statusLabel.stringValue = "Scrolling for you"
        statusLabel.textColor = .labelColor

        // A quarter of the area per step keeps plenty of overlap between frames.
        let step = Int32(max(20, selection.rect.height * 0.25))
        autoScrollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            let event = CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 1,
                wheel1: -step,
                wheel2: 0,
                wheel3: 0
            )
            event?.post(tap: .cghidEventTap)
        }
    }

    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
        autoButton.title = "Auto-scroll"
    }

    /// While auto-scrolling, a long run of unchanged frames means the bottom was reached.
    private func watchForPageEnd(_ result: Stitcher.AddResult) {
        if autoScrollTimer == nil {
            return
        }
        switch result {
        case .grew, .started:
            idleFrames = 0
        case .unchanged:
            idleFrames += 1
        case .lostTrack:
            stopAutoScroll()
        case .full:
            finish()
            return
        }
        if idleFrames >= 12 {
            finish()
        }
    }

    private func tearDown() {
        stopAutoScroll()
        isRunning = false
        captureTask?.cancel()
        captureTask = nil
        borderWindow?.orderOut(nil)
        borderWindow = nil
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: Capture loop

    @MainActor
    private func runCaptureLoop() async {
        let grabber: RegionGrabber
        do {
            grabber = try await ScreenCapturer.makeRegionGrabber(screen: selection.screen, rect: selection.rect)
        } catch {
            NSLog("Peekshot: scrolling capture could not start: \(error)")
            cancel()
            return
        }
        scale = grabber.scale

        let stitcher = self.stitcher
        while isRunning && !Task.isCancelled {
            do {
                let frame = try await grabber.grab()

                // Comparing frames is slow enough to keep off the main thread.
                let result = await Task.detached(priority: .userInitiated) {
                    return stitcher.add(frame)
                }.value

                if !isRunning { return }
                updateStatus(for: result)
                watchForPageEnd(result)
            } catch {
                NSLog("Peekshot: frame capture failed: \(error)")
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    private func updateStatus(for result: Stitcher.AddResult) {
        let heightInPoints = Int(CGFloat(stitcher.totalHeight) / scale)

        switch result {
        case .started:
            statusLabel.stringValue = "Scroll down slowly"
            statusLabel.textColor = .labelColor
        case .grew:
            statusLabel.stringValue = "Capturing · \(heightInPoints) pt tall"
            statusLabel.textColor = .labelColor
        case .lostTrack:
            statusLabel.stringValue = "Too fast. Scroll back up a little"
            statusLabel.textColor = .systemOrange
        case .full:
            statusLabel.stringValue = "Maximum height reached"
            statusLabel.textColor = .systemOrange
        case .unchanged:
            // Clear a "too fast" warning once the frames line up again.
            if statusLabel.textColor == .systemOrange && stitcher.totalHeight < 40000 {
                statusLabel.stringValue = "Back on track · \(heightInPoints) pt tall"
                statusLabel.textColor = .labelColor
            }
        }
    }

    // MARK: Windows

    /// The selected area in global screen coordinates.
    private var globalRect: NSRect {
        let origin = selection.screen.frame.origin
        return selection.rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func showBorder() {
        let thickness = RegionBorderView.thickness
        let frame = globalRect.insetBy(dx: -thickness, dy: -thickness)

        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.sharingType = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = RegionBorderView(frame: NSRect(origin: .zero, size: frame.size))
        window.orderFrontRegardless()
        borderWindow = window
    }

    private func showPanel() {
        let size = NSSize(width: 470, height: 44)
        let origin = panelOrigin(for: size)

        // A non-activating panel takes clicks without stealing focus from the scrolled app.
        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.sharingType = .none
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true

        statusLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.bezelStyle = .rounded
        let doneButton = NSButton(title: "Done", target: self, action: #selector(finish))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"

        autoButton.target = self
        autoButton.action = #selector(toggleAutoScroll)
        autoButton.bezelStyle = .rounded

        let stack = NSStackView(views: [statusLabel, autoButton, cancelButton, doneButton])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])

        panel.contentView = background
        panel.orderFrontRegardless()
        self.panel = panel
    }

    /// Puts the controls below the area, above it, or inside its bottom edge,
    /// whichever fits on screen first.
    private func panelOrigin(for size: NSSize) -> NSPoint {
        let area = globalRect
        let visible = selection.screen.visibleFrame
        let gap: CGFloat = 10

        var x = area.midX - size.width / 2
        x = max(visible.minX + gap, min(x, visible.maxX - size.width - gap))

        let below = area.minY - size.height - gap
        if below >= visible.minY {
            return NSPoint(x: x, y: below)
        }
        let above = area.maxY + gap
        if above + size.height <= visible.maxY {
            return NSPoint(x: x, y: above)
        }
        return NSPoint(x: x, y: area.minY + gap)
    }
}

import AppKit

final class PinWindow: NSWindow {
    override var canBecomeKey: Bool { return true }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

/// Image view for a pinned screenshot: drag to move, right-click for a menu.
final class PinImageView: NSImageView {
    override var mouseDownCanMoveWindow: Bool { return true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.close()
            return
        }
        window?.performDrag(with: event)
    }
}

/// A screenshot that floats above every other window.
final class PinWindowController: NSObject, NSWindowDelegate {
    private static var pins: [PinWindowController] = []

    private let window: PinWindow
    private let image: NSImage

    static func pin(_ image: NSImage) {
        let controller = PinWindowController(image: image)
        pins.append(controller)
        controller.window.orderFrontRegardless()
    }

    private init(image: NSImage) {
        self.image = image

        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        var size = image.size
        let fit = min(1, min(visible.width * 0.6 / size.width, visible.height * 0.6 / size.height))
        size = NSSize(width: size.width * fit, height: size.height * fit)

        let origin = NSPoint(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 24)
        window = PinWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentAspectRatio = size
        window.minSize = NSSize(width: 60, height: 60 * size.height / size.width)

        let imageView = PinImageView(frame: NSRect(origin: .zero, size: size))
        imageView.image = image
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        imageView.wantsLayer = true
        imageView.layer?.borderWidth = 1
        imageView.layer?.borderColor = NSColor.black.withAlphaComponent(0.25).cgColor

        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "Copy", action: #selector(copyImage), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)
        let closeItem = NSMenuItem(title: "Close", action: #selector(closePin), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)
        imageView.menu = menu

        window.contentView = imageView
    }

    @objc private func copyImage() {
        Output.copy(image)
    }

    @objc private func closePin() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        PinWindowController.pins.removeAll { $0 === self }
    }
}

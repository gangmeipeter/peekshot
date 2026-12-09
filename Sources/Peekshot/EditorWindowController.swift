import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine

/// Keeps the screenshot centered when the window is bigger than the image.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView = documentView else { return rect }

        if rect.width > documentView.frame.width {
            rect.origin.x = (documentView.frame.width - rect.width) / 2
        }
        if rect.height > documentView.frame.height {
            rect.origin.y = (documentView.frame.height - rect.height) / 2
        }
        return rect
    }
}

/// Routes the editor's command shortcuts, since the app has no visible menu bar.
final class EditorWindow: NSWindow {
    weak var editor: EditorWindowController?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = editor, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        // While typing text, let the text field have its shortcuts.
        if editor.canvas.isEditingText {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == [.command] {
            switch key {
            case "c": editor.copyAndClose(); return true
            case "s": editor.save(); return true
            case "z": editor.canvas.undo(); return true
            case "p": editor.pin(); return true
            case "w": close(); return true
            case "=", "+": editor.zoom(by: 1.25); return true
            case "-": editor.zoom(by: 0.8); return true
            case "0": editor.setZoom(1); return true
            default: break
            }
        }
        if flags == [.command, .shift] && key == "c" {
            editor.copyText()
            return true
        }
        if flags == [.command, .shift] && key == "z" {
            editor.canvas.redo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

final class EditorWindowController: NSObject, NSWindowDelegate {
    private static var openEditors: [EditorWindowController] = []

    let window: EditorWindow
    let canvas: CanvasView
    private let state = EditorState()
    private let scrollView = NSScrollView()
    private var observers: [AnyCancellable] = []

    @discardableResult
    static func open(with capture: Capture) -> EditorWindowController {
        let controller = EditorWindowController(capture: capture)
        openEditors.append(controller)
        controller.show()

        if Settings.copyOnCapture {
            Output.copy(NSImage(cgImage: capture.image, size: capture.pointSize))
        }
        return controller
    }

    private init(capture: Capture) {
        canvas = CanvasView(capture: capture, state: state)
        window = EditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.editor = self
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = "Peekshot"
        window.titlebarAppearsTransparent = false

        buildLayout()
        sizeWindowToFit()
        canvas.onSizeChanged = { [weak self] in
            self?.sizeWindowToFit()
        }

        // Picking a backdrop in the toolbar changes the canvas and refits the window.
        state.$backdropIndex
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] index in
                guard let self = self else { return }
                if index >= 0 && index < Backdrop.presets.count {
                    self.canvas.backdrop = Backdrop.presets[index]
                } else {
                    self.canvas.backdrop = nil
                }
                self.sizeWindowToFit()
            }
            .store(in: &observers)
    }

    private func buildLayout() {
        let actions = ToolbarActions(
            undo: { [weak self] in self?.canvas.undo() },
            redo: { [weak self] in self?.canvas.redo() },
            pin: { [weak self] in self?.pin() },
            copy: { [weak self] in self?.copyAndClose() },
            copyText: { [weak self] in self?.copyText() },
            save: { [weak self] in self?.save() }
        )
        let toolbar = NSHostingView(rootView: ToolbarView(state: state, actions: actions))
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentView = CenteringClipView()
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.windowBackgroundColor

        let container = NSView()
        container.addSubview(toolbar)
        container.addSubview(scrollView)
        window.contentView = container

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: container.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: ToolbarView.height),

            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    /// Opens at 100% when the image fits the screen, otherwise shrinks to fit.
    private func sizeWindowToFit() {
        let minimumWidth: CGFloat = 990
        let minimumHeight: CGFloat = 240
        // No border around the picture: the window shows the screenshot and nothing else.
        let margin: CGFloat = 0

        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let maxContentWidth = visible.width * 0.9
        let maxContentHeight = visible.height * 0.85 - ToolbarView.height

        let imageSize = canvas.canvasSize
        let widthZoom = (maxContentWidth - margin * 2) / imageSize.width
        let heightZoom = (maxContentHeight - margin * 2) / imageSize.height

        // Long scrolling captures fit the width and scroll, instead of shrinking to a sliver.
        let isVeryTall = imageSize.height > imageSize.width * 2
        var fitZoom = min(1, min(widthZoom, heightZoom))
        if isVeryTall {
            fitZoom = min(1, widthZoom)
        }
        canvas.zoom = fitZoom

        let contentWidth = max(minimumWidth, imageSize.width * fitZoom + margin * 2)
        let wantedHeight = max(minimumHeight, imageSize.height * fitZoom + margin * 2)
        let contentHeight = min(wantedHeight, maxContentHeight) + ToolbarView.height

        window.setContentSize(NSSize(width: contentWidth, height: contentHeight))
        window.contentMinSize = NSSize(width: minimumWidth, height: minimumHeight)
        window.center()
    }

    private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    func windowWillClose(_ notification: Notification) {
        EditorWindowController.openEditors.removeAll { $0 === self }
    }

    // MARK: Zoom

    func zoom(by factor: CGFloat) {
        setZoom(canvas.zoom * factor)
    }

    func setZoom(_ value: CGFloat) {
        canvas.commitText()
        canvas.zoom = min(8, max(0.1, value))
    }

    // MARK: Output

    func copyAndClose() {
        guard let image = canvas.renderedImage() else { return }
        Output.copy(image)
        autoSaveIfEnabled()
        window.close()
    }

    /// Copies the text found in the screenshot itself, ignoring annotations.
    func copyText() {
        TextRecognizer.copyText(from: canvas.capture.image)
    }

    func pin() {
        guard let image = canvas.renderedImage() else { return }
        PinWindowController.pin(image)
        autoSaveIfEnabled()
        window.close()
    }

    /// Writes the picture into the auto-save folder when that setting is on.
    /// Returns true when a file was written.
    @discardableResult
    private func autoSaveIfEnabled() -> Bool {
        if !Settings.autoSaveEnabled {
            return false
        }
        guard let bitmap = canvas.renderedBitmap(),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            return false
        }
        let url = Settings.autoSaveFolder.appendingPathComponent(Output.defaultFileName())
        do {
            try data.write(to: url)
            return true
        } catch {
            NSLog("Peekshot: auto-save failed: \(error)")
            Toast.show("Could not save to \(Settings.autoSaveFolder.lastPathComponent)")
            return false
        }
    }

    func save() {
        // With auto-save on, Save goes straight to the chosen folder.
        if autoSaveIfEnabled() {
            Toast.show("Saved to \(Settings.autoSaveFolder.lastPathComponent)")
            window.close()
            return
        }
        guard let bitmap = canvas.renderedBitmap() else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = Output.defaultFileName()
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first

        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = bitmap.representation(using: .png, properties: [:]) else { return }
            do {
                try data.write(to: url)
                self?.window.close()
            } catch {
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }
}

enum Output {
    static func copy(_ image: NSImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
    }

    /// Where multi-screen captures are kept so they can be pasted as files.
    private static var screenFilesFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let base = caches ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Peekshot/Screens", isDirectory: true)
    }

    /// Writes one PNG per screen and returns the files in the same order.
    /// They go to the auto-save folder when that setting is on. Otherwise they
    /// go to a cache folder that is emptied on the next multi-screen capture.
    static func writeScreenFiles(_ captures: [Capture]) -> [URL] {
        let fileManager = FileManager.default
        var folder = screenFilesFolder

        if Settings.autoSaveEnabled {
            folder = Settings.autoSaveFolder
        } else {
            try? fileManager.removeItem(at: folder)
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            NSLog("Peekshot: could not create \(folder.path): \(error)")
            return []
        }

        let baseName = defaultFileName().replacingOccurrences(of: ".png", with: "")
        var files: [URL] = []

        for index in 0..<captures.count {
            let capture = captures[index]
            let rep = NSBitmapImageRep(cgImage: capture.image)
            // Keeps the image at its on-screen size when pasted on a Retina display.
            rep.size = capture.pointSize
            guard let data = rep.representation(using: .png, properties: [:]) else { continue }

            let url = folder.appendingPathComponent("\(baseName) Screen \(index + 1).png")
            do {
                try data.write(to: url)
                files.append(url)
            } catch {
                NSLog("Peekshot: could not write \(url.path): \(error)")
            }
        }
        return files
    }

    /// Joins several screens into one picture, placed the way the displays are
    /// arranged. Uses the sharpest screen's pixel density, so nothing loses detail.
    /// Where displays differ in height, the leftover corner stays transparent.
    static func combine(_ screens: [(screen: NSScreen, capture: Capture)]) -> Capture? {
        guard let first = screens.first else { return nil }
        if screens.count == 1 {
            return first.capture
        }

        var bounds = first.screen.frame
        var scale = first.capture.scale
        for entry in screens {
            bounds = bounds.union(entry.screen.frame)
            scale = max(scale, entry.capture.scale)
        }

        let width = Int((bounds.width * scale).rounded())
        let height = Int((bounds.height * scale).rounded())
        let colorSpace = first.capture.image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        var context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        )
        if context == nil {
            // Some screen color spaces cannot back a bitmap; fall back to plain RGB.
            context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo
            )
        }
        guard let canvas = context else { return nil }
        canvas.interpolationQuality = .high

        // Screen frames and Core Graphics both count from the bottom-left.
        for entry in screens {
            let frame = entry.screen.frame
            let target = CGRect(
                x: (frame.minX - bounds.minX) * scale,
                y: (frame.minY - bounds.minY) * scale,
                width: frame.width * scale,
                height: frame.height * scale
            )
            canvas.draw(entry.capture.image, in: target)
        }

        guard let image = canvas.makeImage() else { return nil }
        return Capture(image: image, scale: scale)
    }

    /// Puts several image files on the clipboard as separate items.
    /// Each item carries the file and the PNG data, so apps that paste files
    /// get every image and apps that only read image data still get the first.
    static func copyFiles(_ files: [URL], to pasteboard: NSPasteboard = .general) {
        var items: [NSPasteboardItem] = []
        for file in files {
            let item = NSPasteboardItem()
            item.setString(file.absoluteString, forType: .fileURL)
            if let data = try? Data(contentsOf: file) {
                item.setData(data, forType: .png)
            }
            items.append(item)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(items)
    }

    static func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Peekshot \(formatter.string(from: Date())).png"
    }
}

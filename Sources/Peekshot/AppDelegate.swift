import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let selection = SelectionController()
    private var scrollSession: ScrollCaptureSession?
    private let inspector = InspectController()
    /// The last dragged area, kept so it can be captured again.
    private var lastArea: (screen: NSScreen, rect: CGRect)?
    private var repeatItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Peekshot")
        statusItem = item

        buildMainMenu()
        applyShortcuts()

        // The settings window posts this when a shortcut changes.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyShortcuts),
            name: Settings.shortcutsChanged,
            object: nil
        )

        if !ScreenCapturer.hasPermission() {
            ScreenCapturer.requestPermission()
        }

        openImageFromArguments()
        dumpScreensFromArguments()

        // `open Peekshot.app --args --launch-at-login on` (or `off`) sets the
        // login item without opening Settings. `./build.sh install` uses it.
        if let index = CommandLine.arguments.firstIndex(of: "--launch-at-login"), index + 1 < CommandLine.arguments.count {
            Settings.launchAtLogin = CommandLine.arguments[index + 1] == "on"
            NSLog("Peekshot: launch at login is now \(Settings.launchAtLogin)")
        }

        // Developer check: `Peekshot --settingstest folder` saves a picture of the settings window.
        if let index = CommandLine.arguments.firstIndex(of: "--settingstest"), index + 1 < CommandLine.arguments.count {
            let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            SettingsWindowController.shared.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                SettingsWindowController.shared.saveSnapshot(to: folder.appendingPathComponent("settings.png"))
                NSApp.terminate(nil)
            }
        }
    }

    /// Developer check: `open Peekshot.app --args --dumpscreens folder` captures
    /// every display, saves the PNGs and a report of their sizes, then quits.
    private func dumpScreensFromArguments() {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--dumpscreens"), index + 1 < arguments.count else {
            return
        }
        let folder = URL(fileURLWithPath: arguments[index + 1])

        Task { @MainActor in
            var report = "permission \(ScreenCapturer.hasPermission())\n"
            var number = 0
            for screen in NSScreen.screens {
                number += 1
                report += "screen \(number): frame \(screen.frame) backing scale \(screen.backingScaleFactor)\n"
                do {
                    let capture = try await ScreenCapturer.capture(screen: screen)
                    report += "  image \(capture.image.width)x\(capture.image.height) scale \(capture.scale)\n"
                    if let buffer = PixelBuffer(image: capture.image) {
                        report += "  black edges (px): \(SelfTest.blackEdges(of: buffer))\n"
                    }
                    let rep = NSBitmapImageRep(cgImage: capture.image)
                    try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("screen-\(number).png"))
                } catch {
                    report += "  failed: \(error)\n"
                }
            }
            let all = await self.captureEveryScreen()
            if let combined = Output.combine(all) {
                report += "combined \(combined.image.width)x\(combined.image.height) scale \(combined.scale)\n"
                let rep = NSBitmapImageRep(cgImage: combined.image)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("screens-combined.png"))
            }
            try? report.write(to: folder.appendingPathComponent("screens-report.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    /// `Peekshot --open /path/to/image.png` opens an existing image in the editor.
    private func openImageFromArguments() {
        let arguments = CommandLine.arguments
        guard let flagIndex = arguments.firstIndex(of: "--open"), flagIndex + 1 < arguments.count else {
            return
        }
        let path = arguments[flagIndex + 1]
        guard let image = NSImage(contentsOfFile: path),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NSLog("Peekshot: could not open image at \(path)")
            return
        }
        let scale = CGFloat(cgImage.width) / max(1, image.size.width)
        let editor = EditorWindowController.open(with: Capture(image: cgImage, scale: scale))

        if let testIndex = arguments.firstIndex(of: "--selftest"), testIndex + 1 < arguments.count {
            SelfTest.run(editor: editor, outputFolder: arguments[testIndex + 1])
        }
    }

    /// Registers the global hotkeys from the settings and rebuilds the menu to match.
    @objc private func applyShortcuts() {
        HotKey.unregisterAll()
        for action in CaptureAction.allCases {
            guard let shortcut = Settings.shortcut(for: action) else { continue }
            HotKey.register(id: action.hotKeyID, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
                self?.perform(action)
            }
        }
        rebuildMenu()
    }

    private func perform(_ action: CaptureAction) {
        switch action {
        case .area: captureArea()
        case .screen: captureScreen()
        case .allScreens: captureAllScreens()
        case .allScreensCombined: captureAllScreensCombined()
        case .repeatArea: repeatLastArea()
        case .scrolling: captureScrolling()
        case .text: captureText()
        case .color: pickColor()
        case .ruler: measure()
        }
    }

    private func selector(for action: CaptureAction) -> Selector {
        switch action {
        case .area: return #selector(captureArea)
        case .screen: return #selector(captureScreen)
        case .allScreens: return #selector(captureAllScreens)
        case .allScreensCombined: return #selector(captureAllScreensCombined)
        case .repeatArea: return #selector(repeatLastArea)
        case .scrolling: return #selector(captureScrolling)
        case .text: return #selector(captureText)
        case .color: return #selector(pickColor)
        case .ruler: return #selector(measure)
        }
    }

    /// A menu item that shows the action's current shortcut next to its name.
    private func menuItem(for action: CaptureAction) -> NSMenuItem {
        let item = NSMenuItem(title: action.title, action: selector(for: action), keyEquivalent: "")
        item.target = self

        // Menus can only show single-character keys, so named keys like F5 are left blank.
        if let shortcut = Settings.shortcut(for: action), shortcut.key.count == 1 {
            item.keyEquivalent = shortcut.key.lowercased()
            item.keyEquivalentModifierMask = shortcut.menuModifiers
        }
        return item
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        menu.addItem(menuItem(for: .area))
        menu.addItem(menuItem(for: .screen))
        menu.addItem(menuItem(for: .allScreens))
        menu.addItem(menuItem(for: .allScreensCombined))

        let delayedItem = NSMenuItem(title: "Capture Screen in 3 Seconds", action: #selector(captureScreenDelayed), keyEquivalent: "")
        delayedItem.target = self
        menu.addItem(delayedItem)

        let repeatAreaItem = menuItem(for: .repeatArea)
        repeatAreaItem.isEnabled = lastArea != nil
        menu.addItem(repeatAreaItem)
        repeatItem = repeatAreaItem

        menu.addItem(menuItem(for: .scrolling))
        menu.addItem(menuItem(for: .text))

        menu.addItem(NSMenuItem.separator())
        menu.addItem(menuItem(for: .color))
        menu.addItem(menuItem(for: .ruler))

        menu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: "Quit Peekshot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem?.menu = menu
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    /// A hidden Edit menu so cut, copy and paste work while typing text.
    private func buildMainMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: Capture

    @objc func captureArea() {
        guard checkPermission() else { return }
        if isBusy { return }
        selection.begin { [weak self] result in
            guard let result = result else { return }
            self?.lastArea = (result.screen, result.rect)
            self?.repeatItem?.isEnabled = true
            EditorWindowController.open(with: result.capture)
        }
    }

    /// Captures every connected display. The main screen comes first, then the
    /// rest from left to right.
    @MainActor
    private func captureEveryScreen() async -> [(screen: NSScreen, capture: Capture)] {
        var screens = NSScreen.screens
        let main = screens.isEmpty ? nil : screens.removeFirst()
        screens.sort { $0.frame.minX < $1.frame.minX }
        if let main = main {
            screens.insert(main, at: 0)
        }

        var results: [(screen: NSScreen, capture: Capture)] = []
        for screen in screens {
            do {
                let capture = try await ScreenCapturer.capture(screen: screen)
                results.append((screen, capture))
            } catch {
                NSLog("Peekshot: capture failed for a screen: \(error)")
            }
        }
        return results
    }

    /// Captures every display and puts them all on the clipboard, so one paste
    /// drops in one image per screen. No editor opens.
    @objc func captureAllScreens() {
        guard checkPermission() else { return }
        if isBusy { return }

        Task { @MainActor in
            let results = await self.captureEveryScreen()
            if results.isEmpty {
                Toast.show("Could not capture the screens")
                return
            }

            let files = Output.writeScreenFiles(results.map { $0.capture })
            if files.isEmpty {
                Toast.show("Could not save the screenshots")
                return
            }
            Output.copyFiles(files)

            if files.count == 1 {
                Toast.show("Copied 1 screen")
            } else {
                Toast.show("Copied \(files.count) screens as \(files.count) images")
            }
        }
    }

    /// Captures every display and joins them into one picture, laid out the way
    /// the displays are arranged. Opens in the editor.
    @objc func captureAllScreensCombined() {
        guard checkPermission() else { return }
        if isBusy { return }

        Task { @MainActor in
            let results = await self.captureEveryScreen()
            guard let combined = Output.combine(results) else {
                Toast.show("Could not capture the screens")
                return
            }
            EditorWindowController.open(with: combined)
        }
    }

    /// Captures the same spot as the last area capture, with no dragging.
    @objc func repeatLastArea() {
        guard checkPermission() else { return }
        if isBusy { return }
        guard let area = lastArea else {
            Toast.show("No area captured yet")
            return
        }

        Task { @MainActor in
            do {
                let screenCapture = try await ScreenCapturer.capture(screen: area.screen)
                if let part = screenCapture.cropped(to: area.rect) {
                    EditorWindowController.open(with: part)
                }
            } catch {
                NSLog("Peekshot: repeat capture failed: \(error)")
            }
        }
    }

    /// Counts down so there is time to open a menu or hover something first.
    @objc func captureScreenDelayed() {
        guard checkPermission() else { return }
        if isBusy { return }
        countDown(from: 3)
    }

    private func countDown(from seconds: Int) {
        if seconds == 0 {
            // Take the notice away first so it is not in the picture.
            Toast.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.captureScreen()
            }
            return
        }
        Toast.show("Capturing in \(seconds)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.countDown(from: seconds - 1)
        }
    }

    /// True while any overlay or capture is on screen.
    private var isBusy: Bool {
        return selection.isActive || inspector.isActive || scrollSession != nil
    }

    /// Shows a loupe; a click copies the color under it as hex.
    @objc func pickColor() {
        guard checkPermission() else { return }
        if isBusy { return }
        inspector.begin(mode: .color)
    }

    /// Shows the distance between the edges around the mouse; a click copies it.
    @objc func measure() {
        guard checkPermission() else { return }
        if isBusy { return }
        inspector.begin(mode: .ruler)
    }

    /// Select an area and get its text on the clipboard. No editor opens.
    @objc func captureText() {
        guard checkPermission() else { return }
        if isBusy { return }

        // Go back to the app the user was in, so they can paste straight away.
        let previousApp = NSWorkspace.shared.frontmostApplication

        selection.begin { result in
            previousApp?.activate()
            guard let result = result else { return }
            TextRecognizer.copyText(from: result.capture.image)
        }
    }

    @objc func captureScrolling() {
        // The same shortcut finishes a capture that is already running.
        if let running = scrollSession {
            running.finish()
            return
        }
        guard checkPermission() else { return }
        if isBusy { return }

        // Remember the app being captured so it gets focus back for scrolling.
        let previousApp = NSWorkspace.shared.frontmostApplication

        selection.begin(allowWindows: false) { [weak self] result in
            guard let self = self, let result = result else { return }
            let session = ScrollCaptureSession(selection: result) { [weak self] capture in
                self?.scrollSession = nil
                guard let capture = capture else { return }
                EditorWindowController.open(with: capture)
            }
            self.scrollSession = session
            session.start(returningFocusTo: previousApp)
        }
    }

    @objc func captureScreen() {
        guard checkPermission() else { return }
        if isBusy { return }

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        guard let target = screen else { return }

        Task { @MainActor in
            do {
                let capture = try await ScreenCapturer.capture(screen: target)
                EditorWindowController.open(with: capture)
            } catch {
                NSLog("Peekshot: screen capture failed: \(error)")
            }
        }
    }

    private func checkPermission() -> Bool {
        if ScreenCapturer.hasPermission() {
            return true
        }
        ScreenCapturer.requestPermission()

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Peekshot needs Screen Recording permission"
        alert.informativeText = "Turn on Peekshot in System Settings, Privacy & Security, Screen & System Audio Recording. Then quit and reopen Peekshot."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            if let url = URL(string: address) {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }
}

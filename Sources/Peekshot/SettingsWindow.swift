import AppKit
import SwiftUI

/// Backs the settings window and keeps it in step with `Settings`.
final class SettingsModel: ObservableObject {
    @Published var copyOnCapture = Settings.copyOnCapture {
        didSet { Settings.copyOnCapture = copyOnCapture }
    }
    @Published var autoSaveEnabled = Settings.autoSaveEnabled {
        didSet { Settings.autoSaveEnabled = autoSaveEnabled }
    }
    @Published var autoSaveFolder = Settings.autoSaveFolder {
        didSet { Settings.autoSaveFolder = autoSaveFolder }
    }
    @Published var launchAtLogin = Settings.launchAtLogin {
        didSet {
            if launchAtLogin != Settings.launchAtLogin {
                Settings.launchAtLogin = launchAtLogin
            }
        }
    }

    /// The action whose shortcut is being recorded right now.
    @Published var recording: CaptureAction?
    /// Changes whenever a shortcut changes, to redraw the list.
    @Published var shortcutVersion = 0

    private var keyMonitor: Any?

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = autoSaveFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            autoSaveFolder = url
        }
    }

    // MARK: Recording shortcuts

    func startRecording(_ action: CaptureAction) {
        stopRecording()
        recording = action

        // The global hotkeys would swallow the key press, so switch them off while recording.
        HotKey.unregisterAll()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event, for: action)
            return nil
        }
    }

    func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if recording != nil {
            recording = nil
            // Tells the app to register the hotkeys again.
            NotificationCenter.default.post(name: Settings.shortcutsChanged, object: nil)
        }
    }

    private func handleKey(_ event: NSEvent, for action: CaptureAction) {
        let escapeKeyCode: UInt16 = 53
        let deleteKeyCode: UInt16 = 51
        let modifiers = Shortcut.carbonModifiers(from: event.modifierFlags)

        if event.keyCode == escapeKeyCode && modifiers == 0 {
            stopRecording()
            return
        }
        if event.keyCode == deleteKeyCode && modifiers == 0 {
            Settings.setShortcut(nil, for: action)
            finishRecording()
            return
        }

        // A bare key or Shift alone would break normal typing everywhere.
        let hasStrongModifier = event.modifierFlags.contains(.command)
            || event.modifierFlags.contains(.control)
            || event.modifierFlags.contains(.option)
        guard hasStrongModifier, let key = SettingsModel.keyName(for: event) else {
            NSSound.beep()
            return
        }

        let shortcut = Shortcut(keyCode: Int(event.keyCode), modifiers: modifiers, key: key)

        // One shortcut, one action: take it away from whoever had it.
        for other in CaptureAction.allCases where other != action {
            if let existing = Settings.shortcut(for: other),
               existing.keyCode == shortcut.keyCode, existing.modifiers == shortcut.modifiers {
                Settings.setShortcut(nil, for: other)
            }
        }
        Settings.setShortcut(shortcut, for: action)
        finishRecording()
    }

    private func finishRecording() {
        shortcutVersion += 1
        stopRecording()
    }

    func clearShortcut(_ action: CaptureAction) {
        Settings.setShortcut(nil, for: action)
        shortcutVersion += 1
    }

    func resetShortcuts() {
        stopRecording()
        Settings.resetShortcuts()
        shortcutVersion += 1
    }

    /// A readable name for the pressed key.
    static func keyName(for event: NSEvent) -> String? {
        let named: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
            98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
        ]
        if let name = named[event.keyCode] {
            return name
        }
        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty else {
            return nil
        }
        // With Shift held, "2" arrives as "@". The key code tells the real key.
        let digits: [UInt16: String] = [
            29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9"
        ]
        if let digit = digits[event.keyCode] {
            return digit
        }
        return characters.uppercased()
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("General").font(.headline)
                Toggle("Open Peekshot when I log in", isOn: $model.launchAtLogin)
                Toggle("Copy each capture to the clipboard right away", isOn: $model.copyOnCapture)
                Toggle("Also save a PNG whenever I copy, pin or save", isOn: $model.autoSaveEnabled)

                HStack(spacing: 8) {
                    Text(model.autoSaveFolder.path)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Choose Folder…") {
                        model.chooseFolder()
                    }
                }
                .padding(.leading, 20)
                .disabled(!model.autoSaveEnabled)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Shortcuts").font(.headline)
                ForEach(CaptureAction.allCases) { action in
                    shortcutRow(action)
                }
                HStack {
                    Text("Click a shortcut, then press the new keys. Delete removes it, Esc cancels.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset All") {
                        model.resetShortcuts()
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func shortcutRow(_ action: CaptureAction) -> some View {
        let isRecording = model.recording == action
        // Reading the version makes this row refresh after a change.
        _ = model.shortcutVersion
        let shortcut = Settings.shortcut(for: action)

        var label = "None"
        if isRecording {
            label = "Press keys…"
        } else if let shortcut = shortcut {
            label = shortcut.displayString
        }

        return HStack {
            Text(action.title)
            Spacer()
            Button {
                if isRecording {
                    model.stopRecording()
                } else {
                    model.startRecording(action)
                }
            } label: {
                Text(label)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 110)
            }
            .tint(isRecording ? .accentColor : nil)
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var model: SettingsModel?

    func show() {
        if window == nil {
            let newModel = SettingsModel()
            let hosting = NSHostingController(rootView: SettingsView(model: newModel))
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "Peekshot Settings"
            newWindow.styleMask = [.titled, .closable]
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.center()
            window = newWindow
            model = newModel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Saves a picture of the settings window, for the README.
    func saveSnapshot(to url: URL) {
        guard let content = window?.contentView,
              let snapshot = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            return
        }
        content.cacheDisplay(in: content.bounds, to: snapshot)
        try? snapshot.representation(using: .png, properties: [:])?.write(to: url)
    }

    func windowWillClose(_ notification: Notification) {
        model?.stopRecording()
        window = nil
        model = nil
    }
}

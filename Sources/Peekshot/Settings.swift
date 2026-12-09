import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// A global keyboard shortcut: a key plus Carbon modifier flags.
struct Shortcut: Equatable {
    let keyCode: Int
    let modifiers: Int
    /// The key as shown to the user, for example "2" or "F5".
    let key: String

    /// For example "⌥⇧2".
    var displayString: String {
        var text = ""
        if modifiers & controlKey != 0 { text += "⌃" }
        if modifiers & optionKey != 0 { text += "⌥" }
        if modifiers & shiftKey != 0 { text += "⇧" }
        if modifiers & cmdKey != 0 { text += "⌘" }
        return text + key.uppercased()
    }

    /// The same modifiers in the form menu items use.
    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { flags.insert(.control) }
        if modifiers & optionKey != 0 { flags.insert(.option) }
        if modifiers & shiftKey != 0 { flags.insert(.shift) }
        if modifiers & cmdKey != 0 { flags.insert(.command) }
        return flags
    }

    /// Turns the modifier flags of a key press into Carbon flags.
    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> Int {
        var result = 0
        if flags.contains(.control) { result |= controlKey }
        if flags.contains(.option) { result |= optionKey }
        if flags.contains(.shift) { result |= shiftKey }
        if flags.contains(.command) { result |= cmdKey }
        return result
    }
}

/// Everything that can have a global shortcut.
enum CaptureAction: String, CaseIterable, Identifiable {
    case area, screen, allScreens, allScreensCombined, repeatArea, scrolling, text, color, ruler

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .area: return "Capture Area"
        case .screen: return "Capture Screen"
        case .allScreens: return "Capture All Screens"
        case .allScreensCombined: return "Capture All Screens as One Image"
        case .repeatArea: return "Repeat Last Area"
        case .scrolling: return "Capture Scrolling Area"
        case .text: return "Capture Text"
        case .color: return "Pick Color"
        case .ruler: return "Measure"
        }
    }

    /// The number Carbon uses to tell the hotkeys apart.
    var hotKeyID: UInt32 {
        switch self {
        case .area: return 1
        case .screen: return 2
        case .scrolling: return 3
        case .text: return 4
        case .color: return 5
        case .ruler: return 6
        case .repeatArea: return 7
        case .allScreens: return 8
        case .allScreensCombined: return 9
        }
    }

    var defaultShortcut: Shortcut? {
        switch self {
        case .area: return Shortcut(keyCode: kVK_ANSI_2, modifiers: cmdKey | shiftKey, key: "2")
        case .screen: return Shortcut(keyCode: kVK_ANSI_1, modifiers: cmdKey | shiftKey, key: "1")
        case .allScreens: return Shortcut(keyCode: kVK_ANSI_0, modifiers: cmdKey | shiftKey, key: "0")
        case .allScreensCombined: return Shortcut(keyCode: kVK_ANSI_1, modifiers: controlKey | shiftKey, key: "1")
        case .repeatArea: return Shortcut(keyCode: kVK_ANSI_1, modifiers: optionKey | shiftKey, key: "1")
        case .scrolling: return Shortcut(keyCode: kVK_ANSI_D, modifiers: cmdKey | shiftKey, key: "D")
        case .text: return Shortcut(keyCode: kVK_ANSI_2, modifiers: optionKey | shiftKey, key: "2")
        case .color: return Shortcut(keyCode: kVK_ANSI_3, modifiers: optionKey | shiftKey, key: "3")
        case .ruler: return Shortcut(keyCode: kVK_ANSI_4, modifiers: optionKey | shiftKey, key: "4")
        }
    }
}

/// User preferences, kept in UserDefaults.
enum Settings {
    private static let defaults = UserDefaults.standard

    /// Posted when shortcuts change, so the app can register them again.
    static let shortcutsChanged = Notification.Name("PeekshotShortcutsChanged")

    // MARK: Shortcuts

    /// The shortcut for an action, or nil when the user removed it.
    static func shortcut(for action: CaptureAction) -> Shortcut? {
        let base = "shortcut.\(action.rawValue)"
        if defaults.bool(forKey: base + ".cleared") {
            return nil
        }
        guard let key = defaults.string(forKey: base + ".key") else {
            return action.defaultShortcut
        }
        return Shortcut(
            keyCode: defaults.integer(forKey: base + ".keyCode"),
            modifiers: defaults.integer(forKey: base + ".modifiers"),
            key: key
        )
    }

    /// Pass nil to remove the shortcut.
    static func setShortcut(_ shortcut: Shortcut?, for action: CaptureAction) {
        let base = "shortcut.\(action.rawValue)"
        if let shortcut = shortcut {
            defaults.set(false, forKey: base + ".cleared")
            defaults.set(shortcut.keyCode, forKey: base + ".keyCode")
            defaults.set(shortcut.modifiers, forKey: base + ".modifiers")
            defaults.set(shortcut.key, forKey: base + ".key")
        } else {
            defaults.set(true, forKey: base + ".cleared")
        }
        NotificationCenter.default.post(name: shortcutsChanged, object: nil)
    }

    static func resetShortcuts() {
        for action in CaptureAction.allCases {
            let base = "shortcut.\(action.rawValue)"
            for suffix in [".cleared", ".keyCode", ".modifiers", ".key"] {
                defaults.removeObject(forKey: base + suffix)
            }
        }
        NotificationCenter.default.post(name: shortcutsChanged, object: nil)
    }

    // MARK: Saving and copying

    /// Copy every new capture to the clipboard as soon as it is taken.
    static var copyOnCapture: Bool {
        get { return defaults.bool(forKey: "copyOnCapture") }
        set { defaults.set(newValue, forKey: "copyOnCapture") }
    }

    /// Save a PNG to the folder whenever a screenshot is copied, pinned or saved.
    static var autoSaveEnabled: Bool {
        get { return defaults.bool(forKey: "autoSaveEnabled") }
        set { defaults.set(newValue, forKey: "autoSaveEnabled") }
    }

    static var autoSaveFolder: URL {
        get {
            if let path = defaults.string(forKey: "autoSaveFolder") {
                return URL(fileURLWithPath: path)
            }
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            return desktop ?? URL(fileURLWithPath: NSHomeDirectory())
        }
        set { defaults.set(newValue.path, forKey: "autoSaveFolder") }
    }

    // MARK: Launch at login

    static var launchAtLogin: Bool {
        get { return SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("Peekshot: could not change launch at login: \(error)")
            }
        }
    }
}

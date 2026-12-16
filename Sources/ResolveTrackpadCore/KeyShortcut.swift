import Foundation

/// Platform-independent modifier bitmask matching macOS shortcut keys.
public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// True when at least one non-Shift shortcut modifier is held (prevents stealing Shift+letter typing).
    public var hasPrimaryModifier: Bool {
        contains(.command) || contains(.control) || contains(.option)
    }

    public var displaySymbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }
}

/// Customizable macOS keyboard shortcut represented by a Carbon virtual key code and modifier set.
public struct KeyShortcut: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: ShortcutModifiers

    public init(keyCode: UInt16, modifiers: ShortcutModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Default shortcut matching PinchZoom for Resolve: ⌃⌥⌘M
    public static let defaultZoomCenterToggle = KeyShortcut(
        keyCode: 46, // kVK_ANSI_M
        modifiers: [.control, .option, .command]
    )

    public var isValidGlobalShortcut: Bool {
        modifiers.hasPrimaryModifier
    }

    public func matches(keyCode: UInt16, modifiers: ShortcutModifiers) -> Bool {
        self.keyCode == keyCode && self.modifiers == modifiers
    }

    public var displayString: String {
        modifiers.displaySymbols + KeyCodeDisplay.label(for: keyCode)
    }
}

public enum KeyCodeDisplay {
    private static let mapping: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
        50: "`", 51: "⌫", 53: "⎋",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    public static func label(for keyCode: UInt16) -> String {
        mapping[keyCode] ?? "Key(\(keyCode))"
    }
}

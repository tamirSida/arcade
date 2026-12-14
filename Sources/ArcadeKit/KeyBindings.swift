import Foundation

/// Remappable keyboard bindings: each logical button has up to `slots` key codes.
/// Stored as JSON in UserDefaults; `KeyBindings.active` is what games read for on-screen hints.
public struct KeyBindings: Codable, Equatable, Sendable {
    public static let slots = 2
    /// Button raw value (as a string, for JSON) -> key codes, primary first.
    public private(set) var map: [String: [UInt16]]

    public init(map: [Button: [UInt16]]) {
        var m: [String: [UInt16]] = [:]
        for (b, codes) in map { m[String(b.rawValue)] = Array(codes.prefix(KeyBindings.slots)) }
        self.map = m
    }

    public static let defaults = KeyBindings(map: [
        .up: [126, 13],      // Up arrow, W
        .down: [125, 1],     // Down arrow, S
        .left: [123, 0],     // Left arrow, A
        .right: [124, 2],    // Right arrow, D
        .start: [36, 49],    // Return, Space
        .action: [6, 7],     // Z, X
        .pause: [35, 53],    // P, Escape
        .back: [12, 51],     // Q, Delete
        .coin: [8, 23],      // C, 5
    ])

    /// Keys that work even when unbound (keypad Enter = Start, Escape = Pause), unless the
    /// player has bound that key to something else. Guarantees a keyboard way to pause.
    static let fixedAliases: [UInt16: Button] = [76: .start, 53: .pause]

    /// What games show in hints. Updated by the app whenever bindings change (main thread).
    nonisolated(unsafe) public static var active = KeyBindings.defaults

    static func button(forKeyCode code: UInt16, in b: KeyBindings) -> Button? { b.button(forKeyCode: code) }

    public func keys(for b: Button) -> [UInt16] { map[String(b.rawValue)] ?? [] }

    public func button(forKeyCode code: UInt16) -> Button? {
        for b in Button.allCases where keys(for: b).contains(code) { return b }
        return KeyBindings.fixedAliases[code]
    }

    /// Bind `code` to `button` in `slot`. If another button owned the key, that button gets the
    /// key that `slot` held before (a swap), so rebinding never silently leaves a button unbound
    /// when it can be avoided. Re-binding a key already in the other slot of the same button swaps slots.
    public mutating func assign(_ code: UInt16, to button: Button, slot: Int) {
        let s = max(0, min(KeyBindings.slots - 1, slot))
        var mine = keys(for: button)
        let displaced: UInt16? = s < mine.count ? mine[s] : nil
        if let i = mine.firstIndex(of: code) {
            // Same button: swap the two slots (or nothing to do).
            if let d = displaced, i != s { mine[i] = d; mine[s] = code }
            map[String(button.rawValue)] = mine
            return
        }
        for b in Button.allCases where b != button {
            var k = keys(for: b)
            if let i = k.firstIndex(of: code) {
                if let d = displaced, !k.contains(d) { k[i] = d } else { k.remove(at: i) }
                map[String(b.rawValue)] = k
            }
        }
        if s < mine.count { mine[s] = code } else { mine.append(code) }
        map[String(button.rawValue)] = Array(mine.prefix(KeyBindings.slots))
    }

    public mutating func clear(_ button: Button, slot: Int) {
        var k = keys(for: button)
        if slot < k.count { k.remove(at: slot) }
        map[String(button.rawValue)] = k
    }

    /// Buttons left with no key at all (the settings UI warns about these).
    public var unboundButtons: [Button] { Button.allCases.filter { keys(for: $0).isEmpty && !KeyBindings.fixedAliases.values.contains($0) } }

    /// Label for the first key of a button, for hints (e.g. "C", "RETURN").
    public func label(_ b: Button) -> String {
        guard let k = keys(for: b).first else { return KeyBindings.fallbackLabel(b) }
        return KeyBindings.keyName(k)
    }

    /// At most 4 characters, for tight in-game hints ("RET", "SPC", "DEL").
    public func shortLabel(_ b: Button) -> String {
        guard let k = keys(for: b).first else { return KeyBindings.fallbackLabel(b) }
        return KeyBindings.shortName(k)
    }

    static func fallbackLabel(_ b: Button) -> String {
        switch b {
        case .start: return "ENTER"
        case .pause: return "ESC"
        default: return "-"
        }
    }

    public static func shortName(_ code: UInt16) -> String {
        let short: [UInt16: String] = [36: "RET", 49: "SPC", 51: "DEL", 53: "ESC", 76: "ENT", 117: "FDEL",
                                       48: "TAB", 115: "HOME", 116: "PGUP", 121: "PGDN", 123: "LEFT", 124: "RGHT",
                                       125: "DOWN", 126: "UP", 71: "CLR", 114: "HELP"]
        if let s = short[code] { return s }
        let n = keyName(code)
        return n.count <= 4 ? n : "K" + String(code)
    }

    public static func keyName(_ code: UInt16) -> String {
        if let n = names[code] { return n }
        return "KEY\(code)"
    }

    static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 36: "RETURN", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "TAB", 49: "SPACE", 50: "`", 51: "DELETE", 53: "ESC", 76: "ENTER",
        82: "KP0", 83: "KP1", 84: "KP2", 85: "KP3", 86: "KP4", 87: "KP5", 88: "KP6", 89: "KP7", 91: "KP8",
        92: "KP9", 65: "KP.", 67: "KP*", 69: "KP+", 75: "KP/", 78: "KP-", 81: "KP=", 71: "CLEAR",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 109: "F10", 111: "F12",
        115: "HOME", 116: "PGUP", 117: "FWDDEL", 118: "F4", 119: "END", 120: "F2", 121: "PGDN", 122: "F1",
        123: "LEFT", 124: "RIGHT", 125: "DOWN", 126: "UP", 114: "HELP", 10: "ISO", 105: "F13", 107: "F14",
        113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    // MARK: Persistence

    static let defaultsKey = "arcade.keybindings"

    public static func load(from d: UserDefaults) -> KeyBindings {
        guard let data = d.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(KeyBindings.self, from: data) else { return .defaults }
        // Normalise: known buttons only, at most `slots` keys each, every key used once.
        var b = KeyBindings(map: [:])
        var used = Set<UInt16>()
        for button in Button.allCases {
            guard let stored = decoded.map[String(button.rawValue)] else { continue }
            var k: [UInt16] = []
            for code in stored where !used.contains(code) && k.count < slots { k.append(code); used.insert(code) }
            b.map[String(button.rawValue)] = k
        }
        // Buttons added in later versions get their default keys, if those keys are still free.
        for button in Button.allCases where decoded.map[String(button.rawValue)] == nil {
            let free = KeyBindings.defaults.keys(for: button).filter { !used.contains($0) }
            free.forEach { used.insert($0) }
            b.map[String(button.rawValue)] = free
        }
        return b
    }

    public func save(to d: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: KeyBindings.defaultsKey) }
    }
}

extension Button {
    /// Human-readable name for settings and hints.
    public var displayName: String {
        switch self {
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .start: return "Start / Confirm"
        case .action: return "Action / Scores"
        case .pause: return "Pause"
        case .back: return "Back / Cancel"
        case .coin: return "Insert Coin"
        }
    }
}

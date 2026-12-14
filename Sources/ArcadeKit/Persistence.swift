import Foundation

public struct HighScoreEntry: Codable, Equatable, Sendable {
    public var initials: String
    public var score: Int
    public var level: Int
    public var date: Date

    public init(initials: String, score: Int, level: Int, date: Date = Date()) {
        self.initials = HighScoreEntry.sanitize(initials)
        self.score = max(0, score)
        self.level = max(1, level)
        self.date = date
    }

    static func sanitize(_ s: String) -> String {
        let allowed = s.uppercased().filter { ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == " " || $0 == "." }
        let clipped = String(allowed.prefix(3))
        return clipped.trimmingCharacters(in: .whitespaces).isEmpty ? "???" : clipped
    }
}

/// Per-game top-10 table persisted in UserDefaults.
public final class HighScoreStore {
    public static let maxEntries = 10
    private let defaults: UserDefaults
    private var cache: [String: [HighScoreEntry]] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ gameID: String) -> String { "arcade.highscores.\(gameID)" }

    public func entries(for gameID: String) -> [HighScoreEntry] {
        if let c = cache[gameID] { return c }
        var list: [HighScoreEntry] = []
        if let data = defaults.data(forKey: key(gameID)) {
            // Lossy decode: one bad element doesn't discard the whole table.
            if let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                for item in raw where item is [String: Any] && JSONSerialization.isValidJSONObject(item) {
                    if let d = try? JSONSerialization.data(withJSONObject: item),
                       let e = try? JSONDecoder().decode(HighScoreEntry.self, from: d) {
                        list.append(HighScoreEntry(initials: e.initials, score: e.score, level: e.level, date: e.date))
                    }
                }
            }
        }
        list = normalized(list)
        cache[gameID] = list
        return list
    }

    private func normalized(_ list: [HighScoreEntry]) -> [HighScoreEntry] {
        Array(list.filter { $0.score > 0 }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.date < $1.date }
            .prefix(Self.maxEntries))
    }

    public func topScore(for gameID: String) -> Int { entries(for: gameID).first?.score ?? 0 }

    public func qualifies(_ score: Int, for gameID: String) -> Bool {
        guard score > 0 else { return false }
        let list = entries(for: gameID)
        return list.count < Self.maxEntries || score > (list.last?.score ?? 0)
    }

    /// Insert and persist; returns the 0-based rank, or nil if it did not place.
    @discardableResult
    public func submit(_ entry: HighScoreEntry, for gameID: String) -> Int? {
        guard qualifies(entry.score, for: gameID) else { return nil }
        var list = entries(for: gameID)
        list.append(entry)
        list = normalized(list)
        cache[gameID] = list
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key(gameID)) }
        return list.firstIndex(of: entry)
    }

    public func reset(gameID: String) {
        cache[gameID] = []
        defaults.removeObject(forKey: key(gameID))
    }
}

/// App-wide settings persisted in UserDefaults.
public final class ArcadeSettings: ObservableObject {
    private let defaults: UserDefaults

    // Sound
    @Published public var volume: Double { didSet { if volume != ArcadeSettings.clamp01(volume, 0.7) { volume = ArcadeSettings.clamp01(volume, 0.7) }; defaults.set(volume, forKey: "arcade.volume") } }
    @Published public var musicVolume: Double { didSet { if musicVolume != ArcadeSettings.clamp01(musicVolume, 0.7) { musicVolume = ArcadeSettings.clamp01(musicVolume, 0.7) }; defaults.set(musicVolume, forKey: "arcade.musicVolume") } }
    @Published public var effectsVolume: Double { didSet { if effectsVolume != ArcadeSettings.clamp01(effectsVolume, 0.7) { effectsVolume = ArcadeSettings.clamp01(effectsVolume, 0.7) }; defaults.set(effectsVolume, forKey: "arcade.effectsVolume") } }
    @Published public var ambientVolume: Double { didSet { if ambientVolume != ArcadeSettings.clamp01(ambientVolume, 0.7) { ambientVolume = ArcadeSettings.clamp01(ambientVolume, 0.7) }; defaults.set(ambientVolume, forKey: "arcade.ambientVolume") } }
    @Published public var uiSounds: Bool { didSet { defaults.set(uiSounds, forKey: "arcade.uiSounds") } }
    @Published public var muted: Bool { didSet { defaults.set(muted, forKey: "arcade.muted") } }
    // Display
    @Published public var crtFilter: Bool { didSet { defaults.set(crtFilter, forKey: "arcade.crt") } }
    @Published public var scanlineStrength: Double { didSet { if scanlineStrength != ArcadeSettings.clamp01(scanlineStrength, 0.55) { scanlineStrength = ArcadeSettings.clamp01(scanlineStrength, 0.55) }; defaults.set(scanlineStrength, forKey: "arcade.scanlines") } }
    @Published public var screenGlow: Bool { didSet { defaults.set(screenGlow, forKey: "arcade.glow") } }
    @Published public var bezel: Bool { didSet { defaults.set(bezel, forKey: "arcade.bezel") } }
    @Published public var integerScaling: Bool { didSet { defaults.set(integerScaling, forKey: "arcade.integerScaling") } }
    @Published public var startFullscreen: Bool { didSet { defaults.set(startFullscreen, forKey: "arcade.fullscreen") } }
    @Published public var showFPS: Bool { didSet { defaults.set(showFPS, forKey: "arcade.showFPS") } }
    // Cabinet
    @Published public var freePlay: Bool { didSet { defaults.set(freePlay, forKey: "arcade.freePlay") } }
    // Accessibility
    @Published public var reducedFlashing: Bool { didSet { defaults.set(reducedFlashing, forKey: "arcade.reducedFlashing") } }
    @Published public var colorBlindMode: Bool { didSet { defaults.set(colorBlindMode, forKey: "arcade.colorBlind") } }
    // Controls
    @Published public var bindings: KeyBindings { didSet { bindings.save(to: defaults) } }

    public static func clamp01(_ v: Double, _ fallback: Double = 0.7) -> Double {
        if v.isNaN { return fallback }
        return max(0, min(1, v))
    }

    /// `systemReduceMotion` / `systemDifferentiateWithoutColor` seed the accessibility
    /// options on first launch (macOS accessibility settings), until the user changes them.
    public init(defaults: UserDefaults = .standard, systemReduceMotion: Bool = false, systemDifferentiateWithoutColor: Bool = false) {
        self.defaults = defaults
        func d(_ k: String, _ v: Double) -> Double { ArcadeSettings.clamp01(defaults.object(forKey: k) as? Double ?? v, v) }
        func b(_ k: String, _ v: Bool) -> Bool { defaults.object(forKey: k) as? Bool ?? v }
        volume = d("arcade.volume", 0.7)
        musicVolume = d("arcade.musicVolume", 0.9)
        effectsVolume = d("arcade.effectsVolume", 1.0)
        ambientVolume = d("arcade.ambientVolume", 0.7)
        uiSounds = b("arcade.uiSounds", true)
        muted = b("arcade.muted", false)
        crtFilter = b("arcade.crt", true)
        scanlineStrength = d("arcade.scanlines", 0.55)
        screenGlow = b("arcade.glow", true)
        bezel = b("arcade.bezel", true)
        integerScaling = b("arcade.integerScaling", true)
        startFullscreen = b("arcade.fullscreen", false)
        showFPS = b("arcade.showFPS", false)
        freePlay = b("arcade.freePlay", false)
        reducedFlashing = b("arcade.reducedFlashing", systemReduceMotion)
        colorBlindMode = b("arcade.colorBlind", systemDifferentiateWithoutColor)
        bindings = KeyBindings.load(from: defaults)
    }

    /// Accessibility options handed to games.
    public var gameOptions: GameOptions { GameOptions(reducedFlashing: reducedFlashing, colorBlind: colorBlindMode) }

    /// Mixer bus gains handed to the synth.
    public var busGains: BusGains { BusGains(music: musicVolume, effects: effectsVolume, ambient: ambientVolume) }

    public func resetDisplay() {
        crtFilter = true; scanlineStrength = 0.55; screenGlow = true; bezel = true; integerScaling = true
        startFullscreen = false; showFPS = false
    }

    public func resetSound() {
        volume = 0.7; musicVolume = 0.9; effectsVolume = 1.0; ambientVolume = 0.7; muted = false; uiSounds = true
    }
}

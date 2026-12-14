import Foundation

/// Static description of a game module shown in the game-select menu.
public struct GameInfo: Sendable {
    public let id: String            // stable key, used for high scores
    public let title: String
    public let subtitle: String
    public let year: String
    public let screenWidth: Int       // native canvas size
    public let screenHeight: Int
    public let controlsHelp: String

    public init(id: String, title: String, subtitle: String, year: String,
                screenWidth: Int, screenHeight: Int, controlsHelp: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.year = year
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
        self.controlsHelp = controlsHelp
    }
}

/// What the host lets a game know about the world.
public struct GameContext {
    /// Best score in the persistent table at launch (the game tracks a live high score from it).
    public var highScore: Int
    public var seed: UInt64

    public init(highScore: Int = 0, seed: UInt64 = 0x5EED) {
        self.highScore = highScore
        self.seed = seed
    }
}

public enum GameMode: Equatable, Sendable {
    case attract     // title screens / demo: Start begins a game
    case playing     // a credit is in progress
    case gameOver    // the game has ended; the host may run high-score entry
}

/// Accessibility options a game should honour.
public struct GameOptions: Equatable, Sendable {
    /// Replace strobing/flashing effects with steady or slow changes.
    public var reducedFlashing: Bool
    /// Use a palette distinguishable with common colour-vision deficiencies, plus shape cues.
    public var colorBlind: Bool
    public init(reducedFlashing: Bool = false, colorBlind: Bool = false) {
        self.reducedFlashing = reducedFlashing
        self.colorBlind = colorBlind
    }
}

/// Coin-op state shown by a game's attract screens.
public struct CabinetStatus: Equatable, Sendable {
    public var credits: Int
    public var freePlay: Bool
    public init(credits: Int = 0, freePlay: Bool = false) {
        self.credits = credits
        self.freePlay = freePlay
    }
    public var canStart: Bool { freePlay || credits > 0 }
}

public enum GameEvent: Equatable, Sendable {
    case gameOver(score: Int, level: Int)
}

/// The plug-in contract. Every game is a module behind this protocol.
/// The host calls `update` exactly 60 times per second (fixed timestep) and `render` once per display frame.
public protocol ArcadeGame: AnyObject {
    static var info: GameInfo { get }
    init(context: GameContext)

    /// Advance one fixed 1/60 s tick.
    func update(input: InputFrame)
    /// Draw the current state into a framebuffer of `info.screenWidth x info.screenHeight`.
    func render(into fb: Framebuffer)
    /// Sound registers for the current tick (the host forwards them to the synth).
    var sound: SoundRegisters { get }

    var mode: GameMode { get }
    /// Start a new credit (from attract or game-over).
    func startGame()
    /// Return to attract mode (used after high-score entry or when the host wants a reset).
    func enterAttract()
    /// Pause hooks; while paused the host stops calling update and silences audio.
    func setPaused(_ paused: Bool)
    /// Events produced since the last call.
    func drainEvents() -> [GameEvent]
    /// Live high score shown by the game (host updates it after entries change).
    var highScore: Int { get set }

    // Optional hooks (default implementations do nothing).
    /// Accessibility options changed.
    func setOptions(_ options: GameOptions)
    /// Credits / free play changed (attract screens show INSERT COIN or PRESS START).
    func setCabinet(_ status: CabinetStatus)
    /// The persistent high-score table, for an attract-mode "hall of fame" page.
    func setHighScoreTable(_ entries: [HighScoreEntry])
}

public extension ArcadeGame {
    func setOptions(_ options: GameOptions) {}
    func setCabinet(_ status: CabinetStatus) {}
    func setHighScoreTable(_ entries: [HighScoreEntry]) {}
}

/// Registry of installed game modules; add a line here to plug in a new game.
public struct GameDescriptor {
    public let info: GameInfo
    public let make: (GameContext) -> ArcadeGame

    public init<G: ArcadeGame>(_ type: G.Type) {
        info = G.info
        make = { G(context: $0) }
    }
}

/// Deterministic xorshift PRNG (games reseed it at known points, as arcade boards did).
public struct XorShift: Sendable {
    public private(set) var state: UInt64
    public init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    public mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    public mutating func int(_ upperBound: Int) -> Int {
        precondition(upperBound > 0)
        return Int(next() % UInt64(upperBound))
    }
}

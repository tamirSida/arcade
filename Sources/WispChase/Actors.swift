import Foundation

/// Pixel-precise actor position in maze space (tile (0,0) top-left at pixel (0,0)).
public struct Mover: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var dir: Dir
    /// Fixed-point (1/256 px) sub-pixel accumulator for fractional speeds.
    public var acc: Int = 0

    public init(x: Int, y: Int, dir: Dir) {
        self.x = x
        self.y = y
        self.dir = dir
    }

    public var tile: TilePos { TilePos(floorDiv(x, Maze.tileSize), floorDiv(y, Maze.tileSize)) }
    /// Offset from the tile centre in -4...3.
    public var offX: Int { x - tile.x * Maze.tileSize - 4 }
    public var offY: Int { y - tile.y * Maze.tileSize - 4 }
    public var atCenter: Bool { offX == 0 && offY == 0 }

    /// 100% speed = 1.25 px/tick = 320/256.
    public static let fullSpeedUnits = 320

    /// Advance the accumulator for one tick and return how many whole pixels to move.
    public mutating func steps(forSpeed pct: Int) -> Int {
        acc += pct * Mover.fullSpeedUnits / 100
        let n = acc >> 8
        acc &= 0xFF
        return n
    }

    public mutating func wrap() {
        if x < Maze.wrapMin { x += Maze.wrapSpan }
        if x >= Maze.wrapMin + Maze.wrapSpan { x -= Maze.wrapSpan }
    }
}

public enum ChaserID: Int, CaseIterable, Sendable {
    /// Hunter: targets the player's tile directly; enrages late in the level.
    case ember = 0
    /// Ambusher: targets four tiles ahead of the player.
    case hex
    /// Flanker: targets the point mirroring the Hunter through the tile two ahead of the player.
    case volt
    /// Drifter: chases while far away, retreats to its corner when within eight tiles.
    case drift

    public var name: String {
        switch self {
        case .ember: return "EMBER"
        case .hex: return "HEX"
        case .volt: return "VOLT"
        case .drift: return "DRIFT"
        }
    }

    public var role: String {
        switch self {
        case .ember: return "HUNTER"
        case .hex: return "AMBUSHER"
        case .volt: return "FLANKER"
        case .drift: return "DRIFTER"
        }
    }

    /// Scatter corner targets (outside the maze, so they circle a corner block).
    public var scatterTarget: TilePos {
        switch self {
        case .ember: return TilePos(25, -3)
        case .hex: return TilePos(2, -3)
        case .volt: return TilePos(27, 31)
        case .drift: return TilePos(0, 31)
        }
    }
}

public enum ChaserState: Equatable, Sendable {
    case inHouse    // bobbing, waiting for release
    case leaving    // moving to the door and out
    case active     // roaming the maze (scatter/chase/frightened)
    case eyes       // eaten: returning to the house
    case entering   // eyes descending into the house
}

public enum GlobalMode: Equatable, Sendable { case scatter, chase }

public struct Chaser: Equatable, Sendable {
    public let id: ChaserID
    public var m: Mover
    public var state: ChaserState
    public var frightened = false
    public var reversePending = false
    public var dotCounter = 0
    public var target = TilePos(0, 0)
    /// Persistence tracking: closest squared distance reached toward the player while chasing,
    /// and how many decisions have passed without improving on it.
    public var bestChaseDist = Int.max
    public var stallDecisions = 0
    public var pathing = false
    public var campAnchor = TilePos(-99, -99)

    public init(id: ChaserID, m: Mover, state: ChaserState) {
        self.id = id
        self.m = m
        self.state = state
    }
}

/// House geometry in pixels.
public enum House {
    public static let doorX = 112          // between tiles 13 and 14
    public static let exitY = 11 * 8 + 4    // 92: corridor above the door
    public static let centerY = 14 * 8 + 4  // 116
    public static let bobTop = centerY - 4
    public static let bobBottom = centerY + 4
    public static func slotX(_ id: ChaserID) -> Int {
        switch id {
        case .ember, .hex: return 112
        case .volt: return 96
        case .drift: return 128
        }
    }
    public static let eyesTarget = TilePos(13, 11)
}

/// Mode timer that walks the scatter/chase table.
public struct ModeTimer: Equatable, Sendable {
    public private(set) var durations: [Int]
    public private(set) var index = 0
    public private(set) var elapsed = 0

    public init(durations: [Int]) { self.durations = durations }

    public var mode: GlobalMode { index % 2 == 0 ? .scatter : .chase }

    /// Advance one tick; returns true when the mode changed.
    public mutating func tick() -> Bool {
        guard index < durations.count else { return false }
        let d = durations[index]
        if d == LevelSpec.infinite { return false }
        elapsed += 1
        if elapsed >= d {
            index += 1
            elapsed = 0
            return true
        }
        return false
    }
}

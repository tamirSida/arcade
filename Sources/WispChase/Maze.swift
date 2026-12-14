import Foundation

/// Movement directions. `allCases` order (up, left, down, right) is also the tie-break order for chaser decisions.
public enum Dir: Int, CaseIterable, Sendable {
    case up = 0, left, down, right

    public var dx: Int { self == .left ? -1 : (self == .right ? 1 : 0) }
    public var dy: Int { self == .up ? -1 : (self == .down ? 1 : 0) }
    public var opposite: Dir {
        switch self {
        case .up: return .down
        case .down: return .up
        case .left: return .right
        case .right: return .left
        }
    }
    public var isHorizontal: Bool { self == .left || self == .right }
}

public struct TilePos: Hashable, Sendable, CustomStringConvertible {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
    public func moved(_ d: Dir, by n: Int = 1) -> TilePos { TilePos(x + d.dx * n, y + d.dy * n) }
    public func dist2(_ o: TilePos) -> Int { (x - o.x) * (x - o.x) + (y - o.y) * (y - o.y) }
    public var description: String { "(\(x),\(y))" }
}

@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int {
    a >= 0 ? a / b : -((-a + b - 1) / b)
}

/// The original 28x31 maze of Wisp Chase. Left half is defined; the right half mirrors it.
public struct Maze {
    public static let width = 28
    public static let height = 31
    public static let tileSize = 8
    public static let tunnelRow = 14
    /// Pixel x range wraps within [-8, 232): two off-screen tunnel tiles (-1 and 28).
    public static let wrapMin = -8
    public static let wrapSpan = 240

    public enum Tile: UInt8, Sendable {
        case wall, empty, dot, energizer, door, house, tunnel
    }

    // Legend: # wall, . dot, o energizer, ' ' empty corridor, - house door, = house interior, T tunnel.
    static let halfRows: [String] = [
        "##############", // 0
        "#o............", // 1
        "#.###.###.####", // 2
        "#.###.###.####", // 3
        "#.............", // 4
        "#.###.#.######", // 5
        "#.###.#.######", // 6
        "#.....#.......", // 7
        "#####.###.####", // 8
        "#####.###.####", // 9
        "#####.###.####", // 10
        "#####.###     ", // 11
        "#####.### ###-", // 12
        "#####.### #===", // 13
        "TTTTT.    #===", // 14
        "#####.### #===", // 15
        "#####.### ####", // 16
        "#####.###     ", // 17
        "#####.### ####", // 18
        "#.............", // 19
        "#.###.#.######", // 20
        "#.###.#.######", // 21
        "#o..#.#.......", // 22
        "###.#.#.###.##", // 23
        "#.....#...#...", // 24
        "#.###.###.####", // 25
        "#.###.###.####", // 26
        "#.............", // 27
        "#.##########.#", // 28
        "#.............", // 29
        "##############", // 30
    ]

    public static let layoutRows: [String] = halfRows.map { $0 + String($0.reversed()) }

    static let baseTiles: [Tile] = {
        var t: [Tile] = []
        t.reserveCapacity(width * height)
        for row in layoutRows {
            for ch in row {
                switch ch {
                case "#": t.append(.wall)
                case ".": t.append(.dot)
                case "o": t.append(.energizer)
                case "-": t.append(.door)
                case "=": t.append(.house)
                case "T": t.append(.tunnel)
                default: t.append(.empty)
                }
            }
        }
        return t
    }()

    public static let totalDots: Int = baseTiles.filter { $0 == .dot || $0 == .energizer }.count

    public private(set) var tiles: [Tile]
    public private(set) var dotsRemaining: Int

    public init() {
        tiles = Maze.baseTiles
        dotsRemaining = Maze.totalDots
    }

    public mutating func reset() {
        tiles = Maze.baseTiles
        dotsRemaining = Maze.totalDots
    }

    public var dotsEaten: Int { Maze.totalDots - dotsRemaining }

    public func tile(_ x: Int, _ y: Int) -> Tile {
        guard y >= 0, y < Maze.height else { return .wall }
        guard x >= 0, x < Maze.width else { return y == Maze.tunnelRow ? .tunnel : .wall }
        return tiles[y * Maze.width + x]
    }

    public func tile(_ p: TilePos) -> Tile { tile(p.x, p.y) }

    /// Can an actor occupy this tile during normal movement? (house and door are excluded.)
    public func isWalkable(_ p: TilePos) -> Bool {
        switch tile(p) {
        case .wall, .door, .house: return false
        default: return true
        }
    }

    public static func isTunnel(_ p: TilePos) -> Bool {
        p.y == tunnelRow && (p.x <= 4 || p.x >= 23)
    }

    /// Tiles where chasers in scatter/chase may not choose to turn upward. The mechanism is supported
    /// by the AI, but QA showed that in this maze any no-up tile on rows 11 or 22 seals a loop
    /// (around the house, or the lower-middle block) that greedy steering can't escape, so the set is
    /// empty here. A maze that wants the quirk must pass DecisionTests.testStaticPlayerAlwaysReachable.
    public static let noUpTiles: Set<TilePos> = []

    public static func isNoUpZone(_ p: TilePos) -> Bool { noUpTiles.contains(p) }

    /// Remove a dot/energizer if present and return what was eaten.
    public mutating func eat(_ p: TilePos) -> Tile? {
        guard p.x >= 0, p.x < Maze.width, p.y >= 0, p.y < Maze.height else { return nil }
        let i = p.y * Maze.width + p.x
        let t = tiles[i]
        guard t == .dot || t == .energizer else { return nil }
        tiles[i] = .empty
        dotsRemaining -= 1
        return t
    }

    public static var energizerTiles: [TilePos] {
        var r: [TilePos] = []
        for y in 0..<height { for x in 0..<width where baseTiles[y * width + x] == .energizer { r.append(TilePos(x, y)) } }
        return r
    }
}

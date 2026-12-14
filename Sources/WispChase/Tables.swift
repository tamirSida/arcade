import Foundation

/// Bonus items (original designs) shown below the house twice per level.
public enum BonusItem: Int, CaseIterable, Sendable {
    case chip, battery, gear, crystal, rocket, star, crown, trophy

    public var points: Int {
        switch self {
        case .chip: return 100
        case .battery: return 300
        case .gear: return 500
        case .crystal: return 700
        case .rocket: return 1000
        case .star: return 2000
        case .crown: return 3000
        case .trophy: return 5000
        }
    }
}

/// Everything that changes with the level number. All values are Wisp Chase's own tuning.
public struct LevelSpec: Equatable, Sendable {
    // Speeds as a percentage of the 100% reference speed (1.25 px per tick).
    public var playerSpeed: Int
    public var playerFrightSpeed: Int
    public var chaserSpeed: Int
    public var chaserTunnelSpeed: Int
    public var chaserFrightSpeed: Int
    public var enrage1Speed: Int
    public var enrage2Speed: Int
    /// Hunter enrages when dots remaining <= these.
    public var enrage1Dots: Int
    public var enrage2Dots: Int
    /// Frightened duration in ticks and number of end-of-fright flashes.
    public var frightTicks: Int
    public var frightFlashes: Int
    /// Alternating scatter/chase durations in ticks, starting with scatter; the last is infinite.
    public var modeDurations: [Int]
    /// Personal dot limits for Ambusher, Flanker, Drifter before leaving the house.
    public var dotLimits: [Int]
    /// Ticks without a dot before the next chaser is forced out.
    public var idleReleaseTicks: Int
    public var bonus: BonusItem

    public static let infinite = Int.max

    public static func forLevel(_ level: Int) -> LevelSpec {
        let L = max(1, level)
        let s = 60 // ticks per second

        let speeds: (Int, Int, Int, Int, Int, Int, Int)
        switch L {
        case 1: speeds = (80, 90, 75, 40, 50, 80, 85)
        case 2...4: speeds = (90, 95, 85, 45, 55, 90, 95)
        case 5...20: speeds = (100, 100, 95, 50, 60, 100, 105)
        default: speeds = (90, 90, 95, 50, 60, 100, 105)
        }

        let enrage: (Int, Int)
        switch L {
        case 1: enrage = (20, 10)
        case 2: enrage = (30, 15)
        case 3...5: enrage = (40, 20)
        case 6...8: enrage = (50, 25)
        case 9...11: enrage = (60, 30)
        case 12...14: enrage = (80, 40)
        default: enrage = (100, 50)
        }

        let frightSeconds = [7, 6, 5, 4, 3, 5, 3, 2, 2, 4, 2, 1, 1, 3, 1, 1, 0, 1]
        let fs = L <= frightSeconds.count ? frightSeconds[L - 1] : 0
        let flashes = (fs <= 1) ? 3 : 5

        let modes: [Int]
        switch L {
        case 1: modes = [7 * s, 20 * s, 7 * s, 20 * s, 5 * s, 20 * s, 5 * s, infinite]
        case 2...4: modes = [6 * s, 22 * s, 6 * s, 22 * s, 4 * s, 600 * s, 1, infinite]
        default: modes = [5 * s, 24 * s, 5 * s, 24 * s, 3 * s, 900 * s, 1, infinite]
        }

        let limits: [Int]
        switch L {
        case 1: limits = [0, 30, 60]
        case 2: limits = [0, 0, 50]
        default: limits = [0, 0, 0]
        }

        let bonus = BonusItem(rawValue: min(BonusItem.allCases.count - 1, (L - 1) / 2 + (L >= 2 ? 1 : 0))) ?? .trophy

        return LevelSpec(
            playerSpeed: speeds.0, playerFrightSpeed: speeds.1,
            chaserSpeed: speeds.2, chaserTunnelSpeed: speeds.3, chaserFrightSpeed: speeds.4,
            enrage1Speed: speeds.5, enrage2Speed: speeds.6,
            enrage1Dots: enrage.0, enrage2Dots: enrage.1,
            frightTicks: fs * s, frightFlashes: flashes,
            modeDurations: modes, dotLimits: limits,
            idleReleaseTicks: L < 5 ? 4 * s : 3 * s,
            bonus: bonus
        )
    }
}

public enum Scoring {
    public static let dot = 10
    public static let energizer = 50
    public static let chaserChain = [200, 400, 800, 1600]
    public static let extraLifeAt = 10_000
    public static let startingLives = 3
    /// Dots eaten in a level at which the bonus item appears.
    public static let bonusTriggers = [70, 170]
    /// Levels after which an intermission plays, and which one.
    public static func intermission(afterLevel level: Int) -> Int? {
        switch level {
        case 2: return 1
        case 5: return 2
        case 9, 13, 17: return 3
        default: return nil
        }
    }
}

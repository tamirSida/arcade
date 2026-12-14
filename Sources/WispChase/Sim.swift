import Foundation
import ArcadeKit

public enum SimPhase: Equatable, Sendable {
    case ready(ticksLeft: Int, intro: Bool)
    case playing
    case chaserEaten(ticksLeft: Int, chaser: ChaserID, points: Int)
    case caughtFreeze(ticksLeft: Int)
    case dying(tick: Int)
    case levelClear(tick: Int)
    case intermission(tick: Int, number: Int)
    case gameOver(tick: Int)
}

public enum SimEvent: Equatable, Sendable {
    case introStart, readyStart
    case dot, energizer
    case frightStart, frightEnd
    case chaserEaten(points: Int)
    case bonusEaten(points: Int)
    case caught, deathAnimStart
    case extraLife
    case levelClear
    case intermissionStart(Int)
    case gameOver
}

/// The complete, deterministic game logic of Wisp Chase. No rendering, no audio.
public final class WispSim {
    public static let introTicks = 252
    public static let readyTicks = 120
    public static let caughtFreezeTicks = 60
    public static let deathTicks = 110
    public static let eatFreezeTicks = 60
    public static let levelClearTicks = 180
    public static let intermissionTicks = 400
    public static let bonusPos = (x: 112, y: 17 * 8 + 4)

    public private(set) var maze = Maze()
    public private(set) var level = 1
    public private(set) var spec = LevelSpec.forLevel(1)
    public private(set) var score = 0
    /// Lives including the one in play.
    public private(set) var lives = Scoring.startingLives
    public private(set) var phase: SimPhase = .gameOver(tick: 0)
    public var player = Mover(x: 112, y: 180, dir: .left)
    public private(set) var desired: Dir = .left
    public var chasers: [Chaser] = []
    public private(set) var modeTimer = ModeTimer(durations: LevelSpec.forLevel(1).modeDurations)
    public private(set) var frightTicks = 0
    public private(set) var chaserEatenCount = 0
    public private(set) var bonusTicks = 0
    public private(set) var bonusPopupTicks = 0
    public private(set) var bonusPopupValue = 0
    public private(set) var extraLifeAwarded = false
    public private(set) var useGlobalCounter = false
    public private(set) var globalCounter = 0
    public private(set) var idleTicks = 0
    public private(set) var enrageSuspended = false
    public private(set) var playerSkip = 0
    public private(set) var playerMovedLastTick = false
    public private(set) var playerAnim = 0
    public private(set) var levelItems: [BonusItem] = []
    public private(set) var tickCount = 0
    private var rng: XorShift
    private let seed: UInt64
    private var events: [SimEvent] = []

    public init(seed: UInt64 = 0xC0FFEE) {
        self.seed = seed
        rng = XorShift(seed: seed)
        resetActors(keepCounters: false)
    }

    // MARK: - Public control

    public func newGame() {
        score = 0
        lives = Scoring.startingLives
        level = 1
        extraLifeAwarded = false
        levelItems = [LevelSpec.forLevel(1).bonus]
        beginLevel()
        phase = .ready(ticksLeft: WispSim.introTicks, intro: true)
        events.append(.introStart)
    }

    /// Jump to a level (debug / tests).
    public func setLevel(_ n: Int) {
        level = min(max(1, n), 1_000_000)
        beginLevel()
        levelItems = [spec.bonus]
    }

    public func drainEvents() -> [SimEvent] {
        let e = events
        events.removeAll(keepingCapacity: true)
        return e
    }

    public var isFrightened: Bool { frightTicks > 0 }

    /// End-of-fright flashing: true on ticks where frightened chasers should be drawn white.
    public var frightFlashWhite: Bool {
        let window = min(spec.frightFlashes * 28, spec.frightTicks / 2)
        guard frightTicks > 0, frightTicks <= window else { return false }
        return (frightTicks / 14) % 2 == 0
    }

    /// True for the whole end-of-fright warning window (used for a steady, non-strobing cue).
    public var frightEnding: Bool {
        let window = min(spec.frightFlashes * 28, spec.frightTicks / 2)
        return frightTicks > 0 && frightTicks <= window
    }

    /// Cut the opening jingle short (Start pressed during PLAYER ONE): go straight to READY!.
    public func skipIntro() {
        if case let .ready(t, true) = phase, t > WispSim.readyTicks {
            phase = .ready(ticksLeft: WispSim.readyTicks, intro: false)
        }
    }

    /// Forget a buffered turn that never became possible (keyboard taps expire; held keys don't).
    public func cancelBufferedTurn() { desired = player.dir }

    public var enrageLevel: Int {
        if enrageSuspended { return 0 }
        if maze.dotsRemaining <= spec.enrage2Dots { return 2 }
        if maze.dotsRemaining <= spec.enrage1Dots { return 1 }
        return 0
    }

    public func chaser(_ id: ChaserID) -> Chaser { chasers[id.rawValue] }

    // MARK: - Tick

    public func tick(input: Dir?) {
        tickCount &+= 1
        if let d = input { desired = d }
        if bonusPopupTicks > 0 { bonusPopupTicks -= 1 }
        switch phase {
        case let .ready(t, intro):
            phase = t <= 1 ? .playing : .ready(ticksLeft: t - 1, intro: intro)
        case .playing:
            tickPlaying()
        case let .chaserEaten(t, id, pts):
            // Other eyes keep moving during the freeze.
            for i in chasers.indices where chasers[i].state == .eyes || chasers[i].state == .entering {
                if chasers[i].id != id { moveChaser(i) }
            }
            phase = t <= 1 ? .playing : .chaserEaten(ticksLeft: t - 1, chaser: id, points: pts)
        case let .caughtFreeze(t):
            if t <= 1 {
                phase = .dying(tick: 0)
                events.append(.deathAnimStart)
            } else {
                phase = .caughtFreeze(ticksLeft: t - 1)
            }
        case let .dying(tk):
            if tk + 1 >= WispSim.deathTicks { loseLife() } else { phase = .dying(tick: tk + 1) }
        case let .levelClear(tk):
            if tk + 1 >= WispSim.levelClearTicks { advanceLevel() } else { phase = .levelClear(tick: tk + 1) }
        case let .intermission(tk, n):
            if tk + 1 >= WispSim.intermissionTicks { startReady() } else { phase = .intermission(tick: tk + 1, number: n) }
        case let .gameOver(tk):
            phase = .gameOver(tick: tk + 1)
        }
    }

    private func tickPlaying() {
        if frightTicks > 0 {
            frightTicks -= 1
            if frightTicks == 0 { endFright() }
        } else if modeTimer.tick() {
            let enraged = enrageLevel > 0
            for i in chasers.indices where chasers[i].state == .active {
                // An enraged Hunter ignores scatter/chase, so a mode flip must not U-turn it.
                if enraged && chasers[i].id == .ember { continue }
                chasers[i].reversePending = true
            }
        }

        updateRelease()

        movePlayer()
        if maze.dotsRemaining == 0 {
            phase = .levelClear(tick: 0)
            frightTicks = 0
            for j in chasers.indices { chasers[j].frightened = false }
            bonusTicks = 0
            events.append(.levelClear)
            return
        }
        if checkCollisions() { return }

        for i in chasers.indices { moveChaser(i) }
        if checkCollisions() { return }

        if bonusTicks > 0 {
            bonusTicks -= 1
            if abs(player.x - WispSim.bonusPos.x) <= 3 && abs(player.y - WispSim.bonusPos.y) <= 3 {
                let pts = spec.bonus.points
                addScore(pts)
                bonusTicks = 0
                bonusPopupTicks = 120
                bonusPopupValue = pts
                events.append(.bonusEaten(points: pts))
            }
        }
    }

    // MARK: - Player

    private func movePlayer() {
        playerMovedLastTick = false
        if playerSkip > 0 {
            playerSkip -= 1
            return
        }
        let pct = frightTicks > 0 ? spec.playerFrightSpeed : spec.playerSpeed
        // The spawn point straddles two tiles; make sure the tile we're on is eaten.
        if eatAtPlayer() { return }
        let n = player.steps(forSpeed: pct)
        for _ in 0..<n {
            if stepPlayer() {
                playerMovedLastTick = true
                playerAnim &+= 1
            }
            // The eat pause applies from the next tick (playerSkip); finish this tick's pixels.
            _ = eatAtPlayer()
        }
    }

    /// Move one pixel. Returns true if the player moved.
    func stepPlayer() -> Bool {
        let t = player.tile
        if desired != player.dir {
            if desired == player.dir.opposite {
                player.dir = desired
            } else if maze.isWalkable(t.moved(desired)) {
                // Perpendicular turn; cornering will pull the player onto the new lane.
                player.dir = desired
            }
        }
        let d = player.dir
        let along = d.isHorizontal ? player.offX * d.dx : player.offY * d.dy
        let blocked = along >= 0 && !maze.isWalkable(t.moved(d))
        var moved = false
        if !blocked {
            player.x += d.dx
            player.y += d.dy
            moved = true
        }
        // Cornering: slide toward the lane centre on the other axis.
        if d.isHorizontal {
            if player.offY != 0 { player.y -= player.offY > 0 ? 1 : -1; moved = true }
        } else {
            if player.offX != 0 { player.x -= player.offX > 0 ? 1 : -1; moved = true }
        }
        player.wrap()
        return moved
    }

    private func eatAtPlayer() -> Bool {
        guard let eaten = maze.eat(player.tile) else { return false }
        idleTicks = 0
        if eaten == .energizer {
            addScore(Scoring.energizer)
            playerSkip = 3
            events.append(.energizer)
            startFright()
        } else {
            addScore(Scoring.dot)
            playerSkip = 1
            events.append(.dot)
        }
        countDotForRelease()
        if Scoring.bonusTriggers.contains(maze.dotsEaten) {
            bonusTicks = 540 + rng.int(60)
        }
        return true
    }

    private func addScore(_ pts: Int) {
        score = score &+ pts < score ? Int.max : score + pts
        if !extraLifeAwarded && score >= Scoring.extraLifeAt {
            extraLifeAwarded = true
            lives += 1
            events.append(.extraLife)
        }
    }

    // MARK: - Fright

    private func startFright() {
        chaserEatenCount = 0
        for i in chasers.indices where chasers[i].state == .active {
            chasers[i].reversePending = true
        }
        guard spec.frightTicks > 0 else { return }
        frightTicks = spec.frightTicks
        for i in chasers.indices {
            switch chasers[i].state {
            case .active, .inHouse, .leaving: chasers[i].frightened = true
            default: break
            }
        }
        events.append(.frightStart)
    }

    private func endFright() {
        for i in chasers.indices { chasers[i].frightened = false }
        events.append(.frightEnd)
    }

    // MARK: - House release

    private static let releaseOrder: [ChaserID] = [.hex, .volt, .drift]

    private var preferredInHouse: ChaserID? {
        WispSim.releaseOrder.first { chasers[$0.rawValue].state == .inHouse }
    }

    private func release(_ id: ChaserID) {
        if chasers[id.rawValue].state == .inHouse { chasers[id.rawValue].state = .leaving }
    }

    private func countDotForRelease() {
        if useGlobalCounter {
            globalCounter += 1
            switch globalCounter {
            case 8: release(.hex)
            case 18: release(.volt)
            case 30:
                release(.drift)
                useGlobalCounter = false
            default: break
            }
        } else if let p = preferredInHouse {
            chasers[p.rawValue].dotCounter += 1
        }
    }

    private func updateRelease() {
        let driftState = chasers[ChaserID.drift.rawValue].state
        if enrageSuspended && driftState != .inHouse && driftState != .leaving { enrageSuspended = false }
        idleTicks += 1
        guard let p = preferredInHouse else {
            useGlobalCounter = false
            return
        }
        if !useGlobalCounter && chasers[p.rawValue].dotCounter >= spec.dotLimits[p.rawValue - 1] {
            release(p)
            return
        }
        if idleTicks >= spec.idleReleaseTicks {
            release(p)
            idleTicks = 0
        }
    }

    // MARK: - Chasers

    func chaserSpeed(_ c: Chaser) -> Int {
        switch c.state {
        case .eyes: return 200
        case .entering: return 150
        case .inHouse, .leaving: return 50
        case .active:
            if Maze.isTunnel(c.m.tile) { return spec.chaserTunnelSpeed }
            if c.frightened { return spec.chaserFrightSpeed }
            if c.id == .ember {
                switch enrageLevel {
                case 2: return spec.enrage2Speed
                case 1: return spec.enrage1Speed
                default: break
                }
            }
            return spec.chaserSpeed
        }
    }

    /// The tile a chaser is currently steering toward.
    public func targetTile(for c: Chaser) -> TilePos {
        if c.state == .eyes { return House.eyesTarget }
        let p = player.tile
        let pd = player.dir
        let enraged = c.id == .ember && enrageLevel > 0
        if modeTimer.mode == .scatter && !enraged { return c.id.scatterTarget }
        switch c.id {
        case .ember:
            return p
        case .hex:
            return p.moved(pd, by: 4)
        case .volt:
            let pivot = p.moved(pd, by: 2)
            // Flanking needs a Hunter on the board; otherwise aim at the pivot itself.
            let ember = chasers[ChaserID.ember.rawValue]
            guard ember.state == .active else { return pivot }
            let e = ember.m.tile
            return TilePos(2 * pivot.x - e.x, 2 * pivot.y - e.y)
        case .drift:
            return p.dist2(c.m.tile) > 64 ? p : c.id.scatterTarget
        }
    }

    /// Pick the exit direction at a tile centre.
    func chooseDirection(_ c: inout Chaser) -> Dir {
        let t = c.m.tile
        var options: [Dir] = []
        options.reserveCapacity(4)
        for d in Dir.allCases where d != c.m.dir.opposite {
            if !maze.isWalkable(t.moved(d)) { continue }
            if d == .up && c.state == .active && !c.frightened && Maze.isNoUpZone(t) { continue }
            options.append(d)
        }
        if options.isEmpty { return c.m.dir.opposite }
        if c.state == .active && c.frightened {
            return options[rng.int(options.count)]
        }
        let target = targetTile(for: c)
        c.target = target
        // Persistence rule (Wisp Chase original): greedy straight-line steering can orbit a block
        // next to a parked player forever. While chasing, if a wisp goes `stallLimit` decisions without
        // getting any closer to the player, it takes one true shortest-path step toward the player.
        if c.state == .active && (modeTimer.mode == .chase || (c.id == .ember && enrageLevel > 0)) {
            let p = player.tile
            // Tracking restarts whenever the player leaves the spot it was camping around.
            if p.dist2(c.campAnchor) > 9 {
                c.campAnchor = p
                c.bestChaseDist = Int.max
                c.stallDecisions = 0
                c.pathing = false
            }
            let d = t.dist2(p)
            if d < c.bestChaseDist {
                c.bestChaseDist = d
                c.stallDecisions = 0
                c.pathing = false
            } else {
                c.stallDecisions += 1
                if c.stallDecisions >= WispSim.stallLimit { c.pathing = true }
            }
            // Once stalled, keep taking shortest-path steps until it beats its best distance.
            if c.pathing, let step = shortestStep(from: t, to: p, options: options) {
                return step
            }
        } else {
            c.bestChaseDist = Int.max
            c.stallDecisions = 0
            c.pathing = false
        }
        var best = options[0]
        var bestD = t.moved(best).dist2(target)
        for d in options.dropFirst() {
            let dd = t.moved(d).dist2(target)
            if dd < bestD { best = d; bestD = dd }
        }
        return best
    }

    static let stallLimit = 20

    /// BFS distance field from `goal`; returns the option whose neighbour is closest by maze distance.
    func shortestStep(from t: TilePos, to goal: TilePos, options: [Dir]) -> Dir? {
        guard goal.x >= 0, goal.x < Maze.width, maze.isWalkable(goal) else { return nil }
        let w = Maze.width, h = Maze.height
        var dist = [Int](repeating: -1, count: w * h)
        var queue = [goal]
        dist[goal.y * w + goal.x] = 0
        var head = 0
        while head < queue.count {
            let p = queue[head]; head += 1
            for d in Dir.allCases {
                var n = p.moved(d)
                if n.x < 0 { n.x = w - 1 } else if n.x >= w { n.x = 0 }
                guard n.y >= 0, n.y < h, maze.isWalkable(n), dist[n.y * w + n.x] < 0 else { continue }
                dist[n.y * w + n.x] = dist[p.y * w + p.x] + 1
                queue.append(n)
            }
        }
        var best: Dir? = nil
        var bestD = Int.max
        for d in options {
            var n = t.moved(d)
            if n.x < 0 { n.x = w - 1 } else if n.x >= w { n.x = 0 }
            guard n.y >= 0, n.y < h else { continue }
            let v = dist[n.y * w + n.x]
            if v >= 0 && v < bestD { bestD = v; best = d }
        }
        return best
    }

    private func moveChaser(_ i: Int) {
        var c = chasers[i]
        let n = c.m.steps(forSpeed: chaserSpeed(c))
        for _ in 0..<n { stepChaser(&c) }
        chasers[i] = c
    }

    func stepChaser(_ c: inout Chaser) {
        switch c.state {
        case .inHouse:
            if c.m.dir == .up {
                c.m.y -= 1
                if c.m.y <= House.bobTop { c.m.dir = .down }
            } else {
                c.m.dir = .down
                c.m.y += 1
                if c.m.y >= House.bobBottom { c.m.dir = .up }
            }
        case .leaving:
            if c.m.x != House.doorX {
                if c.m.y != House.centerY {
                    c.m.y += c.m.y < House.centerY ? 1 : -1
                } else {
                    c.m.dir = c.m.x < House.doorX ? .right : .left
                    c.m.x += c.m.dir.dx
                }
            } else if c.m.y > House.exitY {
                c.m.dir = .up
                c.m.y -= 1
            } else {
                c.state = .active
                c.m.dir = .left
                c.reversePending = false
            }
        case .entering:
            let slot = House.slotX(c.id)
            if c.m.y < House.centerY {
                c.m.dir = .down
                c.m.y += 1
            } else if c.m.x != slot {
                c.m.dir = c.m.x < slot ? .right : .left
                c.m.x += c.m.dir.dx
            } else {
                c.frightened = false
                c.state = .leaving
            }
        case .active, .eyes:
            if c.m.atCenter {
                if c.state == .active && c.reversePending {
                    c.m.dir = c.m.dir.opposite
                    c.reversePending = false
                } else {
                    c.m.dir = chooseDirection(&c)
                }
            }
            c.m.x += c.m.dir.dx
            c.m.y += c.m.dir.dy
            c.m.wrap()
            if c.state == .eyes && c.m.y == House.exitY && c.m.x == House.doorX {
                c.state = .entering
            }
        }
    }

    private func checkCollisions() -> Bool {
        let pt = player.tile
        for i in chasers.indices where chasers[i].state == .active && chasers[i].m.tile == pt {
            if chasers[i].frightened {
                let pts = Scoring.chaserChain[min(chaserEatenCount, Scoring.chaserChain.count - 1)]
                chaserEatenCount += 1
                addScore(pts)
                chasers[i].state = .eyes
                chasers[i].frightened = false
                chasers[i].reversePending = false
                // Eaten right on the door pixel: go straight in rather than lapping the maze.
                if chasers[i].m.x == House.doorX && chasers[i].m.y == House.exitY { chasers[i].state = .entering }
                phase = .chaserEaten(ticksLeft: WispSim.eatFreezeTicks, chaser: chasers[i].id, points: pts)
                events.append(.chaserEaten(points: pts))
                return true
            } else {
                phase = .caughtFreeze(ticksLeft: WispSim.caughtFreezeTicks)
                frightTicks = 0
                for j in chasers.indices { chasers[j].frightened = false }
                events.append(.caught)
                return true
            }
        }
        return false
    }

    // MARK: - Lifecycle

    private func resetActors(keepCounters: Bool) {
        let old = chasers
        player = Mover(x: 112, y: 22 * 8 + 4, dir: .left)
        desired = .left
        playerSkip = 0
        chasers = [
            Chaser(id: .ember, m: Mover(x: House.doorX, y: House.exitY, dir: .left), state: .active),
            Chaser(id: .hex, m: Mover(x: House.slotX(.hex), y: House.centerY, dir: .down), state: .inHouse),
            Chaser(id: .volt, m: Mover(x: House.slotX(.volt), y: House.centerY, dir: .up), state: .inHouse),
            Chaser(id: .drift, m: Mover(x: House.slotX(.drift), y: House.centerY, dir: .up), state: .inHouse),
        ]
        if keepCounters && old.count == chasers.count {
            for i in chasers.indices { chasers[i].dotCounter = old[i].dotCounter }
        }
    }

    private func beginLevel() {
        spec = LevelSpec.forLevel(level)
        maze.reset()
        modeTimer = ModeTimer(durations: spec.modeDurations)
        frightTicks = 0
        chaserEatenCount = 0
        bonusTicks = 0
        bonusPopupTicks = 0
        useGlobalCounter = false
        globalCounter = 0
        idleTicks = 0
        enrageSuspended = false
        rng = XorShift(seed: seed &+ UInt64(level))
        resetActors(keepCounters: false)
    }

    private func startReady() {
        phase = .ready(ticksLeft: WispSim.readyTicks, intro: false)
        events.append(.readyStart)
    }

    private func loseLife() {
        lives -= 1
        if lives <= 0 {
            lives = 0
            phase = .gameOver(tick: 0)
            events.append(.gameOver)
            return
        }
        resetActors(keepCounters: true)
        modeTimer = ModeTimer(durations: spec.modeDurations)
        frightTicks = 0
        bonusTicks = 0
        useGlobalCounter = true
        globalCounter = 0
        idleTicks = 0
        enrageSuspended = true
        rng = XorShift(seed: seed &+ UInt64(level) &+ UInt64(lives) << 8)
        startReady()
    }

    private func advanceLevel() {
        let inter = Scoring.intermission(afterLevel: level)
        level = min(level + 1, 1_000_000)
        beginLevel()
        levelItems.append(spec.bonus)
        if levelItems.count > 7 { levelItems.removeFirst(levelItems.count - 7) }
        if let n = inter {
            phase = .intermission(tick: 0, number: n)
            events.append(.intermissionStart(n))
        } else {
            startReady()
        }
    }

    // MARK: - Test hooks

    /// Directly eat dots (test helper): removes all but `leave` dots.
    public func debugClearDots(leaving leave: Int) {
        var toEat = maze.dotsRemaining - leave
        for y in 0..<Maze.height {
            for x in 0..<Maze.width where toEat > 0 {
                let t = maze.tile(x, y)
                if t == .dot || t == .energizer {
                    _ = maze.eat(TilePos(x, y))
                    toEat -= 1
                }
            }
        }
    }

    public func debugSetPhase(_ p: SimPhase) { phase = p }
    public func debugSetScore(_ s: Int) { score = s }
    public func debugAddScore(_ s: Int) { addScore(s) }
    public func debugSetModeTimer(_ t: ModeTimer) { modeTimer = t }
    public func debugStartFright() { startFright() }
    public func debugSetDesired(_ d: Dir) { desired = d }
}

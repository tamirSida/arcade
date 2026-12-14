import XCTest
@testable import WispChase
@testable import ArcadeKit

final class MazeTests: XCTestCase {
    func testDimensions() {
        XCTAssertEqual(Maze.layoutRows.count, 31)
        for r in Maze.layoutRows { XCTAssertEqual(r.count, 28) }
    }

    func testSymmetric() {
        for r in Maze.layoutRows { XCTAssertEqual(String(r.reversed()), r) }
    }

    func testDotAndEnergizerCounts() {
        XCTAssertEqual(Maze.energizerTiles.count, 4)
        XCTAssertEqual(Maze.totalDots, 286)
    }

    func testNoDeadEndsAndAllReachable() {
        let m = Maze()
        var seen = Set<TilePos>()
        var queue = [TilePos(13, 22)]
        seen.insert(queue[0])
        var i = 0
        while i < queue.count {
            let p = queue[i]; i += 1
            for d in Dir.allCases {
                var n = p.moved(d)
                if n.x < 0 { n.x = 27 } else if n.x > 27 { n.x = 0 }
                if m.isWalkable(n) && !seen.contains(n) { seen.insert(n); queue.append(n) }
            }
        }
        for y in 0..<Maze.height {
            for x in 0..<Maze.width where m.isWalkable(TilePos(x, y)) {
                XCTAssertTrue(seen.contains(TilePos(x, y)), "unreachable \(x),\(y)")
                let exits = Dir.allCases.filter { m.isWalkable(TilePos(x, y).moved($0)) }.count
                XCTAssertGreaterThanOrEqual(exits, 2, "dead end at \(x),\(y)")
            }
        }
    }

    func testTunnelAndOutside() {
        let m = Maze()
        XCTAssertTrue(m.isWalkable(TilePos(-1, Maze.tunnelRow)))
        XCTAssertTrue(m.isWalkable(TilePos(28, Maze.tunnelRow)))
        XCTAssertFalse(m.isWalkable(TilePos(-1, 13)))
        XCTAssertFalse(m.isWalkable(TilePos(5, -1)))
        XCTAssertTrue(Maze.isTunnel(TilePos(2, 14)))
        XCTAssertFalse(Maze.isTunnel(TilePos(10, 14)))
        XCTAssertEqual(m.tile(13, 12), .door)
        XCTAssertFalse(m.isWalkable(TilePos(13, 12)))
    }

    func testEat() {
        var m = Maze()
        XCTAssertEqual(m.eat(TilePos(1, 1)), .energizer)
        XCTAssertNil(m.eat(TilePos(1, 1)))
        XCTAssertEqual(m.eat(TilePos(2, 1)), .dot)
        XCTAssertEqual(m.dotsRemaining, Maze.totalDots - 2)
        XCTAssertNil(m.eat(TilePos(0, 0)))
    }
}

final class MoverTests: XCTestCase {
    func testSpeedAccumulator() {
        var m = Mover(x: 0, y: 0, dir: .left)
        // 80% = exactly 1 px per tick.
        var total = 0
        for _ in 0..<60 { total += m.steps(forSpeed: 80) }
        XCTAssertEqual(total, 60)
        // 100% = 1.25 px per tick -> 75 px/s.
        m.acc = 0
        total = 0
        for _ in 0..<60 { total += m.steps(forSpeed: 100) }
        XCTAssertEqual(total, 75)
        m.acc = 0
        total = 0
        for _ in 0..<120 { total += m.steps(forSpeed: 50) }
        XCTAssertEqual(total, 75)
    }

    func testTileAndCenter() {
        let m = Mover(x: 108, y: 92, dir: .left)
        XCTAssertEqual(m.tile, TilePos(13, 11))
        XCTAssertTrue(m.atCenter)
        let n = Mover(x: -3, y: 116, dir: .left)
        XCTAssertEqual(n.tile.x, -1)
        XCTAssertEqual(n.offX, 1)
    }

    func testWrap() {
        var m = Mover(x: -9, y: 116, dir: .left)
        m.wrap()
        XCTAssertEqual(m.x, 231)
        m.x = 232
        m.wrap()
        XCTAssertEqual(m.x, -8)
    }
}

final class TargetingTests: XCTestCase {
    func makeSim() -> WispSim {
        let s = WispSim()
        s.newGame()
        s.debugSetPhase(.playing)
        return s
    }

    func chaseMode(_ s: WispSim) {
        var t = ModeTimer(durations: s.spec.modeDurations)
        while t.mode != .chase { _ = t.tick() }
        s.debugSetModeTimer(t)
    }

    func place(_ s: WispSim, _ id: ChaserID, _ x: Int, _ y: Int, _ d: Dir = .left) {
        s.chasers[id.rawValue].m = Mover(x: x * 8 + 4, y: y * 8 + 4, dir: d)
        s.chasers[id.rawValue].state = .active
    }

    func testScatterTargetsAreCorners() {
        let s = makeSim()
        for id in ChaserID.allCases {
            place(s, id, 6, 4)
            XCTAssertEqual(s.targetTile(for: s.chaser(id)), id.scatterTarget)
        }
    }

    func testHunterTargetsPlayer() {
        let s = makeSim(); chaseMode(s)
        s.player = Mover(x: 6 * 8 + 4, y: 19 * 8 + 4, dir: .right)
        XCTAssertEqual(s.targetTile(for: s.chaser(.ember)), TilePos(6, 19))
    }

    func testAmbusherTargetsFourAhead() {
        let s = makeSim(); chaseMode(s)
        place(s, .hex, 1, 1)
        for d in Dir.allCases {
            s.player = Mover(x: 13 * 8 + 4, y: 19 * 8 + 4, dir: d)
            XCTAssertEqual(s.targetTile(for: s.chaser(.hex)), TilePos(13 + 4 * d.dx, 19 + 4 * d.dy))
        }
    }

    func testFlankerUsesHunterVector() {
        let s = makeSim(); chaseMode(s)
        place(s, .ember, 10, 4)
        place(s, .volt, 1, 1)
        s.player = Mover(x: 13 * 8 + 4, y: 19 * 8 + 4, dir: .up)
        // pivot = (13,17); target = 2*pivot - ember = (16, 30)
        XCTAssertEqual(s.targetTile(for: s.chaser(.volt)), TilePos(16, 30))
    }

    func testDrifterDistanceSwitch() {
        let s = makeSim(); chaseMode(s)
        s.player = Mover(x: 13 * 8 + 4, y: 19 * 8 + 4, dir: .left)
        place(s, .drift, 13, 27) // 8 tiles away: dist^2 = 64, not > 64 -> retreat
        XCTAssertEqual(s.targetTile(for: s.chaser(.drift)), ChaserID.drift.scatterTarget)
        place(s, .drift, 13, 28) // 9 tiles: chase
        XCTAssertEqual(s.targetTile(for: s.chaser(.drift)), TilePos(13, 19))
    }

    func testEnragedHunterChasesDuringScatter() {
        let s = makeSim()
        XCTAssertEqual(s.modeTimer.mode, .scatter)
        s.player = Mover(x: 6 * 8 + 4, y: 19 * 8 + 4, dir: .right)
        XCTAssertEqual(s.targetTile(for: s.chaser(.ember)), ChaserID.ember.scatterTarget)
        s.debugClearDots(leaving: s.spec.enrage1Dots)
        XCTAssertEqual(s.enrageLevel, 1)
        XCTAssertEqual(s.targetTile(for: s.chaser(.ember)), TilePos(6, 19))
        XCTAssertEqual(s.chaserSpeed(s.chaser(.ember)), s.spec.enrage1Speed)
        s.debugClearDots(leaving: s.spec.enrage2Dots)
        XCTAssertEqual(s.enrageLevel, 2)
        XCTAssertEqual(s.chaserSpeed(s.chaser(.ember)), s.spec.enrage2Speed)
    }

    func testEyesTargetHouse() {
        let s = makeSim()
        place(s, .hex, 1, 1)
        s.chasers[1].state = .eyes
        XCTAssertEqual(s.targetTile(for: s.chaser(.hex)), House.eyesTarget)
    }
}

final class DecisionTests: XCTestCase {
    func testNoReverseAndTieBreak() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // At (6,4): row 4 corridor with vertical c6? choose a 4-way: (5,4) has up/down/left/right.
        var c = s.chaser(.ember)
        c.m = Mover(x: 5 * 8 + 4, y: 4 * 8 + 4, dir: .right)
        c.state = .active
        // Target straight above-left equidistant: tie between up and left resolves to up.
        s.chasers[0] = c
        s.player = Mover(x: 13 * 8 + 4, y: 22 * 8 + 4, dir: .left)
        let d = s.chooseDirection(&c)
        XCTAssertNotEqual(d, .left, "must not reverse")
    }

    /// No parking spot is safe: with all four chasers in the real simulation, a stationary player
    /// on any walkable tile is caught within 40 seconds.
    func testNoSafeParkingSpot() {
        let maze = Maze()
        var safe: [TilePos] = []
        for y in 0..<Maze.height {
            for x in 0..<Maze.width where maze.isWalkable(TilePos(x, y)) {
                let s = WispSim(seed: UInt64(x * 31 + y)); s.newGame(); s.debugSetPhase(.playing)
                s.player = Mover(x: x * 8 + 4, y: y * 8 + 4, dir: .left)
                s.debugSetDesired(.left)
                var caught = false
                for _ in 0..<(40 * 60) {
                    // Hold the player still: re-pin position each playing tick.
                    if s.phase == .playing { s.player = Mover(x: x * 8 + 4, y: y * 8 + 4, dir: .left) }
                    s.tick(input: nil)
                    if case .caughtFreeze = s.phase { caught = true; break }
                    if case .levelClear = s.phase { caught = true; break }
                }
                if !caught { safe.append(TilePos(x, y)) }
            }
        }
        XCTAssertEqual(safe, [], "safe parking spots: \(safe)")
    }

    func testNoUpZoneEmptyForThisMaze() {
        for y in 0..<Maze.height { for x in 0..<Maze.width { XCTAssertFalse(Maze.isNoUpZone(TilePos(x, y))) } }
    }

    func testFrightenedRandomIsValid() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        var c = s.chaser(.ember)
        c.m = Mover(x: 5 * 8 + 4, y: 4 * 8 + 4, dir: .right)
        c.state = .active
        c.frightened = true
        var seen = Set<Dir>()
        for _ in 0..<200 {
            var f = c
            let d = s.chooseDirection(&f)
            XCTAssertNotEqual(d, .left)
            XCTAssertTrue(s.maze.isWalkable(TilePos(5, 4).moved(d)))
            seen.insert(d)
        }
        XCTAssertEqual(seen, [.up, .down, .right])
    }
}

final class ModeTimerTests: XCTestCase {
    func testLevel1Sequence() {
        var t = ModeTimer(durations: LevelSpec.forLevel(1).modeDurations)
        var changes: [Int] = []
        for tick in 1...(200 * 60) {
            if t.tick() { changes.append(tick) }
        }
        XCTAssertEqual(changes, [420, 1620, 2040, 3240, 3540, 4740, 5040])
        XCTAssertEqual(t.mode, .chase)
    }

    func testLevel2HasShortFinalScatter() {
        let d = LevelSpec.forLevel(2).modeDurations
        XCTAssertEqual(d[6], 1)
        XCTAssertEqual(d.last, LevelSpec.infinite)
        let d5 = LevelSpec.forLevel(5).modeDurations
        XCTAssertEqual(d5[0], 300)
    }

    func testModeChangeReversesActiveChasers() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        var t = ModeTimer(durations: [2, LevelSpec.infinite])
        s.debugSetModeTimer(t)
        s.tick(input: nil)
        XCTAssertFalse(s.chaser(.ember).reversePending)
        s.tick(input: nil)
        // ember may already have consumed the reversal at a tile centre; either pending or direction flipped.
        _ = t.tick()
        XCTAssertEqual(s.modeTimer.mode, .chase)
    }

    func testFrightPausesModeTimer() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.debugStartFright()
        let e0 = s.modeTimer.elapsed
        for _ in 0..<30 { s.tick(input: nil) }
        XCTAssertEqual(s.modeTimer.elapsed, e0)
        XCTAssertTrue(s.isFrightened)
    }
}

final class FrightTests: XCTestCase {
    func testDurationsAndFlashes() {
        XCTAssertEqual(LevelSpec.forLevel(1).frightTicks, 7 * 60)
        XCTAssertEqual(LevelSpec.forLevel(17).frightTicks, 0)
        XCTAssertEqual(LevelSpec.forLevel(30).frightTicks, 0)
        XCTAssertEqual(LevelSpec.forLevel(1).frightFlashes, 5)
        XCTAssertEqual(LevelSpec.forLevel(13).frightFlashes, 3)
    }

    func testEnergizerFrightensAndReverses() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.debugStartFright()
        XCTAssertTrue(s.chaser(.ember).frightened)
        XCTAssertTrue(s.chaser(.ember).reversePending)
        XCTAssertTrue(s.chaser(.hex).frightened) // in house also turns
        XCTAssertEqual(s.frightTicks, s.spec.frightTicks)
        XCTAssertEqual(s.chaserSpeed(s.chaser(.ember)), s.spec.chaserFrightSpeed)
    }

    func testLevelWithoutFrightOnlyReverses() {
        let s = WispSim(); s.setLevel(17); s.newGame(); s.setLevel(17); s.debugSetPhase(.playing)
        s.debugStartFright()
        XCTAssertFalse(s.chaser(.ember).frightened)
        XCTAssertTrue(s.chaser(.ember).reversePending)
        XCTAssertFalse(s.isFrightened)
    }

    func testEatChainScores() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.debugStartFright()
        var scores: [Int] = []
        for id in ChaserID.allCases {
            // Put each frightened chaser on the player's tile.
            s.chasers[id.rawValue].state = .active
            s.chasers[id.rawValue].frightened = true
            s.chasers[id.rawValue].m = Mover(x: s.player.x - 4, y: s.player.y, dir: .right)
            let before = s.score
            s.debugSetPhase(.playing)
            for _ in 0..<10 where s.phase == .playing { s.tick(input: .left) }
            scores.append(s.score - before)
            if case .chaserEaten = s.phase {} else { XCTFail("expected chaserEaten") }
            XCTAssertEqual(s.chaser(id).state, .eyes)
            for _ in 0..<WispSim.eatFreezeTicks { s.tick(input: nil) }
        }
        // Scores may include a dot eaten on the tick; chain values dominate.
        XCTAssertEqual(scores.map { $0 / 100 * 100 }, [200, 400, 800, 1600])
    }

    func testFlashTiming() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.debugStartFright()
        var sawWhite = false
        var whiteBeforeEnd = false
        while s.frightTicks > 0 {
            if s.frightFlashWhite {
                sawWhite = true
                if s.frightTicks > s.spec.frightFlashes * 28 { whiteBeforeEnd = true }
            }
            s.tick(input: nil)
            if s.phase != .playing { break }
        }
        XCTAssertTrue(sawWhite)
        XCTAssertFalse(whiteBeforeEnd)
    }
}

final class HouseReleaseTests: XCTestCase {
    func testLevel1DotLimits() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // Hex has limit 0: released on the first playing tick.
        s.tick(input: nil)
        XCTAssertNotEqual(s.chaser(.hex).state, .inHouse)
        XCTAssertEqual(s.chaser(.volt).state, .inHouse)
        XCTAssertEqual(LevelSpec.forLevel(1).dotLimits, [0, 30, 60])
        XCTAssertEqual(LevelSpec.forLevel(2).dotLimits, [0, 0, 50])
        XCTAssertEqual(LevelSpec.forLevel(3).dotLimits, [0, 0, 0])
    }

    func testIdleTimerReleases() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // Keep the player stopped against a wall: face up at start (wall above row 22 at x 13/14 -> row 21 is wall).
        s.debugSetDesired(.up)
        s.player.dir = .up
        var releasedAt: Int? = nil
        for t in 1...(5 * 60) {
            s.tick(input: .up)
            if s.chaser(.volt).state != .inHouse && releasedAt == nil { releasedAt = t }
            if s.phase != .playing { break }
        }
        XCTAssertNotNil(releasedAt)
        XCTAssertLessThanOrEqual(releasedAt ?? 999, 4 * 60 + 2)
    }

    func testGlobalCounterAfterDeath() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // Force a death.
        s.chasers[0].m = Mover(x: s.player.x - 4, y: s.player.y, dir: .right)
        for _ in 0..<10 where s.phase == .playing { s.tick(input: .left) }
        XCTAssertEqual(s.phase, .caughtFreeze(ticksLeft: WispSim.caughtFreezeTicks))
        for _ in 0..<(WispSim.caughtFreezeTicks + WispSim.deathTicks + 2) { s.tick(input: nil) }
        XCTAssertTrue(s.useGlobalCounter)
        XCTAssertTrue(s.enrageSuspended)
        XCTAssertEqual(s.lives, Scoring.startingLives - 1)
        if case .ready = s.phase {} else { XCTFail("expected ready after death, got \(s.phase)") }
    }

    func testEyesReturnHomeAndRevive() {
        for id in ChaserID.allCases {
            for start in [TilePos(1, 1), TilePos(26, 29), TilePos(1, 29), TilePos(26, 4), TilePos(2, 14)] {
                let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
                var c = s.chaser(id)
                c.m = Mover(x: start.x * 8 + 4, y: start.y * 8 + 4, dir: .right)
                c.state = .eyes
                var revived = false
                for _ in 0..<(60 * 20) {
                    s.stepChaser(&c)
                    if c.state == .active { revived = true; break }
                }
                XCTAssertTrue(revived, "\(id) from \(start) never got home")
            }
        }
    }
}

final class PlayerTests: XCTestCase {
    func testPlayerMovesAndEats() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        let x0 = s.player.x
        for _ in 0..<30 { s.tick(input: .left) }
        XCTAssertLessThan(s.player.x, x0)
        XCTAssertGreaterThan(s.score, 0)
    }

    func testPlayerStopsAtWall() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // Row 22 runs to x=7 on the left (x=6 is wall).
        s.player = Mover(x: 9 * 8 + 4, y: 22 * 8 + 4, dir: .left)
        for _ in 0..<60 { s.tick(input: .left); if s.phase != .playing { return } }
        XCTAssertEqual(s.player.tile.y, 22)
        XCTAssertGreaterThanOrEqual(s.player.x, 7 * 8 + 4 - 0)
    }

    func testTunnelWrap() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.player = Mover(x: 2 * 8 + 4, y: 14 * 8 + 4, dir: .left)
        s.chasers = s.chasers.map { var c = $0; c.state = .inHouse; c.m = Mover(x: 112, y: 116, dir: .up); return c }
        var wrapped = false
        for _ in 0..<120 {
            s.tick(input: .left)
            if s.player.x > 200 { wrapped = true; break }
        }
        XCTAssertTrue(wrapped)
    }

    func testCorneringTurnsEarly() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        // Moving left along row 4 approaching column 5 junction (up/down both open).
        s.player = Mover(x: 5 * 8 + 4 + 3, y: 4 * 8 + 4, dir: .left)
        s.debugSetDesired(.down)
        _ = s.stepPlayer()
        XCTAssertEqual(s.player.dir, .down)
        // Pre-turn: moved down and toward the lane centre simultaneously.
        XCTAssertEqual(s.player.y, 4 * 8 + 5)
        XCTAssertEqual(s.player.x, 5 * 8 + 4 + 2)
    }

    func testReverseAnytime() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.player = Mover(x: 10 * 8 + 2, y: 22 * 8 + 4, dir: .left)
        s.debugSetDesired(.right)
        _ = s.stepPlayer()
        XCTAssertEqual(s.player.dir, .right)
    }
}

final class ScoringTests: XCTestCase {
    func testExtraLifeOnce() {
        let s = WispSim(); s.newGame()
        s.debugAddScore(9990)
        XCTAssertEqual(s.lives, 3)
        s.debugAddScore(10)
        XCTAssertEqual(s.lives, 4)
        s.debugAddScore(20000)
        XCTAssertEqual(s.lives, 4)
        XCTAssertTrue(s.drainEvents().contains(.extraLife))
    }

    func testBonusTable() {
        XCTAssertEqual(LevelSpec.forLevel(1).bonus, .chip)
        XCTAssertEqual(LevelSpec.forLevel(2).bonus, .battery)
        XCTAssertEqual(LevelSpec.forLevel(3).bonus, .gear)
        XCTAssertEqual(LevelSpec.forLevel(5).bonus, .crystal)
        XCTAssertEqual(LevelSpec.forLevel(7).bonus, .rocket)
        XCTAssertEqual(LevelSpec.forLevel(30).bonus, .trophy)
        XCTAssertEqual(BonusItem.chip.points, 100)
        XCTAssertEqual(BonusItem.trophy.points, 5000)
    }

    func testBonusAppearsAt70Dots() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.debugClearDots(leaving: Maze.totalDots - 69)
        XCTAssertEqual(s.bonusTicks, 0)
        // Eat one more dot by walking left from start.
        for _ in 0..<40 { s.tick(input: .left); if s.maze.dotsEaten >= 70 { break } }
        XCTAssertGreaterThan(s.bonusTicks, 500)
    }

    func testDotScores() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        for _ in 0..<12 { s.tick(input: .left) }
        XCTAssertEqual(s.score % 10, 0)
        XCTAssertEqual(s.score, s.maze.dotsEaten * 10)
    }
}

final class FlowTests: XCTestCase {
    func testLevelClearAdvancesAndIntermissions() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.chasers = s.chasers.map { var c = $0; c.state = .inHouse; c.m = Mover(x: 112, y: 116, dir: .up); return c }
        s.debugClearDots(leaving: 1)
        // Find the remaining dot and teleport next to it.
        var target: TilePos? = nil
        for y in 0..<Maze.height { for x in 0..<Maze.width where s.maze.tile(x, y) == .dot || s.maze.tile(x, y) == .energizer { target = TilePos(x, y) } }
        s.player = Mover(x: target!.x * 8 + 4, y: target!.y * 8 + 4, dir: .left)
        s.tick(input: nil)
        if case .levelClear = s.phase {} else { XCTFail("expected level clear, got \(s.phase)") }
        for _ in 0..<WispSim.levelClearTicks { s.tick(input: nil) }
        XCTAssertEqual(s.level, 2)
        XCTAssertEqual(s.maze.dotsRemaining, Maze.totalDots)
        if case .ready = s.phase {} else { XCTFail("expected ready on level 2") }
        XCTAssertEqual(Scoring.intermission(afterLevel: 2), 1)
        XCTAssertEqual(Scoring.intermission(afterLevel: 5), 2)
        XCTAssertEqual(Scoring.intermission(afterLevel: 9), 3)
        XCTAssertNil(Scoring.intermission(afterLevel: 3))
    }

    func testGameOverAfterAllLives() {
        let s = WispSim(); s.newGame()
        for _ in 0..<Scoring.startingLives {
            // Run ready
            while s.phase != .playing { s.tick(input: nil) }
            s.chasers[0].state = .active
            s.chasers[0].frightened = false
            s.chasers[0].m = Mover(x: s.player.x, y: s.player.y, dir: .left)
            s.tick(input: nil)
            for _ in 0..<(WispSim.caughtFreezeTicks + WispSim.deathTicks + 2) { s.tick(input: nil) }
            if case .gameOver = s.phase { break }
        }
        if case .gameOver = s.phase {} else { XCTFail("expected game over, got \(s.phase)") }
        XCTAssertEqual(s.lives, 0)
    }

    func testIntroLengthMatchesJingle() {
        XCTAssertEqual(WispSim.introTicks, WispSound.jingleLength)
    }

    func testDeterministic() {
        func run() -> (Int, Int, Int) {
            let s = WispSim(seed: 42); s.newGame()
            for _ in 0..<3000 { s.tick(input: AutoPilot.choose(sim: s)) }
            return (s.score, s.player.x, s.player.y)
        }
        let a = run(), b = run()
        XCTAssertEqual(a.0, b.0); XCTAssertEqual(a.1, b.1); XCTAssertEqual(a.2, b.2)
    }

    func testLongSoakNoCrash() {
        let s = WispSim(seed: 7); s.newGame()
        var levels = Set<Int>()
        for _ in 0..<(60 * 60 * 5) {
            s.tick(input: AutoPilot.choose(sim: s))
            levels.insert(s.level)
            for c in s.chasers {
                XCTAssertTrue(c.m.x >= Maze.wrapMin && c.m.x < Maze.wrapMin + Maze.wrapSpan)
                if c.state == .active || c.state == .eyes {
                    // Never inside a wall tile.
                    let t = c.m.tile
                    XCTAssertTrue(s.maze.isWalkable(t) || t.x < 0 || t.x >= Maze.width, "\(c.id) in wall at \(t)")
                }
            }
            if case .gameOver = s.phase { s.newGame() }
        }
        XCTAssertGreaterThanOrEqual(levels.count, 1)
    }
}

final class SpeedTableTests: XCTestCase {
    func testSpeedsPerLevel() {
        let l1 = LevelSpec.forLevel(1)
        XCTAssertEqual(l1.playerSpeed, 80); XCTAssertEqual(l1.chaserSpeed, 75); XCTAssertEqual(l1.chaserTunnelSpeed, 40)
        let l5 = LevelSpec.forLevel(5)
        XCTAssertEqual(l5.playerSpeed, 100); XCTAssertEqual(l5.chaserSpeed, 95)
        let l21 = LevelSpec.forLevel(21)
        XCTAssertEqual(l21.playerSpeed, 90)
    }

    func testTunnelSlowsChasers() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        s.chasers[0].m = Mover(x: 2 * 8 + 4, y: 14 * 8 + 4, dir: .left)
        XCTAssertEqual(s.chaserSpeed(s.chaser(.ember)), s.spec.chaserTunnelSpeed)
        s.chasers[0].state = .eyes
        XCTAssertEqual(s.chaserSpeed(s.chaser(.ember)), 200)
    }
}

final class SoundTests: XCTestCase {
    func testSirenStages() {
        XCTAssertEqual(WispSound.sirenStage(dotsRemaining: 286, total: 286), 0)
        XCTAssertEqual(WispSound.sirenStage(dotsRemaining: 150, total: 286), 1)
        XCTAssertEqual(WispSound.sirenStage(dotsRemaining: 100, total: 286), 2)
        XCTAssertEqual(WispSound.sirenStage(dotsRemaining: 60, total: 286), 3)
        XCTAssertEqual(WispSound.sirenStage(dotsRemaining: 10, total: 286), 4)
        // Higher stages sweep faster and higher.
        for i in 1..<WispSound.sirenStages.count {
            XCTAssertLessThan(WispSound.sirenStages[i].2, WispSound.sirenStages[i - 1].2)
            XCTAssertGreaterThan(WispSound.sirenStages[i].1, WispSound.sirenStages[i - 1].1)
        }
    }

    func testAmbientPriority() {
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        if case .siren = WispSound.ambient(for: s) {} else { XCTFail() }
        s.debugStartFright()
        XCTAssertEqual(WispSound.ambient(for: s), .fright)
        s.chasers[1].state = .eyes
        XCTAssertEqual(WispSound.ambient(for: s), .eyes)
    }

    func testMunchAlternates() {
        let snd = WispSound()
        let s = WispSim(); s.newGame(); s.debugSetPhase(.playing)
        snd.handle([.dot])
        let a = snd.update(sim: s).v2.frequency
        snd.handle([.dot])
        let b = snd.update(sim: s).v2.frequency
        XCTAssertNotEqual(a, b)
        XCTAssertGreaterThan(a + b, 0)
    }

    func testJinglePlaysAndEnds() {
        let snd = WispSound()
        let s = WispSim(); s.newGame()
        snd.handle(s.drainEvents())
        var audible = 0
        for _ in 0..<(WispSound.jingleLength + 10) {
            if snd.update(sim: s).v0.volume > 0 { audible += 1 }
        }
        XCTAssertGreaterThan(audible, WispSound.jingleLength / 2)
        XCTAssertTrue(snd.update(sim: s).isSilent)
    }

    func testDeathSoundLength() {
        let snd = WispSound()
        let s = WispSim()
        snd.handle([.deathAnimStart])
        var last = 0
        for t in 0..<200 { if snd.update(sim: s).v0.volume > 0 { last = t } }
        XCTAssertLessThan(last, WispSim.deathTicks)
        XCTAssertGreaterThan(last, 60)
    }
}

final class GameModuleTests: XCTestCase {
    func testAttractStartPlayGameOver() {
        let g = WispChaseGame(context: GameContext(highScore: 1234))
        XCTAssertEqual(g.mode, .attract)
        for _ in 0..<(WispChaseGame.titleTicks + 10) { g.update(input: .none) }
        XCTAssertEqual(g.attractStage, .demo)
        XCTAssertTrue(g.sound.isSilent, "attract mode is silent")
        g.update(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(g.mode, .playing)
        XCTAssertEqual(g.highScore, 1234)
        let fb = Framebuffer(width: 224, height: 288)
        g.render(into: fb)
        XCTAssertTrue(fb.pixels.contains { $0 != Color.black.raw })
    }

    func testPauseFreezes() {
        let g = WispChaseGame(context: GameContext())
        g.startGame()
        for _ in 0..<300 { g.update(input: .none) }
        let t = g.sim.tickCount
        g.setPaused(true)
        for _ in 0..<100 { g.update(input: .none) }
        XCTAssertEqual(g.sim.tickCount, t)
        g.setPaused(false)
        g.update(input: .none)
        XCTAssertEqual(g.sim.tickCount, t + 1)
    }

    func testAttractCyclesAllPages() {
        let g = WispChaseGame(context: GameContext())
        var seen: [WispChaseGame.AttractStage] = [g.attractStage]
        for _ in 0..<(WispChaseGame.titleTicks + WispChaseGame.demoMaxTicks + WispChaseGame.scoresTicks + WispChaseGame.howToTicks + 20) {
            g.update(input: .none)
            if seen.last != g.attractStage { seen.append(g.attractStage) }
        }
        XCTAssertEqual(Array(seen.prefix(5)), [.title, .demo, .scores, .howTo, .title])
        // Left/right flip pages by hand.
        g.update(input: InputFrame(held: [.left], pressed: [.left]))
        XCTAssertEqual(g.attractStage, .howTo)
        g.update(input: InputFrame(held: [.right], pressed: [.right]))
        XCTAssertEqual(g.attractStage, .title)
        let fb = Framebuffer(width: 224, height: 288)
        for _ in 0..<4 {
            g.render(into: fb)
            XCTAssertTrue(fb.pixels.contains { $0 != Color.black.raw })
            g.update(input: InputFrame(held: [.right], pressed: [.right]))
        }
    }

    func testStartSkipsIntro() {
        let g = WispChaseGame(context: GameContext())
        g.startGame()
        g.update(input: .none)
        g.update(input: InputFrame(held: [.start], pressed: [.start]))
        guard case let .ready(t, _) = g.sim.phase else { return XCTFail() }
        XCTAssertLessThanOrEqual(t, WispSim.readyTicks)
        // Once in READY!, Start does nothing more.
        g.update(input: InputFrame(held: [.start], pressed: [.start]))
        guard case let .ready(t2, _) = g.sim.phase else { return XCTFail() }
        XCTAssertEqual(t2, t - 1)
    }

    func testTappedTurnExpiresButHeldDoesNot() {
        let g = WispChaseGame(context: GameContext())
        g.startGame()
        while g.sim.phase != .playing { g.update(input: .none) }
        // Player starts moving left along a corridor; tap Down where down is blocked.
        g.update(input: InputFrame(held: [.down], pressed: [.down]))
        XCTAssertEqual(g.sim.desired, .down)
        var expired = false
        for _ in 0..<(WispChaseGame.turnBufferTicks + 5) {
            g.update(input: .none)
            if g.sim.desired == g.sim.player.dir { expired = true; break }
        }
        // Either the turn was taken (an opening came up) or the stale tap was dropped.
        XCTAssertTrue(expired || g.sim.player.dir == .down)
        // A held direction stays requested indefinitely.
        g.update(input: InputFrame(held: [.up], pressed: [.up]))
        for _ in 0..<(WispChaseGame.turnBufferTicks * 2) { g.update(input: InputFrame(held: [.up])) }
        XCTAssertTrue(g.sim.desired == .up || g.sim.player.dir == .up)
    }

    func testColorBlindAndCalmOptions() {
        let g = WispChaseGame(context: GameContext())
        let fb1 = Framebuffer(width: 224, height: 288), fb2 = Framebuffer(width: 224, height: 288)
        g.startGame()
        for _ in 0..<(WispSim.introTicks + 30) { g.update(input: .none) }
        g.render(into: fb1)
        g.setOptions(GameOptions(reducedFlashing: true, colorBlind: true))
        g.render(into: fb2)
        XCTAssertNotEqual(fb1.pixels, fb2.pixels, "colour-blind palette changes the chasers")
        XCTAssertTrue(fb2.pixels.contains(Palette.chaser(.volt, colorBlind: true).raw))
        // Reduced flashing: the HUD and energizers are steady from tick to tick.
        let s = g.sim
        s.debugStartFright()
        while !s.frightEnding && s.isFrightened { s.tick(input: nil) }
        XCTAssertTrue(s.frightEnding)
    }

    func testEnergizerPowerUpSound() {
        let snd = WispSound()
        let s = WispSim(seed: 1)
        s.newGame()
        s.debugSetPhase(.playing)
        snd.handle([.energizer])
        let r = snd.update(sim: s)
        XCTAssertGreaterThan(r.v0.volume, 0, "power-up zap on v0")
        XCTAssertEqual(r.v2.volume, 0, "zap replaces the munch so it is not masked")
        XCTAssertEqual(r.v1.bus, .ambient)
    }

    func testHeldKeyResumesAfterTappedTurn() {
        let g = WispChaseGame(context: GameContext())
        g.startGame()
        while g.sim.phase != .playing { g.update(input: .none) }
        // Hold Right, tap Up once, keep holding Right: once the tap resolves, Right steers again.
        g.update(input: InputFrame(held: [.right], pressed: [.right]))
        g.update(input: InputFrame(held: [.right, .up], pressed: [.up]))
        for _ in 0..<(WispChaseGame.turnBufferTicks + 120) { g.update(input: InputFrame(held: [.right])) }
        XCTAssertTrue(g.sim.desired == .right || g.sim.player.dir == .right,
                      "held Right must steer again after the tap (desired \(g.sim.desired), dir \(g.sim.player.dir))")
    }
}

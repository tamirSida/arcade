import Foundation
import ArcadeKit

/// The Wisp Chase module: attract mode, a credit of play, sound and drawing, behind `ArcadeGame`.
public final class WispChaseGame: ArcadeGame {
    public static let info = GameInfo(
        id: "wispchase",
        title: "WISP CHASE",
        subtitle: "Maze chase - clear the dots, outwit four chasers",
        year: "2026",
        screenWidth: WispRenderer.width,
        screenHeight: WispRenderer.height,
        controlsHelp: "Arrows / WASD / D-pad move   Enter / Space / A start   P / Esc pause   C / Y coin"
    )

    public static let titleTicks = 600
    public static let demoMaxTicks = 1800
    public static let scoresTicks = 420
    public static let howToTicks = 480
    public static let gameOverHoldTicks = 180
    /// A tapped (released) turn that still can't be taken is forgotten after this many ticks,
    /// so an old tap never yanks the player around a later corner. Held directions never expire.
    public static let turnBufferTicks = 50

    public let sim: WispSim
    let audio = WispSound()
    let renderer = WispRenderer()

    public private(set) var mode: GameMode = .attract
    public enum AttractStage: Equatable, CaseIterable { case title, demo, scores, howTo }
    public private(set) var attractStage: AttractStage = .title
    public private(set) var attractTick = 0
    public private(set) var tick = 0
    public var highScore: Int
    public private(set) var sound = SoundRegisters()
    public private(set) var isPaused = false
    private var events: [GameEvent] = []
    private var lastDir: Dir? = nil
    private var bufferAge = 0
    public private(set) var cabinet = CabinetStatus()
    public private(set) var options = GameOptions()
    public private(set) var table: [HighScoreEntry] = []

    public func setOptions(_ o: GameOptions) {
        options = o
        renderer.apply(o)
    }

    public func setCabinet(_ c: CabinetStatus) { cabinet = c }

    public func setHighScoreTable(_ entries: [HighScoreEntry]) { table = entries }

    public required init(context: GameContext) {
        highScore = context.highScore
        sim = WispSim(seed: context.seed)
    }

    public func startGame() {
        mode = .playing
        audio.silence()
        lastDir = nil
        bufferAge = 0
        sim.newGame()
        // Pass the intro event to the sound program right away.
        audio.handle(sim.drainEvents())
    }

    public func enterAttract() {
        mode = .attract
        attractStage = .title
        attractTick = 0
        audio.silence()
        sound = SoundRegisters()
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused { sound = SoundRegisters() }
    }

    public func drainEvents() -> [GameEvent] {
        let e = events
        events.removeAll()
        return e
    }

    /// Translate held/pressed buttons to a desired direction. The most recent press wins;
    /// while it is held it stays the request; releasing keeps the last request (sticky).
    func direction(from input: InputFrame) -> Dir? {
        let map: [(Button, Dir)] = [(.up, .up), (.left, .left), (.down, .down), (.right, .right)]
        if let p = map.first(where: { input.wasPressed($0.0) }) {
            lastDir = p.1
            bufferAge = 0          // a new tap gets a fresh buffer window
            return p.1
        }
        if let l = lastDir, let b = map.first(where: { $0.1 == l })?.0, input.isHeld(b) { return l }
        // The tapped turn has been taken (or dropped): let a still-held key steer again.
        if lastDir != nil && sim.desired == sim.player.dir { lastDir = nil }
        // A tapped turn stays buffered even if another direction is still held.
        if lastDir != nil { return nil }
        if let h = map.first(where: { input.isHeld($0.0) }) {
            lastDir = h.1
            return h.1
        }
        return nil
    }

    public func update(input: InputFrame) {
        guard !isPaused else { return }
        tick &+= 1
        switch mode {
        case .attract:
            sound = SoundRegisters()
            if input.wasPressed(.start) {
                startGame()
                return
            }
            // Left/right flip through the attract pages.
            if input.wasPressed(.right) { goToStage(next: true); return }
            if input.wasPressed(.left) { goToStage(next: false); return }
            attractTick += 1
            switch attractStage {
            case .title:
                if attractTick >= WispChaseGame.titleTicks { goToStage(next: true) }
            case .demo:
                sim.tick(input: AutoPilot.choose(sim: sim))
                _ = sim.drainEvents()
                var over = false
                if case .gameOver = sim.phase { over = true }
                if over || attractTick >= WispChaseGame.demoMaxTicks { goToStage(next: true) }
            case .scores:
                if attractTick >= WispChaseGame.scoresTicks { goToStage(next: true) }
            case .howTo:
                if attractTick >= WispChaseGame.howToTicks { goToStage(next: true) }
            }
        case .playing:
            // Start during the opening jingle skips straight to READY!.
            if input.wasPressed(.start), case let .ready(t, true) = sim.phase, t > WispSim.readyTicks {
                sim.skipIntro()
                audio.stopJingle()
            }
            sim.tick(input: direction(from: input))
            expireStaleTurn(input)
            audio.handle(sim.drainEvents())
            sound = audio.update(sim: sim)
            highScore = max(highScore, sim.score)
            if case let .gameOver(t) = sim.phase, t >= WispChaseGame.gameOverHoldTicks {
                mode = .gameOver
                sound = SoundRegisters()
                events.append(.gameOver(score: sim.score, level: sim.level))
            }
        case .gameOver:
            sound = SoundRegisters()
            sim.tick(input: nil)
        }
    }

    func goToStage(next: Bool) {
        let all = AttractStage.allCases
        let i = all.firstIndex(of: attractStage) ?? 0
        attractStage = all[(i + (next ? 1 : all.count - 1)) % all.count]
        attractTick = 0
        if attractStage == .demo {
            sim.newGame()
            sim.debugSetPhase(.ready(ticksLeft: 90, intro: false))
            _ = sim.drainEvents()
        }
    }

    /// Keyboard taps buffer a turn; if it still can't be taken after `turnBufferTicks`, drop it.
    func expireStaleTurn(_ input: InputFrame) {
        guard sim.phase == .playing else { return }
        let want = sim.desired, cur = sim.player.dir
        let buttons: [Dir: Button] = [.up: .up, .down: .down, .left: .left, .right: .right]
        if want != cur && want != cur.opposite && !(buttons[want].map { input.isHeld($0) } ?? false) {
            bufferAge += 1
            if bufferAge > WispChaseGame.turnBufferTicks {
                sim.cancelBufferedTurn()
                lastDir = nil
                bufferAge = 0
            }
        } else {
            bufferAge = 0
        }
    }

    public func render(into fb: Framebuffer) {
        switch mode {
        case .attract:
            switch attractStage {
            case .title:
                renderer.drawTitle(fb: fb, tick: attractTick, highScore: highScore, cabinet: cabinet)
            case .demo:
                renderer.demoTicksLeft = WispChaseGame.demoMaxTicks - attractTick
                renderer.draw(sim: sim, highScore: max(highScore, sim.score), fb: fb, tick: tick, demo: true, cabinet: cabinet)
            case .scores:
                renderer.drawScores(fb: fb, tick: attractTick, highScore: highScore, table: table, cabinet: cabinet)
            case .howTo:
                renderer.drawHowTo(fb: fb, tick: attractTick, highScore: highScore, cabinet: cabinet)
            }
        case .playing, .gameOver:
            renderer.draw(sim: sim, highScore: highScore, fb: fb, tick: tick)
        }
    }
}

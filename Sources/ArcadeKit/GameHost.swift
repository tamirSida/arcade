import Foundation

/// Drives one game module like a coin-op cabinet: fixed-timestep ticking, credits / free play,
/// the pause menu, high-score initials entry, fade transitions, hints and audio submission.
/// UI-independent so it can be tested headlessly.
public final class GameHost {
    public enum State: Equatable {
        case running
        case paused(selection: Int)
        case enteringInitials(score: Int, level: Int, letters: [Int], cursor: Int)
        case exiting(ticksLeft: Int)
        case exitRequested
    }

    /// Items of the in-game pause menu.
    public enum PauseItem: Equatable, CaseIterable {
        case resume, restart, volume, crt, reducedFlashing, quit

        var label: String {
            switch self {
            case .resume: return "RESUME"
            case .restart: return "RESTART"
            case .volume: return "VOLUME"
            case .crt: return "CRT FILTER"
            case .reducedFlashing: return "LESS FLASH"
            case .quit: return "QUIT TO MENU"
            }
        }
    }

    public static let tickRate = 60.0
    public static let tickDuration = 1.0 / tickRate
    public static let maxTicksPerFrame = 5
    public static let maxCredits = 9
    public static let fadeTicks = 14
    public static let hintTicks = 600
    /// Initials entry ignores confirm for this long, and until every button has been let go,
    /// so a player mashing fire at game over can't save "AAA" by accident.
    public static let initialsGraceTicks = 40
    /// After a game ends, Back is ignored briefly so a stray tap doesn't leave the cabinet.
    public static let backGraceTicks = 90
    /// Up/down held this long in initials entry starts auto-repeat, then every `repeatEvery` ticks.
    static let repeatDelay = 18, repeatEvery = 5

    public let descriptor: GameDescriptor
    public let game: ArcadeGame
    public let framebuffer: Framebuffer
    public let store: HighScoreStore
    /// Optional live settings (pause-menu toggles write here; options/free play are read from here).
    public var settings: ArcadeSettings? { didSet { syncSettings(force: true) } }
    public private(set) var state: State = .running
    public private(set) var ticks: Int = 0
    public private(set) var credits = 0
    public var onSound: ((SoundRegisters) -> Void)?
    public var onUIEffect: ((UIEffect) -> Void)?
    public var showFPS = false
    public private(set) var measuredFPS: Double = 0
    private var accumulator: Double = 0
    private var lastTime: Double?
    private var fpsFrames = 0
    private var fpsWindowStart: Double = 0
    private var blink = 0
    private var fadeIn = GameHost.fadeTicks
    private(set) var hintLeft = 0
    private(set) var insertCoinFlash = 0
    private var holdTicks = 0
    private var holdArmed = false
    private var initialsGrace = 0
    private var initialsNeedRelease = false
    private var lastTypedFilledLast = false
    private var backGrace = 0
    private var lastOptions: GameOptions?
    private var lastCabinet: CabinetStatus?
    private var reducedFlashing: Bool { settings?.reducedFlashing ?? false }

    /// Characters available for initials (index 0 = A).
    public static let initialsAlphabet: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789. ")

    public init(descriptor: GameDescriptor, store: HighScoreStore, seed: UInt64 = UInt64(Date().timeIntervalSince1970)) {
        self.descriptor = descriptor
        self.store = store
        game = descriptor.make(GameContext(highScore: store.topScore(for: descriptor.info.id), seed: seed))
        framebuffer = Framebuffer(width: descriptor.info.screenWidth, height: descriptor.info.screenHeight)
        game.setHighScoreTable(store.entries(for: descriptor.info.id))
        syncSettings(force: true)
    }

    public var freePlay: Bool { settings?.freePlay ?? false }
    public var cabinet: CabinetStatus { CabinetStatus(credits: credits, freePlay: freePlay) }

    /// Instant start from the front-end menu: choosing PLAY counts as one coin and starts at once.
    public func startImmediately() {
        guard game.mode != .playing else { return }
        game.startGame()
        hintLeft = GameHost.hintTicks
        syncSettings(force: true)
    }

    public func insertCoin() {
        // Free play needs no coins; don't bank invisible credits.
        guard !freePlay, credits < GameHost.maxCredits else { onUIEffect?(.denied); return }
        credits += 1
        onUIEffect?(.coin)
        syncSettings(force: true)
    }

    /// Push options / cabinet status to the game when they change.
    private func syncSettings(force: Bool = false) {
        let o = settings?.gameOptions ?? GameOptions()
        if force || o != lastOptions { lastOptions = o; game.setOptions(o) }
        let c = cabinet
        if force || c != lastCabinet { lastCabinet = c; game.setCabinet(c) }
    }

    /// Advance by wall-clock time; returns the number of ticks run.
    @discardableResult
    public func advance(to now: Double, input: () -> InputFrame) -> Int {
        guard let last = lastTime else {
            lastTime = now
            fpsWindowStart = now
            return 0
        }
        var dt = now - last
        lastTime = now
        if dt < 0 { dt = 0 }
        // A long gap (view hidden, display link stalled) is dropped rather than caught up.
        if dt > 0.1 { dt = GameHost.tickDuration }
        // Snap near-exact multiples of the tick to remove display-link jitter.
        let ratio = dt / GameHost.tickDuration
        let nearest = ratio.rounded()
        if nearest >= 1 && abs(ratio - nearest) < 0.06 { dt = nearest * GameHost.tickDuration }
        accumulator += dt
        var n = 0
        while accumulator >= GameHost.tickDuration - 1e-9 && n < GameHost.maxTicksPerFrame {
            accumulator -= GameHost.tickDuration
            tick(input: input())
            n += 1
        }
        if n == GameHost.maxTicksPerFrame { accumulator = 0 }
        fpsFrames += 1
        if now - fpsWindowStart >= 1 {
            measuredFPS = Double(fpsFrames) / (now - fpsWindowStart)
            fpsFrames = 0
            fpsWindowStart = now
        }
        return n
    }

    /// Reset timing (e.g. after the view was hidden).
    public func resetClock() { lastTime = nil; accumulator = 0 }

    /// Pause-menu items valid right now (RESTART only mid-credit).
    public var pauseItems: [PauseItem] {
        PauseItem.allCases.filter { $0 != .restart || game.mode == .playing }
    }

    private func requestExit() {
        onSound?(.silent)
        state = .exiting(ticksLeft: GameHost.fadeTicks)
    }

    public func tick(input: InputFrame) {
        ticks &+= 1
        blink &+= 1
        if fadeIn > 0 { fadeIn -= 1 }
        if state == .running {
            if hintLeft > 0 { hintLeft -= 1 }
            if insertCoinFlash > 0 { insertCoinFlash -= 1 }
            if backGrace > 0 { backGrace -= 1 }
        }
        syncSettings()
        switch state {
        case .running:
            if input.wasPressed(.pause) {
                setPaused(true)
                onUIEffect?(.select)
                return
            }
            if input.wasPressed(.coin) { insertCoin() }
            var frame = input
            if game.mode != .playing {
                // Back leaves from attract/game-over; during a credit only Pause stops play,
                // so a stray gamepad B can't abandon a run.
                if input.wasPressed(.back) && backGrace == 0 {
                    onUIEffect?(.back)
                    requestExit()
                    return
                }
                // The cabinet owns Start outside play: it needs a credit (or free play).
                frame.pressed.remove(.start)
                if input.wasPressed(.start) {
                    if cabinet.canStart {
                        if !freePlay { credits -= 1 }
                        insertCoinFlash = 0
                        game.startGame()
                        hintLeft = GameHost.hintTicks
                        syncSettings(force: true)
                    } else {
                        insertCoinFlash = 120
                        onUIEffect?(.denied)
                    }
                }
            }
            game.update(input: frame)
            onSound?(game.sound)
            for e in game.drainEvents() {
                if case let .gameOver(score, level) = e {
                    hintLeft = 0
                    backGrace = GameHost.backGraceTicks
                    if store.qualifies(score, for: descriptor.info.id) {
                        beginInitials(score: score, level: level)
                        onUIEffect?(.start)
                    } else {
                        game.enterAttract()
                    }
                }
            }
        case let .paused(sel):
            onSound?(.silent)
            let items = pauseItems
            var s = min(sel, items.count - 1)
            if input.wasPressed(.pause) || input.wasPressed(.back) {
                onUIEffect?(.back)
                setPaused(false)
                return
            }
            if input.wasPressed(.up) { s = (s - 1 + items.count) % items.count; onUIEffect?(.move) }
            if input.wasPressed(.down) { s = (s + 1) % items.count; onUIEffect?(.move) }
            let item = items[s]
            let confirm = input.wasPressed(.start) || input.wasPressed(.action)
            let leftP = input.wasPressed(.left), rightP = input.wasPressed(.right)
            switch item {
            case .resume where confirm:
                onUIEffect?(.select)
                setPaused(false)
                return
            case .restart where confirm:
                onUIEffect?(.start)
                setPaused(false)
                game.startGame()
                hintLeft = GameHost.hintTicks
                return
            case .quit where confirm:
                onUIEffect?(.back)
                setPaused(false)
                requestExit()
                return
            case .volume where leftP || rightP || confirm:
                if let st = settings {
                    var v: Double
                    if confirm {
                        v = st.volume >= 0.95 ? 0 : st.volume + 0.1
                    } else {
                        v = st.volume + (leftP ? -0.1 : 0.1)
                    }
                    v = (max(0, min(1, v)) * 10).rounded() / 10
                    let changed = v != st.volume || (st.muted && rightP)
                    st.volume = v
                    if rightP || confirm { if v > 0 { st.muted = false } }
                    if changed { onUIEffect?(.toggle) }
                }
            case .crt where leftP || rightP || confirm:
                settings?.crtFilter.toggle()
                onUIEffect?(.toggle)
            case .reducedFlashing where leftP || rightP || confirm:
                settings?.reducedFlashing.toggle()
                onUIEffect?(.toggle)
            default: break
            }
            state = .paused(selection: s)
        case let .enteringInitials(score, level, letters, cursor):
            onSound?(.silent)
            var l = letters, c = cursor
            let n = GameHost.initialsAlphabet.count
            // Grace period: buttons held or mashed through game over don't count until released.
            if initialsGrace > 0 { initialsGrace -= 1 }
            if initialsNeedRelease {
                if input.held.isEmpty { initialsNeedRelease = false }
                return
            }
            if initialsGrace > 0 { return }
            // Typing on the keyboard fills letters directly (direction keys are ignored that frame).
            let typed = input.typed.filter { $0 != " " && GameHost.initialsAlphabet.contains($0) }
            if !typed.isEmpty {
                holdArmed = false
                holdTicks = 0
                for ch in typed {
                    // The last slot keeps the first letter typed into it; more letters are ignored.
                    if c == 2 && lastTypedFilledLast { break }
                    if let idx = GameHost.initialsAlphabet.firstIndex(of: ch) {
                        l[c] = idx
                        if c == 2 { lastTypedFilledLast = true }
                        c = min(2, c + 1)
                        onUIEffect?(.move)
                    }
                }
                state = .enteringInitials(score: score, level: level, letters: l, cursor: c)
                if input.wasPressed(.start) { confirmInitials(score: score, level: level, letters: l) }
                return
            }
            var step = 0
            if input.wasPressed(.up) { step = 1; holdArmed = true; holdTicks = 0 }
            else if input.wasPressed(.down) { step = -1; holdArmed = true; holdTicks = 0 }
            // Auto-repeat only for a key pressed here (not one still held from gameplay).
            if holdArmed && (input.isHeld(.up) || input.isHeld(.down)) {
                holdTicks += 1
                if holdTicks >= GameHost.repeatDelay && (holdTicks - GameHost.repeatDelay) % GameHost.repeatEvery == 0 {
                    step = input.isHeld(.up) ? 1 : -1
                }
            } else {
                holdArmed = false
                holdTicks = 0
            }
            if step != 0 { l[c] = (l[c] + step + n) % n; onUIEffect?(.move) }
            if input.wasPressed(.left) || input.wasPressed(.back) {
                if c > 0 { c -= 1; onUIEffect?(.move) }
                lastTypedFilledLast = false
            }
            if input.wasPressed(.right) { if c < 2 { c += 1; onUIEffect?(.move) } }
            if input.wasPressed(.start) || input.wasPressed(.action) {
                if c < 2 && !input.wasPressed(.action) {
                    c += 1
                    onUIEffect?(.select)
                } else {
                    confirmInitials(score: score, level: level, letters: l)
                    return
                }
            }
            state = .enteringInitials(score: score, level: level, letters: l, cursor: c)
        case let .exiting(t):
            onSound?(.silent)
            state = t <= 1 ? .exitRequested : .exiting(ticksLeft: t - 1)
        case .exitRequested:
            onSound?(.silent)
        }
    }

    private func confirmInitials(score: Int, level: Int, letters: [Int]) {
        let initials = String(letters.map { GameHost.initialsAlphabet[$0] })
        store.submit(HighScoreEntry(initials: initials, score: score, level: level), for: descriptor.info.id)
        game.highScore = max(game.highScore, store.topScore(for: descriptor.info.id))
        game.setHighScoreTable(store.entries(for: descriptor.info.id))
        game.enterAttract()
        state = .running
        onUIEffect?(.select)
    }

    private func beginInitials(score: Int, level: Int) {
        state = .enteringInitials(score: score, level: level, letters: [0, 0, 0], cursor: 0)
        holdTicks = 0
        holdArmed = false
        lastTypedFilledLast = false
        initialsGrace = GameHost.initialsGraceTicks
        initialsNeedRelease = true
    }

    /// Test / snapshot hook: jump straight to initials entry (no grace period).
    public func debugEnterInitials(score: Int, level: Int) {
        beginInitials(score: score, level: level)
        initialsGrace = 0
        initialsNeedRelease = false
    }

    /// Called when the host is torn down (e.g. Back to Menu): never lose a qualifying score.
    public func finalizeBeforeExit() {
        if case let .enteringInitials(score, level, letters, _) = state {
            let initials = String(letters.map { GameHost.initialsAlphabet[$0] })
            store.submit(HighScoreEntry(initials: initials, score: score, level: level), for: descriptor.info.id)
            state = .running
        }
    }

    public var isPaused: Bool { if case .paused = state { return true } else { return false } }

    public func setPaused(_ p: Bool) {
        if p {
            guard state == .running else { return }
            state = .paused(selection: 0)
            game.setPaused(true)
            onSound?(.silent)
        } else {
            guard isPaused else { return }
            state = .running
            game.setPaused(false)
        }
    }

    /// Rank (1-based) a score would take in the table.
    func rank(for score: Int) -> Int {
        let list = store.entries(for: descriptor.info.id)
        return (list.firstIndex { $0.score < score } ?? list.count) + 1
    }

    /// "1ST", "2ND", ... (public for games' score pages).
    public static func ordinalLabel(_ n: Int) -> String { ordinal(n) }

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "TH"
        case (1, _): suffix = "ST"
        case (2, _): suffix = "ND"
        case (3, _): suffix = "RD"
        default: suffix = "TH"
        }
        return "\(n)\(suffix)"
    }

    /// Render the game plus any host overlay into the framebuffer.
    public func render() {
        game.render(into: framebuffer)
        let fb = framebuffer
        let accent = Color(hex: 0x2EE6D6), text = Color(hex: 0xF4F4FF), warn = Color(hex: 0xFFE14A)
        let dim = Color(hex: 0x9C98B8), panel = Color(hex: 0x10082A), frame = Color(hex: 0x6A48FF)
        let keys = KeyBindings.active
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
            fb.fillRect(x: x, y: y, w: w, h: h, panel)
            fb.fillRect(x: x, y: y, w: w, h: 1, frame)
            fb.fillRect(x: x, y: y + h - 1, w: w, h: 1, frame)
            fb.fillRect(x: x, y: y, w: 1, h: h, frame)
            fb.fillRect(x: x + w - 1, y: y, w: 1, h: h, frame)
        }
        switch state {
        case let .paused(sel):
            fb.dimRect(x: 0, y: 0, w: fb.width, h: fb.height, factor: 0.35)
            let items = pauseItems
            let rowH = 14
            let h = 40 + items.count * rowH + 22
            let y0 = (fb.height - h) / 2
            box(12, y0, fb.width - 24, h)
            PixelFont.drawCentered("PAUSED", y: y0 + 10, color: warn, in: fb)
            let s = min(sel, items.count - 1)
            for (i, item) in items.enumerated() {
                let y = y0 + 32 + i * rowH
                let on = i == s
                var label = item.label
                switch item {
                case .volume:
                    let vol = settings?.volume ?? 0
                    var v = Int((vol * 10).rounded())
                    if vol > 0 && v == 0 { v = 1 }
                    let muted = (settings?.muted ?? false) || vol <= 0
                    label = "VOL " + (muted ? "MUTED" : String(repeating: "#", count: v) + String(repeating: "-", count: max(0, 10 - v)))
                case .crt: label = "CRT FILTER  " + ((settings?.crtFilter ?? false) ? "ON" : "OFF")
                case .reducedFlashing: label = "LESS FLASH  " + ((settings?.reducedFlashing ?? false) ? "ON" : "OFF")
                default: break
                }
                if on {
                    fb.fillRect(x: 18, y: y - 3, w: fb.width - 36, h: 13, Color(hex: 0x2A1A6A))
                    PixelFont.draw(">", x: 20, y: y, color: warn, in: fb)
                }
                PixelFont.draw(label, x: 32, y: y, color: on ? warn : text, in: fb)
            }
            let hint: String
            switch items[s] {
            case .volume, .crt, .reducedFlashing: hint = "LEFT/RIGHT CHANGE"
            default: hint = "\(keys.shortLabel(.start))/A OK \(keys.shortLabel(.pause))/B BACK"
            }
            PixelFont.drawCentered(hint, y: y0 + h - 16, color: dim, in: fb)
        case let .enteringInitials(score, _, letters, cursor):
            fb.dimRect(x: 0, y: 0, w: fb.width, h: fb.height, factor: 0.3)
            let y = 64
            box(10, y - 12, fb.width - 20, 160)
            PixelFont.drawCentered("NEW HIGH SCORE!", y: y, color: warn, in: fb)
            PixelFont.drawCentered(String(score), y: y + 14, color: text, in: fb)
            PixelFont.drawCentered("RANK " + GameHost.ordinal(rank(for: score)), y: y + 26, color: accent, in: fb)
            PixelFont.drawCentered("ENTER YOUR INITIALS", y: y + 44, color: text, in: fb)
            let startX = (fb.width - 3 * 20) / 2 + 4
            for i in 0..<3 {
                let ch = String(GameHost.initialsAlphabet[letters[i]])
                let x = startX + i * 20
                let shown = ch == " " ? "_" : ch
                let active = i == cursor
                let visible = !active || reducedFlashing || (blink / 15) % 2 == 0
                if active {
                    // Up/down arrows around the active letter.
                    fb.fillRect(x: x + 5, y: y + 59, w: 2, h: 1, warn); fb.fillRect(x: x + 4, y: y + 60, w: 4, h: 1, warn)
                    fb.fillRect(x: x + 4, y: y + 83, w: 4, h: 1, warn); fb.fillRect(x: x + 5, y: y + 84, w: 2, h: 1, warn)
                }
                if visible {
                    PixelFont.drawScaled(shown, x: x - 4, y: y + 64, scale: 2, color: active ? warn : text, in: fb)
                }
                fb.fillRect(x: x - 1, y: y + 80, w: 14, h: 1, active ? warn : dim)
            }
            PixelFont.drawCentered("TYPE OR UP/DOWN", y: y + 96, color: dim, in: fb)
            PixelFont.drawCentered("LEFT/RIGHT MOVE", y: y + 108, color: dim, in: fb)
            PixelFont.drawCentered("\(keys.shortLabel(.start))/A NEXT, SAVE", y: y + 124, color: dim, in: fb)
        default: break
        }
        if case .running = state {
            if hintLeft > 0 && game.mode == .playing {
                // Brief reminder of the pause key, in the free corner of the score row.
                PixelFont.drawRight("\(keys.shortLabel(.pause)) PAUSE", rightX: fb.width, y: 9, color: dim, in: fb)
            }
            if insertCoinFlash > 0 && game.mode != .playing {
                let y = fb.height / 2 - 16
                box(16, y, fb.width - 32, 32)
                if reducedFlashing || (insertCoinFlash / 10) % 2 == 0 {
                    PixelFont.drawCentered("INSERT COIN", y: y + 7, color: warn, in: fb)
                }
                PixelFont.drawCentered("PRESS \(keys.shortLabel(.coin)) OR Y: CREDIT", y: y + 19, color: text, in: fb)
            }
        }
        if showFPS {
            PixelFont.drawRight(String(Int(measuredFPS.rounded())), rightX: fb.width, y: fb.height - 8, color: Color(hex: 0x80FF80), in: fb)
        }
        // Fade transitions: in at start, out on exit.
        var fade = 0.0
        if fadeIn > 0 { fade = Double(fadeIn) / Double(GameHost.fadeTicks) }
        if case let .exiting(t) = state { fade = 1 - Double(t) / Double(GameHost.fadeTicks) }
        if case .exitRequested = state { fade = 1 }
        if fade > 0 { fb.dimRect(x: 0, y: 0, w: fb.width, h: fb.height, factor: max(0, 1 - fade)) }
    }
}

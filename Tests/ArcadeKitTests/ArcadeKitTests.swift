import XCTest
@testable import ArcadeKit

final class FramebufferTests: XCTestCase {
    func testClipping() {
        let fb = Framebuffer(width: 10, height: 10)
        fb.fillRect(x: -5, y: -5, w: 8, h: 8, .white)
        XCTAssertEqual(fb.get(0, 0), .white)
        XCTAssertEqual(fb.get(2, 2), .white)
        XCTAssertEqual(fb.get(3, 3), .black)
        fb.set(100, 100, .white) // no crash
        var s = Sprite(width: 4, height: 4)
        s.set(0, 0, .white)
        fb.blit(s, x: -2, y: 8)
        fb.blit(s, x: 9, y: 9)
        XCTAssertEqual(fb.get(9, 9), .white)
    }

    func testColorPacking() {
        let c = Color(hex: 0x112233)
        XCTAssertEqual(c.r, 0x11); XCTAssertEqual(c.g, 0x22); XCTAssertEqual(c.b, 0x33); XCTAssertEqual(c.a, 255)
    }

    func testFontRenders() {
        let fb = Framebuffer(width: 64, height: 8)
        PixelFont.draw("AB12", x: 0, y: 0, color: .white, in: fb)
        XCTAssertTrue(fb.pixels.contains(Color.white.raw))
        for ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!-.:" { XCTAssertTrue(PixelFont.hasGlyph(ch), "\(ch)") }
    }
}

final class InputTests: XCTestCase {
    func testLatchedTapNotLost() {
        let a = InputAccumulator()
        a.setKeyboard(.left, down: true)
        a.setKeyboard(.left, down: false)
        let f = a.nextFrame()
        XCTAssertTrue(f.wasPressed(.left))
        XCTAssertFalse(f.isHeld(.left))
        XCTAssertFalse(a.nextFrame().wasPressed(.left))
    }

    func testHeldGeneratesSinglePress() {
        let a = InputAccumulator()
        a.setKeyboard(.up, down: true)
        XCTAssertTrue(a.nextFrame().wasPressed(.up))
        let f2 = a.nextFrame()
        XCTAssertFalse(f2.wasPressed(.up))
        XCTAssertTrue(f2.isHeld(.up))
    }

    func testPadMerge() {
        let a = InputAccumulator()
        a.setPad([.start])
        XCTAssertTrue(a.nextFrame().wasPressed(.start))
        a.setPad([])
        XCTAssertFalse(a.nextFrame().isHeld(.start))
    }

    func testKeyMap() {
        XCTAssertEqual(InputManager.button(forKeyCode: 123), .left)
        XCTAssertEqual(InputManager.button(forKeyCode: 13), .up)
        XCTAssertEqual(InputManager.button(forKeyCode: 36), .start)
        XCTAssertEqual(InputManager.button(forKeyCode: 53), .pause)
        XCTAssertNil(InputManager.button(forKeyCode: 200))
    }
}

final class HighScoreTests: XCTestCase {
    var defaults: UserDefaults!
    override func setUp() {
        defaults = UserDefaults(suiteName: "arcade.tests.\(UUID().uuidString)")
    }

    func testSubmitSortAndCap() {
        let s = HighScoreStore(defaults: defaults)
        for i in 1...15 { s.submit(HighScoreEntry(initials: "AAA", score: i * 100, level: 1), for: "g") }
        let e = s.entries(for: "g")
        XCTAssertEqual(e.count, 10)
        XCTAssertEqual(e.first?.score, 1500)
        XCTAssertEqual(e.last?.score, 600)
        XCTAssertFalse(s.qualifies(500, for: "g"))
        XCTAssertTrue(s.qualifies(601, for: "g"))
        XCTAssertFalse(s.qualifies(0, for: "g"))
    }

    func testPersistence() {
        let s = HighScoreStore(defaults: defaults)
        s.submit(HighScoreEntry(initials: "xyz!", score: 4242, level: 3), for: "g")
        let s2 = HighScoreStore(defaults: defaults)
        XCTAssertEqual(s2.topScore(for: "g"), 4242)
        XCTAssertEqual(s2.entries(for: "g").first?.initials, "XYZ")
        s2.reset(gameID: "g")
        XCTAssertEqual(HighScoreStore(defaults: defaults).topScore(for: "g"), 0)
    }

    func testCorruptDataIgnored() {
        defaults.set(Data([1, 2, 3]), forKey: "arcade.highscores.g")
        XCTAssertEqual(HighScoreStore(defaults: defaults).entries(for: "g").count, 0)
    }
}

final class SynthTests: XCTestCase {
    func testSilenceIsSilent() {
        var core = SynthCore(sampleRate: 48000)
        var buf = [Float](repeating: 1, count: 512)
        buf.withUnsafeMutableBufferPointer { core.render(.silent, master: 1, into: $0.baseAddress!, count: 512) }
        XCTAssertTrue(buf.allSatisfy { abs($0) < 1e-4 })
    }

    func testToneProducesSignalAndStaysInRange() {
        for w in Waveform.allCases {
            var core = SynthCore(sampleRate: 48000)
            var r = SoundRegisters()
            r.v0 = VoiceRegister(frequency: 440, volume: 1, waveform: w)
            r.v1 = VoiceRegister(frequency: 660, volume: 1, waveform: .square)
            r.v2 = VoiceRegister(frequency: 880, volume: 1, waveform: .square)
            r.v3 = VoiceRegister(frequency: 220, volume: 1, waveform: .square)
            var buf = [Float](repeating: 0, count: 4800)
            buf.withUnsafeMutableBufferPointer { core.render(r, master: 1, into: $0.baseAddress!, count: 4800) }
            let peak = buf.map { abs($0) }.max() ?? 0
            XCTAssertGreaterThan(peak, 0.05, "\(w)")
            XCTAssertLessThanOrEqual(peak, 1.0)
        }
    }

    func testNyquistGuard() {
        var core = SynthCore(sampleRate: 48000)
        var r = SoundRegisters()
        r.v0 = VoiceRegister(frequency: 30000, volume: 1, waveform: .square)
        var buf = [Float](repeating: 0, count: 256)
        buf.withUnsafeMutableBufferPointer { core.render(r, master: 1, into: $0.baseAddress!, count: 256) }
        XCTAssertTrue(buf.allSatisfy { abs($0) < 1e-3 })
    }

    func testNoteFrequencies() {
        XCTAssertEqual(Note.freq(69), 440, accuracy: 0.001)
        XCTAssertEqual(Note.freq(81), 880, accuracy: 0.001)
    }
}

final class GameHostTests: XCTestCase {
    final class FakeGame: ArcadeGame {
        static let info = GameInfo(id: "fake", title: "FAKE", subtitle: "", year: "", screenWidth: 32, screenHeight: 32, controlsHelp: "")
        var updates = 0
        var mode: GameMode = .playing
        var sound = SoundRegisters()
        var highScore = 0
        var pending: [GameEvent] = []
        init(context: GameContext) {}
        func update(input: InputFrame) { updates += 1 }
        func render(into fb: Framebuffer) { fb.clear() }
        func startGame() { mode = .playing }
        func enterAttract() { mode = .attract }
        func setPaused(_ paused: Bool) {}
        func drainEvents() -> [GameEvent] { defer { pending = [] }; return pending }
    }

    /// Game over -> initials entry, then let the grace period pass with nothing held.
    func enterInitials(_ h: GameHost, _ g: FakeGame, score: Int) {
        g.pending = [.gameOver(score: score, level: 2)]
        h.tick(input: .none)
        for _ in 0..<(GameHost.initialsGraceTicks + 1) { h.tick(input: .none) }
    }

    func makeHost() -> (GameHost, FakeGame) {
        let d = UserDefaults(suiteName: "arcade.hosttests.\(UUID().uuidString)")!
        let h = GameHost(descriptor: GameDescriptor(FakeGame.self), store: HighScoreStore(defaults: d))
        return (h, h.game as! FakeGame)
    }

    func testFixedTimestep() {
        let (h, g) = makeHost()
        var t = 100.0
        h.advance(to: t) { .none }
        for _ in 0..<120 { t += 1.0 / 60.0; h.advance(to: t) { .none } }
        XCTAssertEqual(g.updates, 120)
        // 120 Hz display: one tick every other frame.
        g.updates = 0
        for _ in 0..<240 { t += 1.0 / 120.0; h.advance(to: t) { .none } }
        XCTAssertEqual(g.updates, 120, accuracy: 1)
        // Hitch: capped.
        g.updates = 0
        t += 5
        h.advance(to: t) { .none }
        XCTAssertLessThanOrEqual(g.updates, GameHost.maxTicksPerFrame)
    }

    func testPauseAndResume() {
        let (h, g) = makeHost()
        h.tick(input: InputFrame(held: [.pause], pressed: [.pause]))
        XCTAssertEqual(h.state, .paused(selection: 0))
        h.tick(input: .none)
        XCTAssertEqual(g.updates, 0)
        h.tick(input: InputFrame(held: [.pause], pressed: [.pause]))
        XCTAssertEqual(h.state, .running)
        h.tick(input: .none)
        XCTAssertEqual(g.updates, 1)
        // Back closes the pause menu (it never quits by itself).
        h.tick(input: InputFrame(held: [.pause], pressed: [.pause]))
        h.tick(input: InputFrame(held: [.back], pressed: [.back]))
        XCTAssertEqual(h.state, .running)
        // QUIT TO MENU is the last item: up from the top wraps to it.
        h.tick(input: InputFrame(held: [.pause], pressed: [.pause]))
        h.tick(input: InputFrame(held: [.up], pressed: [.up]))
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        guard case .exiting = h.state else { return XCTFail("expected fade-out, got \(h.state)") }
        for _ in 0..<GameHost.fadeTicks { h.tick(input: .none) }
        XCTAssertEqual(h.state, .exitRequested)
    }

    func testInitialsEntry() {
        let (h, g) = makeHost()
        enterInitials(h, g, score: 5000)
        guard case .enteringInitials = h.state else { return XCTFail("expected entry") }
        let press = { (b: Button) in h.tick(input: InputFrame(held: [b], pressed: [b])) }
        press(.up)              // B
        press(.start)           // next
        press(.down)            // '' -> wraps to ' ' (last)
        press(.start)
        press(.start)           // confirm on last
        XCTAssertEqual(h.state, .running)
        XCTAssertEqual(h.store.topScore(for: "fake"), 5000)
        XCTAssertEqual(g.mode, .attract)
        XCTAssertEqual(h.store.entries(for: "fake").first?.initials, "B A")
    }

    func testNonQualifyingGoesToAttract() {
        let (h, g) = makeHost()
        g.pending = [.gameOver(score: 0, level: 1)]
        h.tick(input: .none)
        XCTAssertEqual(h.state, .running)
        XCTAssertEqual(g.mode, .attract)
    }

    func testBackInAttractExits() {
        let (h, g) = makeHost()
        g.mode = .attract
        h.tick(input: InputFrame(held: [.back], pressed: [.back]))
        for _ in 0..<GameHost.fadeTicks { h.tick(input: .none) }
        XCTAssertEqual(h.state, .exitRequested)
    }

    func makeSettings() -> ArcadeSettings {
        ArcadeSettings(defaults: UserDefaults(suiteName: "arcade.hostsettings.\(UUID().uuidString)")!)
    }

    func testCoinAndStartFlow() {
        let (h, g) = makeHost()
        h.settings = makeSettings()
        var effects: [UIEffect] = []
        h.onUIEffect = { effects.append($0) }
        g.mode = .attract
        // No credit: Start is refused and never reaches the game.
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(g.mode, .attract)
        XCTAssertEqual(effects.last, .denied)
        // Coin, then Start: one credit is spent.
        h.tick(input: InputFrame(held: [.coin], pressed: [.coin]))
        XCTAssertEqual(h.credits, 1)
        XCTAssertEqual(effects.last, .coin)
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(g.mode, .playing)
        XCTAssertEqual(h.credits, 0)
        // Credits are capped.
        for _ in 0..<20 { h.tick(input: InputFrame(held: [.coin], pressed: [.coin])); h.tick(input: .none) }
        XCTAssertEqual(h.credits, GameHost.maxCredits)
    }

    func testFreePlayNeedsNoCoin() {
        let (h, g) = makeHost()
        let s = makeSettings()
        s.freePlay = true
        h.settings = s
        g.mode = .attract
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(g.mode, .playing)
        XCTAssertEqual(h.credits, 0)
    }

    func testStartImmediately() {
        let (h, g) = makeHost()
        g.mode = .attract
        h.startImmediately()
        XCTAssertEqual(g.mode, .playing)
    }

    func testPauseMenuAdjustsSettings() {
        let (h, _) = makeHost()
        let s = makeSettings()
        h.settings = s
        s.volume = 0.5
        h.setPaused(true)
        let items = h.pauseItems
        let vol = items.firstIndex(of: .volume)!
        for _ in 0..<vol { h.tick(input: InputFrame(held: [.down], pressed: [.down])) }
        h.tick(input: InputFrame(held: [.right], pressed: [.right]))
        XCTAssertEqual(s.volume, 0.6, accuracy: 1e-9)
        h.tick(input: InputFrame(held: [.left], pressed: [.left]))
        h.tick(input: InputFrame(held: [.left], pressed: [.left]))
        XCTAssertEqual(s.volume, 0.4, accuracy: 1e-9)
        h.tick(input: InputFrame(held: [.down], pressed: [.down]))
        let crt = s.crtFilter
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(s.crtFilter, !crt)
        XCTAssertTrue(h.isPaused)
    }

    func testTypedInitials() {
        let (h, g) = makeHost()
        enterInitials(h, g, score: 900)
        h.tick(input: InputFrame(typed: ["Z", "o", "E", "Q"].map { Character($0.uppercased()) }))
        h.tick(input: InputFrame(held: [.start], pressed: [.start]))
        XCTAssertEqual(h.store.entries(for: "fake").first?.initials, "ZOE")
        XCTAssertEqual(h.state, .running)
    }

    func testInitialsHoldRepeat() {
        let (h, g) = makeHost()
        enterInitials(h, g, score: 900)
        h.tick(input: InputFrame(held: [.up], pressed: [.up]))
        for _ in 0..<40 { h.tick(input: InputFrame(held: [.up])) }
        guard case let .enteringInitials(_, _, letters, _) = h.state else { return XCTFail() }
        XCTAssertGreaterThan(letters[0], 3, "holding Up should auto-repeat")
    }

    func testOptionsReachGame() {
        final class OptGame: ArcadeGame {
            static let info = GameInfo(id: "opt", title: "", subtitle: "", year: "", screenWidth: 8, screenHeight: 8, controlsHelp: "")
            var mode: GameMode = .attract
            var sound = SoundRegisters()
            var highScore = 0
            var options = GameOptions()
            var cabinet = CabinetStatus()
            init(context: GameContext) {}
            func update(input: InputFrame) {}
            func render(into fb: Framebuffer) {}
            func startGame() { mode = .playing }
            func enterAttract() { mode = .attract }
            func setPaused(_ paused: Bool) {}
            func drainEvents() -> [GameEvent] { [] }
            func setOptions(_ o: GameOptions) { options = o }
            func setCabinet(_ c: CabinetStatus) { cabinet = c }
        }
        let d = UserDefaults(suiteName: "arcade.opt.\(UUID().uuidString)")!
        let h = GameHost(descriptor: GameDescriptor(OptGame.self), store: HighScoreStore(defaults: d))
        let s = makeSettings()
        h.settings = s
        s.colorBlindMode = true
        h.tick(input: .none)
        let g = h.game as! OptGame
        XCTAssertTrue(g.options.colorBlind)
        h.tick(input: InputFrame(held: [.coin], pressed: [.coin]))
        XCTAssertEqual(g.cabinet.credits, 1)
    }
}

final class KeyBindingTests: XCTestCase {
    func testAssignMovesKeyAndPersists() {
        var b = KeyBindings.defaults
        XCTAssertEqual(b.button(forKeyCode: 8), .coin)
        b.assign(8, to: .action, slot: 0)   // C now means Action, no longer Coin
        XCTAssertEqual(b.button(forKeyCode: 8), .action)
        XCTAssertFalse(b.keys(for: .coin).contains(8))
        XCTAssertEqual(b.keys(for: .action).first, 8)
        let d = UserDefaults(suiteName: "arcade.keys.\(UUID().uuidString)")!
        b.save(to: d)
        XCTAssertEqual(KeyBindings.load(from: d), b)
        XCTAssertEqual(KeyBindings.button(forKeyCode: 76, in: b), .start)  // keypad Enter always starts
    }

    func testCorruptBindingsFallBack() {
        let d = UserDefaults(suiteName: "arcade.keys.\(UUID().uuidString)")!
        d.set(Data([0, 1, 2]), forKey: "arcade.keybindings")
        XCTAssertEqual(KeyBindings.load(from: d), .defaults)
    }

    func testClearAndUnbound() {
        var b = KeyBindings.defaults
        b.clear(.coin, slot: 0)
        b.clear(.coin, slot: 0)
        XCTAssertTrue(b.unboundButtons.contains(.coin))
        // Pause can never be lost: Escape always pauses unless bound to something else.
        b.clear(.pause, slot: 0)
        b.clear(.pause, slot: 0)
        XCTAssertFalse(b.unboundButtons.contains(.pause))
        XCTAssertEqual(b.button(forKeyCode: 53), .pause)
        b.assign(53, to: .back, slot: 0)
        XCTAssertEqual(b.button(forKeyCode: 53), .back)
        XCTAssertEqual(KeyBindings.keyName(126), "UP")
        XCTAssertEqual(KeyBindings.keyName(250), "KEY250")
    }
}

final class MixTests: XCTestCase {
    func render(_ r: SoundRegisters, gains: BusGains) -> Float {
        var core = SynthCore(sampleRate: 48000)
        var buf = [Float](repeating: 0, count: 4800)
        buf.withUnsafeMutableBufferPointer { core.render(r, master: 1, gains: gains, into: $0.baseAddress!, count: 4800) }
        return buf.map { abs($0) }.max() ?? 0
    }

    func testBusGainSilencesOnlyItsBus() {
        var r = SoundRegisters()
        r.v1 = VoiceRegister(frequency: 500, volume: 1, waveform: .soft, bus: .ambient)
        XCTAssertLessThan(render(r, gains: BusGains(music: 1, effects: 1, ambient: 0)), 1e-3)
        XCTAssertGreaterThan(render(r, gains: BusGains(music: 0, effects: 0, ambient: 1)), 0.05)
    }

    func testUIEffectPlaysThenEnds() {
        var core = SynthCore(sampleRate: 48000)
        core.play(.coin)
        var buf = [Float](repeating: 0, count: 4800)
        buf.withUnsafeMutableBufferPointer { core.render(.silent, master: 1, into: $0.baseAddress!, count: 4800) }
        XCTAssertGreaterThan(buf.map { abs($0) }.max() ?? 0, 0.02)
        XCTAssertTrue(core.isPlayingUI)
        for _ in 0..<10 { buf.withUnsafeMutableBufferPointer { core.render(.silent, master: 1, into: $0.baseAddress!, count: 4800) } }
        XCTAssertFalse(core.isPlayingUI)
    }

    func testLimiterKeepsFullMixInRange() {
        var r = SoundRegisters()
        for i in 0..<4 { r[i] = VoiceRegister(frequency: 110 * Double(i + 1), volume: 1, waveform: .square) }
        var core = SynthCore(sampleRate: 48000)
        core.play(.start)
        var buf = [Float](repeating: 0, count: 9600)
        buf.withUnsafeMutableBufferPointer { core.render(r, master: 1, into: $0.baseAddress!, count: 9600) }
        XCTAssertLessThanOrEqual(buf.map { abs($0) }.max() ?? 0, 1.0)
    }
}

final class QARegressionTests: XCTestCase {
    func host() -> (GameHost, GameHostTests.FakeGame) {
        let d = UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!
        let h = GameHost(descriptor: GameDescriptor(GameHostTests.FakeGame.self), store: HighScoreStore(defaults: d))
        return (h, h.game as! GameHostTests.FakeGame)
    }

    func testCorruptHighScoreElementDoesNotCrash() {
        let d = UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!
        let json = #"[1, "x", null, {"initials":"AAA","score":5,"level":1,"date":0}]"#
        d.set(json.data(using: .utf8), forKey: "arcade.highscores.x")
        let e = HighScoreStore(defaults: d).entries(for: "x")
        XCTAssertEqual(e.map(\.score), [5])
    }

    func testBindingsMigrationFillsEveryMissingButton() {
        let d = UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!
        d.set(#"{"map":{"0":[126,126],"1":[125]}}"#.data(using: .utf8), forKey: "arcade.keybindings")
        let b = KeyBindings.load(from: d)
        XCTAssertEqual(b.keys(for: .up), [126])          // duplicate removed
        XCTAssertEqual(b.keys(for: .pause), [35, 53])
        XCTAssertEqual(b.keys(for: .back), [12, 51])
        XCTAssertEqual(b.keys(for: .coin), [8, 23])
    }

    func testAssignSwapsInsteadOfUnbinding() {
        var b = KeyBindings.defaults
        b.assign(53, to: .pause, slot: 0)                // ESC already in slot 1: swap
        XCTAssertEqual(b.keys(for: .pause), [53, 35])
        b.assign(126, to: .down, slot: 0)                // steal UP arrow: Up gets Down arrow
        XCTAssertEqual(b.keys(for: .down).first, 126)
        XCTAssertTrue(b.keys(for: .up).contains(125))
    }

    func testHeldPadButtonDoesNotRefireAfterScreenChange() {
        let a = InputAccumulator()
        a.setPad([.start])
        XCTAssertTrue(a.nextFrame().wasPressed(.start))
        a.releaseAll()                                   // screen change while A is still held
        a.setPad([.start])
        XCTAssertFalse(a.nextFrame().wasPressed(.start))
        a.setPad([])
        _ = a.nextFrame()
        a.setPad([.start])
        XCTAssertTrue(a.nextFrame().wasPressed(.start))
    }

    func testMashingAtGameOverDoesNotSaveAAA() {
        let (h, g) = host()
        g.pending = [.gameOver(score: 700, level: 1)]
        h.tick(input: InputFrame(held: [.action], pressed: [.action]))
        for _ in 0..<60 { h.tick(input: InputFrame(held: [.action], pressed: [.action])) }
        guard case .enteringInitials = h.state else { return XCTFail("mashing must not confirm") }
        XCTAssertTrue(h.store.entries(for: "fake").isEmpty)
    }

    func testHeldDirectionFromGameplayDoesNotSpin() {
        let (h, g) = host()
        g.pending = [.gameOver(score: 700, level: 1)]
        for _ in 0..<120 { h.tick(input: InputFrame(held: [.up])) }
        guard case let .enteringInitials(_, _, l, _) = h.state else { return XCTFail() }
        XCTAssertEqual(l, [0, 0, 0])
    }

    func testFreePlayRefusesCoins() {
        let (h, _) = host()
        let s = ArcadeSettings(defaults: UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!)
        s.freePlay = true
        h.settings = s
        var fx: [UIEffect] = []
        h.onUIEffect = { fx.append($0) }
        h.insertCoin()
        XCTAssertEqual(h.credits, 0)
        XCTAssertEqual(fx.last, .denied)
    }

    func testBackIgnoredRightAfterGameOver() {
        let (h, g) = host()
        g.pending = [.gameOver(score: 0, level: 1)]
        h.tick(input: .none)
        h.tick(input: InputFrame(held: [.back], pressed: [.back]))
        XCTAssertEqual(h.state, .running)
        for _ in 0..<GameHost.backGraceTicks { h.tick(input: .none) }
        h.tick(input: InputFrame(held: [.back], pressed: [.back]))
        guard case .exiting = h.state else { return XCTFail() }
    }

    func testSettingsClampAndPersist() {
        let d = UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!
        let s = ArcadeSettings(defaults: d)
        s.volume = 7
        XCTAssertEqual(s.volume, 1)
        XCTAssertEqual(ArcadeSettings(defaults: d).volume, 1)
        d.set(Double.nan, forKey: "arcade.scanlines")
        XCTAssertEqual(ArcadeSettings(defaults: d).scanlineStrength, 0.55)
        XCTAssertTrue(ArcadeSettings(defaults: UserDefaults(suiteName: "arcade.qa.\(UUID().uuidString)")!,
                                     systemReduceMotion: true).reducedFlashing)
    }

    func testFontCoversEveryKeyName() {
        for (_, name) in KeyBindings.names {
            for ch in name { XCTAssertTrue(PixelFont.hasGlyph(ch), "missing glyph \(ch) in \(name)") }
        }
        for code in KeyBindings.names.keys { XCTAssertLessThanOrEqual(KeyBindings.shortName(code).count, 4) }
    }
}

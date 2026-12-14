import AppKit
import Metal
import ArcadeKit
import WispChase

/// Headless QA aid: `Arcade --snapshot <dir>` renders representative frames to PNG (3x) and exits.
enum Snapshot {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1])
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fb = Framebuffer(width: WispRenderer.width, height: WispRenderer.height)

        func save(_ name: String) {
            let scale = 3
            let w = fb.width * scale, h = fb.height * scale
            var px = [UInt32](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w { px[y * w + x] = fb.pixels[(y / scale) * fb.width + x / scale] } }
            let data = px.withUnsafeBytes { Data($0) }
            guard let provider = CGDataProvider(data: data as CFData),
                  let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }

        let g = WispChaseGame(context: GameContext(highScore: 12340, seed: 1))
        for _ in 0..<400 { g.update(input: .none) }
        g.render(into: fb); save("01_title")
        for _ in 0..<(WispChaseGame.titleTicks - 400 + 300) { g.update(input: .none) }
        g.render(into: fb); save("02_demo")

        g.startGame()
        for _ in 0..<60 { g.update(input: .none) }
        g.render(into: fb); save("03_intro_player_one")
        for _ in 0..<170 { g.update(input: .none) }
        g.render(into: fb); save("04_ready")
        // Play with the autopilot for a while.
        let sim = g.sim
        var t = 0
        while t < 900 {
            let d = AutoPilot.choose(sim: sim)
            var f = InputFrame()
            if let d { f.held = [[.up, .left, .down, .right][d.rawValue]] }
            g.update(input: f)
            t += 1
            if case .playing = sim.phase {} else if t > 300 { break }
        }
        g.render(into: fb); save("05_playing")
        sim.debugSetPhase(.playing)
        sim.debugStartFright()
        for _ in 0..<20 { sim.tick(input: nil) }
        g.render(into: fb); save("06_frightened")
        while sim.frightTicks > 40 && sim.phase == .playing { sim.tick(input: nil) }
        g.render(into: fb); save("07_fright_flash")
        sim.debugSetPhase(.dying(tick: 40))
        g.render(into: fb); save("08_dying")
        sim.debugSetPhase(.intermission(tick: 120, number: 1))
        g.render(into: fb); save("09_intermission1")
        sim.debugSetPhase(.intermission(tick: 260, number: 2))
        g.render(into: fb); save("10_intermission2")
        sim.debugSetPhase(.levelClear(tick: 70))
        g.render(into: fb); save("11_level_clear_flash")
        sim.debugSetPhase(.gameOver(tick: 10))
        g.render(into: fb); save("12_game_over")

        // Host overlays.
        let d = UserDefaults(suiteName: "arcade.snapshot")!
        d.removePersistentDomain(forName: "arcade.snapshot")
        let store = HighScoreStore(defaults: d)
        for (i, n) in ["ACE", "BOB", "CAT", "DOT"].enumerated() {
            store.submit(HighScoreEntry(initials: n, score: 20000 - i * 3770, level: 4 - i), for: WispChaseGame.info.id)
        }
        let settings = ArcadeSettings(defaults: d)
        let host = GameHost(descriptor: GameDescriptor(WispChaseGame.self), store: store)
        host.settings = settings
        host.startImmediately()
        for _ in 0..<300 { host.tick(input: .none) }
        host.setPaused(true)
        host.tick(input: InputFrame(held: [.down], pressed: [.down]))
        host.tick(input: InputFrame(held: [.down], pressed: [.down]))
        host.render()
        fb.copy(from: host.framebuffer); save("13_paused_menu")

        // Attract pages with credits.
        let g2 = WispChaseGame(context: GameContext(highScore: 20000, seed: 2))
        g2.setHighScoreTable(store.entries(for: WispChaseGame.info.id))
        g2.setCabinet(CabinetStatus(credits: 0, freePlay: false))
        for _ in 0..<500 { g2.update(input: .none) }
        g2.render(into: fb); save("14_title_insert_coin")
        g2.setCabinet(CabinetStatus(credits: 2, freePlay: false))
        g2.update(input: InputFrame(held: [.right], pressed: [.right]))
        for _ in 0..<200 { g2.update(input: .none) }
        g2.render(into: fb); save("15_demo_credits")
        g2.update(input: InputFrame(held: [.right], pressed: [.right]))
        for _ in 0..<200 { g2.update(input: .none) }
        g2.render(into: fb); save("16_hall_of_fame")
        g2.update(input: InputFrame(held: [.right], pressed: [.right]))
        for _ in 0..<60 { g2.update(input: .none) }
        g2.render(into: fb); save("17_how_to_play")

        // Colour-blind palette in play.
        let g3 = WispChaseGame(context: GameContext(highScore: 0, seed: 3))
        g3.setOptions(GameOptions(reducedFlashing: true, colorBlind: true))
        g3.startGame()
        for _ in 0..<(WispSim.introTicks + 200) { g3.update(input: .none) }
        g3.render(into: fb); save("18_colorblind")

        // Initials entry.
        let h2 = GameHost(descriptor: GameDescriptor(WispChaseGame.self), store: store)
        h2.settings = settings
        h2.debugEnterInitials(score: 15000, level: 3)
        h2.tick(input: InputFrame(typed: ["T", "S"]))
        h2.render()
        fb.copy(from: h2.framebuffer); save("19_initials")

        // Full cabinet composite through the real Metal shader (CRT + glow + bezel), and plain.
        if let dev = MTLCreateSystemDefaultDevice(), let r = ScreenRenderer(device: dev, width: fb.width, height: fb.height) {
            g.render(into: fb)
            let sim2 = WispChaseGame(context: GameContext(highScore: 12340, seed: 1))
            sim2.startGame()
            for _ in 0..<(WispSim.introTicks + 400) { sim2.update(input: .none) }
            sim2.render(into: fb)
            func saveRGBA(_ bytes: [UInt8], _ w: Int, _ h: Int, _ name: String) {
                let data = Data(bytes)
                guard let provider = CGDataProvider(data: data as CFData),
                      let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
                else { return }
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            if let b = r.renderOffscreen(fb, size: (1000, 1100), style: ScreenStyle()) { saveRGBA(b, 1000, 1100, "20_cabinet_crt_bezel") }
            if let b = r.renderOffscreen(fb, size: (900, 1000), style: ScreenStyle(crt: false, glow: false, bezel: false, integerScaling: false)) {
                saveRGBA(b, 900, 1000, "21_plain_sharp_fit")
            }
            if let b = r.renderOffscreen(fb, size: (1600, 1000), style: ScreenStyle(crt: true, scanlines: 1, glow: true, bezel: true, integerScaling: true)) {
                saveRGBA(b, 1600, 1000, "22_wide_window")
            }
        }
        exit(0)
    }
}

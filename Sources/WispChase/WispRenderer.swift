import Foundation
import ArcadeKit

/// Draws Wisp Chase into a 224x288 framebuffer.
public final class WispRenderer {
    public static let width = 224
    public static let height = 288
    public static let mazeY = 24  // three HUD rows on top

    public private(set) var bank = SpriteBank()
    public private(set) var options = GameOptions()
    /// Set by the game while the demo runs, for its closing fade.
    public var demoTicksLeft: Int?
    private var calm: Bool { options.reducedFlashing }

    public func apply(_ o: GameOptions) {
        if o.colorBlind != bank.colorBlind { bank = SpriteBank(colorBlind: o.colorBlind) }
        options = o
    }

    /// Blink helper: steady when reduced flashing is on.
    func blinkOn(_ tick: Int, period: Int) -> Bool { calm || (tick / period) % 2 == 0 }

    func chaserColor(_ id: ChaserID) -> Color { Palette.chaser(id, colorBlind: options.colorBlind) }
    private let wallLayer: [UInt32]
    private let wallFlashLayer: [UInt32]
    private let mazeH = Maze.height * Maze.tileSize

    /// Pre-composited static backgrounds (walls + door), copied in one go each frame.
    private let background: Framebuffer
    private let backgroundFlash: Framebuffer

    public init() {
        (wallLayer, wallFlashLayer) = WispRenderer.buildWalls()
        background = Framebuffer(width: WispRenderer.width, height: WispRenderer.height)
        backgroundFlash = Framebuffer(width: WispRenderer.width, height: WispRenderer.height)
        drawWalls(background, flash: false)
        drawWalls(backgroundFlash, flash: true)
    }

    /// Neon outlines: a bright line ~2px inside every wall edge, with a dim glow behind it.
    static func buildWalls() -> ([UInt32], [UInt32]) {
        let w = Maze.width * 8, h = Maze.height * 8
        let maze = Maze()
        func open(_ px: Int, _ py: Int) -> Bool {
            guard py >= 0, py < h else { return false }
            let tx = floorDiv(px, 8), ty = py / 8
            if tx < 0 || tx >= Maze.width { return ty == Maze.tunnelRow }
            let t = maze.tile(tx, ty)
            return t != .wall
        }
        var normal = [UInt32](repeating: 0, count: w * h)
        var flash = [UInt32](repeating: 0, count: w * h)
        let r = 4
        for py in 0..<h {
            for px in 0..<w where !open(px, py) {
                var best = Double.infinity
                for dy in -r...r {
                    for dx in -r...r where open(px + dx, py + dy) {
                        let d = Double(dx * dx + dy * dy).squareRoot()
                        if d < best { best = d }
                    }
                }
                let i = py * w + px
                if best > 2.0 && best <= 3.0 {
                    normal[i] = Palette.wall.raw
                    flash[i] = Palette.wallFlash.raw
                } else if best > 3.0 && best <= 4.0 {
                    normal[i] = Palette.wallGlow.raw
                    flash[i] = Color(hex: 0x6C6880).raw
                }
            }
        }
        return (normal, flash)
    }

    // MARK: - Gameplay screen

    public func draw(sim: WispSim, highScore: Int, fb: Framebuffer, tick: Int, demo: Bool = false,
                     cabinet: CabinetStatus = CabinetStatus(freePlay: true)) {
        if case let .intermission(tk, n) = sim.phase {
            fb.clear()
            drawHUD(score: sim.score, highScore: highScore, fb: fb, tick: tick, blink1UP: false)
            drawIntermission(n, tick: tk, fb: fb)
            drawBottom(sim: sim, fb: fb)
            return
        }

        var flashWalls = false
        if case let .levelClear(tk) = sim.phase, tk >= 60 {
            // Reduced flashing: one steady change instead of strobing.
            flashWalls = calm ? tk >= 60 && tk < 150 : ((tk - 60) / 12) % 2 == 0
        }
        fb.copy(from: flashWalls ? backgroundFlash : background)
        drawHUD(score: sim.score, highScore: highScore, fb: fb, tick: tick, blink1UP: sim.phase == .playing)
        drawDots(sim: sim, fb: fb, tick: tick)

        var showChasers = true
        var showPlayer = true
        var hiddenChaser: ChaserID? = nil
        switch sim.phase {
        case let .ready(t, intro):
            if intro && t > WispSim.readyTicks {
                showChasers = false
                showPlayer = false
                PixelFont.drawCentered("PLAYER ONE", y: WispRenderer.mazeY + 13 * 8 + 0, color: Palette.accent, in: fb)
            }
            PixelFont.drawCentered("READY!", y: WispRenderer.mazeY + 17 * 8, color: Palette.ready, in: fb)
        case let .chaserEaten(_, id, _):
            showPlayer = false
            hiddenChaser = id
        case .dying:
            showChasers = false
            showPlayer = false
        case let .levelClear(tk):
            if tk >= 60 { showChasers = false }
        case .gameOver:
            showChasers = false
            showPlayer = false
            PixelFont.drawCentered("GAME  OVER", y: WispRenderer.mazeY + 17 * 8, color: Palette.gameOver, in: fb)
        default: break
        }

        // Bonus item / popup.
        let bx = WispSim.bonusPos.x - 6, by = WispSim.bonusPos.y + WispRenderer.mazeY - 6
        var isDying = false
        if case .dying = sim.phase { isDying = true }
        if sim.bonusTicks > 0 {
            if !isDying { fb.blit(bank.bonus[sim.spec.bonus.rawValue], x: bx, y: by) }
        } else if sim.bonusPopupTicks > 0 {
            drawPoints(sim.bonusPopupValue, cx: WispSim.bonusPos.x, cy: WispSim.bonusPos.y + WispRenderer.mazeY, fb: fb)
        }

        if showChasers {
            for c in sim.chasers where c.id != hiddenChaser {
                drawChaser(c, sim: sim, fb: fb, tick: tick)
            }
        }
        if case let .chaserEaten(_, id, pts) = sim.phase {
            let c = sim.chaser(id)
            drawPoints(pts, cx: c.m.x, cy: c.m.y + WispRenderer.mazeY, fb: fb)
        }
        if showPlayer {
            drawPlayer(sim.player, anim: sim.playerAnim, fb: fb)
        }
        if case let .dying(tk) = sim.phase {
            drawDeath(tk, x: sim.player.x, y: sim.player.y + WispRenderer.mazeY, dir: sim.player.dir, fb: fb)
        }
        if demo {
            // Bottom HUD strip, so it never covers the bonus item row.
            let y = WispRenderer.mazeY + mazeH + 5
            fb.fillRect(x: 0, y: y - 4, w: fb.width, h: fb.height - y + 4, .black)
            if blinkOn(tick, period: 30) {
                PixelFont.draw(cabinet.canStart ? "PRESS START" : "INSERT COIN", x: 4, y: y, color: Palette.ready, in: fb)
            }
            drawCredit(cabinet, y: y, fb: fb, rightAligned: true)
            PixelFont.drawRight("DEMO", rightX: fb.width, y: 0, color: Palette.door, in: fb)
            // Fade out over the demo's last half second instead of cutting.
            if let left = demoTicksLeft, left < 30 {
                fb.dimRect(x: 0, y: 0, w: fb.width, h: fb.height, factor: Double(left) / 30)
            }
            return
        }
        drawBottom(sim: sim, fb: fb)
    }

    func drawHUD(score: Int, highScore: Int, fb: Framebuffer, tick: Int, blink1UP: Bool) {
        if !blink1UP || blinkOn(tick, period: 16) {
            PixelFont.draw("1UP", x: 24, y: 0, color: Palette.text, in: fb)
        }
        PixelFont.drawCentered("HIGH SCORE", y: 0, color: Palette.text, in: fb)
        PixelFont.drawRight(score == 0 ? "00" : String(score), rightX: 7 * 8, y: 9, color: Palette.text, in: fb)
        if highScore > 0 {
            PixelFont.drawRight(String(highScore), rightX: 17 * 8, y: 9, color: Palette.text, in: fb)
        }
    }

    func drawBottom(sim: WispSim, fb: Framebuffer) {
        let y = WispRenderer.mazeY + mazeH + 1
        let extra = max(0, sim.lives - 1)
        var over = false
        if case .gameOver = sim.phase { over = true }
        if !over {
            for i in 0..<min(extra, 5) { fb.blit(bank.lifeIcon, x: 16 + i * 16, y: y) }
        }
        var x = 224 - 16 - 12
        for item in sim.levelItems.reversed() {
            fb.blit(bank.bonus[item.rawValue], x: x, y: y + 2)
            x -= 14
        }
    }

    func drawWalls(_ fb: Framebuffer, flash: Bool) {
        let layer = flash ? wallFlashLayer : wallLayer
        let w = Maze.width * 8
        for py in 0..<mazeH {
            let dy = py + WispRenderer.mazeY
            for px in 0..<w {
                let c = layer[py * w + px]
                if c != 0 { fb.set(px, dy, Color(raw: c)) }
            }
        }
        if !flash {
            // House door bar.
            fb.fillRect(x: 13 * 8, y: WispRenderer.mazeY + 12 * 8 + 5, w: 16, h: 2, Palette.door)
        }
    }

    func drawDots(sim: WispSim, fb: Framebuffer, tick: Int) {
        let blinkOn: Bool
        switch sim.phase {
        case .playing, .chaserEaten, .caughtFreeze: blinkOn = calm || (tick / 10) % 2 == 0
        default: blinkOn = true
        }
        for y in 0..<Maze.height {
            for x in 0..<Maze.width {
                let t = sim.maze.tile(x, y)
                let px = x * 8, py = y * 8 + WispRenderer.mazeY
                if t == .dot {
                    fb.fillRect(x: px + 3, y: py + 3, w: 2, h: 2, Palette.dot)
                } else if t == .energizer && blinkOn {
                    fb.fillRect(x: px + 1, y: py + 2, w: 6, h: 4, Palette.dot)
                    fb.fillRect(x: px + 2, y: py + 1, w: 4, h: 6, Palette.dot)
                }
            }
        }
    }

    func drawPlayer(_ p: Mover, anim: Int, fb: Framebuffer) {
        let frame = [0, 1, 2, 1][(anim / 3) % 4]
        fb.blit(bank.player[p.dir.rawValue][frame], x: p.x - 8, y: p.y - 8 + WispRenderer.mazeY)
    }

    func drawChaser(_ c: Chaser, sim: WispSim, fb: Framebuffer, tick: Int) {
        let x = c.m.x - 8, y = c.m.y - 8 + WispRenderer.mazeY
        let f = (tick / (calm ? 16 : 8)) % 2
        switch c.state {
        case .eyes, .entering:
            SpriteBank.drawEyes(fb, x: x, y: y, dir: c.m.dir)
        default:
            if c.frightened {
                let white = calm ? sim.frightEnding : sim.frightFlashWhite
                fb.blit(white ? bank.flashBody[f] : bank.frightBody[f], x: x, y: y)
                SpriteBank.drawFrightFace(fb, x: x, y: y, color: white ? Palette.flashFace : Palette.frightFace)
            } else {
                fb.blit(bank.chaserBody[c.id.rawValue][f], x: x, y: y)
                SpriteBank.drawEyes(fb, x: x, y: y, dir: c.m.dir)
                if options.colorBlind { SpriteBank.drawIDPips(fb, x: x, y: y, id: c.id) }
            }
        }
    }

    func drawPoints(_ pts: Int, cx: Int, cy: Int, fb: Framebuffer) {
        let s = String(pts)
        // Compact 4px-wide digits so four digits fit over a sprite.
        let w = s.count * 4
        var x = cx - w / 2
        for ch in s {
            drawSmallDigit(ch, x: x, y: cy - 3, fb: fb)
            x += 4
        }
    }

    private static let smallDigits: [Character: [UInt8]] = [
        "0": [7, 5, 5, 5, 7], "1": [2, 6, 2, 2, 7], "2": [7, 1, 7, 4, 7], "3": [7, 1, 3, 1, 7],
        "4": [5, 5, 7, 1, 1], "5": [7, 4, 7, 1, 7], "6": [7, 4, 7, 5, 7], "7": [7, 1, 1, 2, 2],
        "8": [7, 5, 7, 5, 7], "9": [7, 5, 7, 1, 7],
    ]

    func drawSmallDigit(_ ch: Character, x: Int, y: Int, fb: Framebuffer) {
        guard let g = WispRenderer.smallDigits[ch] else { return }
        for (row, bits) in g.enumerated() {
            for col in 0..<3 where bits & (4 >> col) != 0 { fb.set(x + col, y + row, Palette.popup) }
        }
    }

    func drawDeath(_ tk: Int, x: Int, y: Int, dir: Dir, fb: Framebuffer) {
        let tk = max(0, tk)
        if tk < 24 {
            // Spin in place.
            let order: [Dir] = [.up, .left, .down, .right]
            let d = order[(dir.rawValue + tk / 6) % 4]
            fb.blit(bank.player[d.rawValue][2], x: x - 8, y: y - 8)
        } else if tk < 60 {
            // Collapse, flickering.
            let r = 6.6 - Double(tk - 24) * 0.15
            let c = calm || (tk / 3) % 2 == 0 ? Palette.player : Palette.playerLight
            let ir = Int(r.rounded(.up))
            for dy in -ir...ir {
                for dx in -ir...ir where Double(dx * dx + dy * dy) <= r * r {
                    fb.set(x + dx, y + dy, c)
                }
            }
        } else if tk < 100 {
            // Sparks fly outward and fade.
            let t = Double(tk - 60)
            let rad = 2 + t * 0.45
            let fade = max(0.25, 1 - t / 40)
            for i in 0..<8 {
                let a = Double(i) * Double.pi / 4 + t * 0.02
                let sx = x + Int((cos(a) * rad).rounded()), sy = y + Int((sin(a) * rad).rounded())
                let col = (i % 2 == 0 ? Palette.player : Palette.visorGlow).scaled(fade)
                fb.fillRect(x: sx - 1, y: sy - 1, w: 2, h: 2, col)
            }
        }
    }

    // MARK: - Intermissions (original short scenes)

    func drawIntermission(_ n: Int, tick tk: Int, fb: Framebuffer) {
        let tk = max(0, tk)
        let y = 150
        let f = (tk / (calm ? 16 : 8)) % 2
        let anim = tk
        func player(_ x: Int, _ d: Dir, big: Bool = false) {
            let s = bank.player[d.rawValue][[0, 1, 2, 1][(anim / 3) % 4]]
            if big { fb.blit2x(s, x: x - 16, y: y - 24) } else { fb.blit(s, x: x - 8, y: y - 8) }
        }
        func chaser(_ id: ChaserID, _ x: Int, _ d: Dir, fright: Bool = false) {
            if fright {
                fb.blit(bank.frightBody[f], x: x - 8, y: y - 8)
                SpriteBank.drawFrightFace(fb, x: x - 8, y: y - 8, color: Palette.frightFace)
            } else {
                fb.blit(bank.chaserBody[id.rawValue][f], x: x - 8, y: y - 8)
                SpriteBank.drawEyes(fb, x: x - 8, y: y - 8, dir: d)
                if options.colorBlind { SpriteBank.drawIDPips(fb, x: x - 8, y: y - 8, id: id) }
            }
        }
        switch n {
        case 1:
            if tk < 200 {
                let px = 250 - Int(Double(tk) * 1.5)
                player(px, .left)
                chaser(.ember, px + 30, .left)
            } else {
                let t = tk - 200
                let cx = -20 + Int(Double(t) * 1.2)
                chaser(.ember, cx, .right, fright: true)
                player(cx - 40, .right, big: true)
            }
        case 2:
            if tk < 210 {
                let px = 250 - Int(Double(tk) * 1.5)
                player(px, .left)
                for (i, id) in ChaserID.allCases.enumerated() { chaser(id, px + 28 + i * 18, .left) }
            } else {
                let t = tk - 210
                let px = -30 + Int(Double(t) * 1.4)
                for (i, id) in ChaserID.allCases.enumerated() { chaser(id, px + 30 + i * 18, .right, fright: true) }
                player(px, .right)
            }
        default:
            if tk < 170 {
                let px = 250 - Int(Double(tk) * 1.5)
                player(px, .left)
                chaser(.ember, px + 30, .left)
            } else if tk < 260 {
                // Ember sputters out in the middle of the screen.
                let ex = 250 - Int(170 * 1.5) + 30
                if calm ? tk < 215 : (tk / 4) % 2 == 0 { chaser(.ember, ex, .left) } else { SpriteBank.drawEyes(fb, x: ex - 8, y: y - 8, dir: .up) }
            } else {
                let t = tk - 260
                let ex = 250 - Int(170 * 1.5) + 30 + Int(Double(t) * 1.8)
                SpriteBank.drawEyes(fb, x: ex - 8, y: y - 8 - t / 6, dir: .right)
            }
        }
    }

    // MARK: - Attract title screen

    /// "CREDIT n" / "FREE PLAY" in the bottom row, the way cabinets show it.
    func drawCredit(_ c: CabinetStatus, y: Int = 280, fb: Framebuffer, rightAligned: Bool = false) {
        let t = c.freePlay ? "FREE PLAY" : "CREDIT \(c.credits)"
        if rightAligned { PixelFont.drawRight(t, rightX: fb.width - 4, y: y, color: Palette.text, in: fb) }
        else { PixelFont.draw(t, x: 16, y: y, color: Palette.text, in: fb) }
    }

    /// Start / coin prompt shared by the attract pages.
    func drawPrompt(_ c: CabinetStatus, tick: Int, y: Int, fb: Framebuffer) {
        let keys = KeyBindings.active
        if c.canStart {
            if blinkOn(tick, period: 30) { PixelFont.drawCentered("PRESS START", y: y, color: Palette.ready, in: fb) }
            PixelFont.drawCentered("\(keys.shortLabel(.start)) OR A BUTTON", y: y + 11, color: Palette.door, in: fb)
        } else {
            if blinkOn(tick, period: 30) { PixelFont.drawCentered("INSERT COIN", y: y, color: Palette.ready, in: fb) }
            PixelFont.drawCentered("\(keys.shortLabel(.coin)) OR Y: ADD CREDIT", y: y + 11, color: Palette.door, in: fb)
        }
    }

    public func drawTitle(fb: Framebuffer, tick: Int, highScore: Int, cabinet: CabinetStatus = CabinetStatus(freePlay: true)) {
        fb.clear()
        drawHUD(score: 0, highScore: highScore, fb: fb, tick: tick, blink1UP: false)
        let title = "WISP CHASE"
        PixelFont.drawScaled(title, x: (224 - title.count * 16) / 2, y: 34, scale: 2, color: Palette.accent, in: fb)
        // Decorative underline in the wall colour, drawn in from the centre.
        let half = min(80, tick * 4)
        fb.fillRect(x: 112 - half, y: 54, w: half * 2, h: 1, Palette.wall)
        if tick > 20 { PixelFont.drawCentered("- THE CHASERS -", y: 66, color: Palette.text, in: fb) }
        for (i, id) in ChaserID.allCases.enumerated() {
            let appear = 40 + i * 45
            guard tick > appear else { continue }
            let y = 84 + i * 22
            // Each chaser glides in from the left.
            let slide = max(0, 24 - (tick - appear) * 2)
            fb.blit(bank.chaserBody[id.rawValue][(tick / (calm ? 16 : 8)) % 2], x: 24 - slide, y: y - 4)
            SpriteBank.drawEyes(fb, x: 24 - slide, y: y - 4, dir: .right)
            if options.colorBlind { SpriteBank.drawIDPips(fb, x: 24 - slide, y: y - 4, id: id) }
            if tick > appear + 15 {
                PixelFont.draw(id.role, x: 48, y: y, color: chaserColor(id), in: fb)
            }
            if tick > appear + 30 {
                PixelFont.drawRight("\"" + id.name + "\"", rightX: 208, y: y, color: chaserColor(id), in: fb)
            }
        }
        if tick > 240 {
            fb.fillRect(x: 83, y: 179, w: 2, h: 2, Palette.dot)
            PixelFont.draw("10 PTS", x: 96, y: 176, color: Palette.text, in: fb)
            if blinkOn(tick, period: 10) {
                fb.fillRect(x: 81, y: 192, w: 6, h: 4, Palette.dot)
                fb.fillRect(x: 82, y: 191, w: 4, h: 6, Palette.dot)
            }
            PixelFont.draw("50 PTS", x: 96, y: 190, color: Palette.text, in: fb)
        }
        drawPrompt(cabinet, tick: tick, y: 214, fb: fb)
        PixelFont.drawCentered("EXTRA LIFE AT 10000", y: 242, color: Palette.door, in: fb)
        PixelFont.drawCentered("AN ORIGINAL ARCADE GAME", y: 258, color: Palette.wall, in: fb)
        drawCredit(cabinet, fb: fb)
    }

    // MARK: - Attract: hall of fame

    public func drawScores(fb: Framebuffer, tick: Int, highScore: Int, table: [HighScoreEntry], cabinet: CabinetStatus) {
        fb.clear()
        drawHUD(score: 0, highScore: highScore, fb: fb, tick: tick, blink1UP: false)
        PixelFont.drawCentered("HALL OF FAME", y: 34, color: Palette.accent, in: fb)
        fb.fillRect(x: 40, y: 45, w: 144, h: 1, Palette.wall)
        PixelFont.draw("RANK", x: 16, y: 54, color: Palette.door, in: fb)
        PixelFont.draw("SCORE", x: 88, y: 54, color: Palette.door, in: fb)
        PixelFont.draw("NAME", x: 168, y: 54, color: Palette.door, in: fb)
        let colors = ChaserID.allCases.map { chaserColor($0) } + [Palette.accent]
        for i in 0..<10 {
            // Rows appear one after another.
            guard tick > i * 8 else { break }
            let y = 70 + i * 14
            let c = i < table.count ? colors[i % colors.count] : Palette.wallGlow.scaled(2.2)
            PixelFont.draw(GameHost.ordinalLabel(i + 1), x: 16, y: y, color: c, in: fb)
            if i < table.count {
                PixelFont.drawRight(String(table[i].score), rightX: 136, y: y, color: c, in: fb)
                PixelFont.draw(table[i].initials, x: 168, y: y, color: c, in: fb)
            } else {
                PixelFont.drawRight("-----", rightX: 136, y: y, color: c, in: fb)
                PixelFont.draw("---", x: 168, y: y, color: c, in: fb)
            }
        }
        drawPrompt(cabinet, tick: tick, y: 220, fb: fb)
        PixelFont.drawCentered("LEFT/RIGHT: MORE PAGES", y: 256, color: Palette.door, in: fb)
        drawCredit(cabinet, fb: fb)
    }

    // MARK: - Attract: how to play (shows the player's own key bindings)

    public func drawHowTo(fb: Framebuffer, tick: Int, highScore: Int, cabinet: CabinetStatus) {
        fb.clear()
        drawHUD(score: 0, highScore: highScore, fb: fb, tick: tick, blink1UP: false)
        PixelFont.drawCentered("HOW TO PLAY", y: 34, color: Palette.accent, in: fb)
        fb.fillRect(x: 40, y: 45, w: 144, h: 1, Palette.wall)
        let k = KeyBindings.active
        func keys(_ b: Button) -> String {
            let names = k.keys(for: b).map { KeyBindings.keyName($0) }
            return names.isEmpty ? "-" : names.joined(separator: " ")
        }
        let rows: [(String, Button)] = [("UP", .up), ("DOWN", .down), ("LEFT", .left), ("RIGHT", .right),
                                        ("START", .start), ("PAUSE", .pause), ("COIN", .coin), ("EXIT", .back)]
        for (i, (label, b)) in rows.enumerated() {
            let y = 54 + i * 11
            PixelFont.draw(label, x: 16, y: y, color: Palette.door, in: fb)
            PixelFont.draw(String(keys(b).prefix(16)), x: 80, y: y, color: Palette.text, in: fb)
        }
        PixelFont.drawCentered("PAD: STICK OR D-PAD", y: 146, color: Palette.text, in: fb)
        PixelFont.drawCentered("A START  Y COIN  MENU PAUSE", y: 157, color: Palette.text, in: fb)
        PixelFont.drawCentered("EAT EVERY DOT TO ADVANCE.", y: 176, color: Palette.ready, in: fb)
        PixelFont.drawCentered("ENERGIZERS LET YOU HUNT", y: 187, color: Palette.ready, in: fb)
        PixelFont.drawCentered("THE CHASERS: 200-1600 PTS.", y: 198, color: Palette.ready, in: fb)
        drawPrompt(cabinet, tick: tick, y: 220, fb: fb)
        PixelFont.drawCentered("LEFT/RIGHT: MORE PAGES", y: 256, color: Palette.door, in: fb)
        drawCredit(cabinet, fb: fb)
    }
}

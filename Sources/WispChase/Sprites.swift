import Foundation
import ArcadeKit

/// Palette and procedurally generated sprites (all original pixel art, generated at load time).
public enum Palette {
    public static let wall = Color(hex: 0x6A48FF)
    public static let wallGlow = Color(hex: 0x24145E)
    public static let wallFlash = Color(hex: 0xF4F0FF)
    public static let door = Color(hex: 0xFF8AD8)
    public static let dot = Color(hex: 0xFFD6A8)
    public static let player = Color(hex: 0x2EE6D6)
    public static let playerShade = Color(hex: 0x15948C)
    public static let playerLight = Color(hex: 0xD8FFFA)
    public static let visor = Color(hex: 0x0A2A36)
    public static let visorGlow = Color(hex: 0xFF5A7A)
    public static let eyeWhite = Color(hex: 0xF4F4FF)
    public static let pupil = Color(hex: 0x14001E)
    public static let brow = Color(hex: 0x2A0A20)
    public static let frightBody = Color(hex: 0x8F7BFF)
    public static let frightFace = Color(hex: 0xFFE0F0)
    public static let flashBody = Color(hex: 0xF4F4FF)
    public static let flashFace = Color(hex: 0xFF3050)
    public static let text = Color(hex: 0xF4F4FF)
    public static let accent = Color(hex: 0x2EE6D6)
    public static let ready = Color(hex: 0xFFE14A)
    public static let gameOver = Color(hex: 0xFF4040)
    public static let popup = Color(hex: 0x40E0FF)

    /// Colour-blind-friendly alternatives (distinct hue *and* brightness; Okabe-Ito based).
    public static let frightBodyCB = Color(hex: 0x6C80FF)
    public static func chaser(_ id: ChaserID, colorBlind: Bool) -> Color {
        guard colorBlind else { return chaser(id) }
        switch id {
        case .ember: return Color(hex: 0xD55E00)   // vermillion
        case .hex: return Color(hex: 0xAA4499)     // purple (darker, so it never meets sky blue)
        case .volt: return Color(hex: 0xF0E442)    // yellow
        case .drift: return Color(hex: 0x56B4E9)   // sky blue
        }
    }

    public static func chaser(_ id: ChaserID) -> Color {
        switch id {
        case .ember: return Color(hex: 0xFF4A2A)
        case .hex: return Color(hex: 0xE048F0)
        case .volt: return Color(hex: 0x8CF040)
        case .drift: return Color(hex: 0xFFB020)
        }
    }

    static func lighter(_ c: Color) -> Color {
        Color(r: UInt8(min(255, Int(c.r) + 90)), g: UInt8(min(255, Int(c.g) + 90)), b: UInt8(min(255, Int(c.b) + 90)))
    }
}

public final class SpriteBank {
    /// player[dir][frame] (3 visor frames).
    public let player: [[Sprite]]
    /// chaser body frames (2 flame frames) per chaser id.
    public let chaserBody: [[Sprite]]
    public let frightBody: [Sprite]
    public let flashBody: [Sprite]
    public let lifeIcon: Sprite
    public let bonus: [Sprite]

    public let colorBlind: Bool

    public init(colorBlind: Bool = false) {
        self.colorBlind = colorBlind
        var p: [[Sprite]] = []
        for d in Dir.allCases {
            p.append((0..<3).map { SpriteBank.makePlayer(dir: d, frame: $0) })
        }
        player = p
        chaserBody = ChaserID.allCases.map { id in
            let c = Palette.chaser(id, colorBlind: colorBlind)
            return (0..<2).map { SpriteBank.makeFlame(body: c, tip: Palette.lighter(c), frame: $0) }
        }
        frightBody = (0..<2).map {
            colorBlind ? SpriteBank.makeFlame(body: Palette.frightBodyCB, tip: Color(hex: 0xC8D0FF), frame: $0)
                : SpriteBank.makeFlame(body: Palette.frightBody, tip: Color(hex: 0xC8BCFF), frame: $0)
        }
        flashBody = (0..<2).map { SpriteBank.makeFlame(body: Palette.flashBody, tip: Color(hex: 0xFFFFFF), frame: $0) }
        lifeIcon = SpriteBank.makePlayer(dir: .left, frame: 1)
        bonus = BonusItem.allCases.map { SpriteBank.makeBonus($0) }
    }

    // MARK: Player "Orb": a round droid with a sliding visor slit that opens as it munches.

    static func makePlayer(dir: Dir, frame: Int) -> Sprite {
        var s = Sprite(width: 16, height: 16)
        let cx = 7.5, cy = 7.5, r = 6.6
        for y in 0..<16 {
            for x in 0..<16 {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let d = (dx * dx + dy * dy).squareRoot()
                if d <= r {
                    // Simple shading: darker toward the lower-right rim.
                    let shade = (dx + dy) / (2 * r)
                    s.set(x, y, d > r - 1.2 && shade > 0.15 ? Palette.playerShade : Palette.player)
                }
            }
        }
        // Visor slit, drawn for facing right then rotated.
        let open = [1, 3, 5][frame]
        var visor = Sprite(width: 16, height: 16)
        let y0 = 8 - (open + 1) / 2
        for y in y0..<(y0 + open) {
            for x in 8...14 {
                let dx = Double(x) - cx, dy = Double(y) - cy
                if (dx * dx + dy * dy).squareRoot() <= r + 0.3 { visor.set(x, y, Palette.visor) }
            }
        }
        // A glowing sensor dot inside the visor.
        if open >= 3 { visor.set(11, 7, Palette.visorGlow); visor.set(11, 8, Palette.visorGlow) }
        else { visor.set(11, y0, Palette.visorGlow) }
        let rotated = rotate(visor, to: dir)
        for i in 0..<rotated.pixels.count where rotated.pixels[i] >> 24 != 0 { s.pixels[i] = rotated.pixels[i] }
        // Highlight (not rotated: light comes from the top-left).
        s.set(4, 4, Palette.playerLight); s.set(5, 4, Palette.playerLight); s.set(4, 5, Palette.playerLight)
        return s
    }

    static func rotate(_ s: Sprite, to dir: Dir) -> Sprite {
        var o = Sprite(width: s.width, height: s.height)
        let n = s.width - 1
        for y in 0..<s.height {
            for x in 0..<s.width {
                let c = s.get(x, y)
                switch dir {
                case .right: o.set(x, y, c)
                case .left: o.set(n - x, y, c)
                case .up: o.set(y, n - x, c)
                case .down: o.set(y, x, c)
                }
            }
        }
        return o
    }

    // MARK: Chaser "wisp": a flame-like spirit with a pointed crown and flickering tongues.

    static func makeFlame(body: Color, tip: Color, frame: Int) -> Sprite {
        var s = Sprite(width: 16, height: 16)
        // Half-widths per row (centre between columns 7 and 8).
        let halfW: [Double] = [0, 1.0, 2.0, 3.0, 4.0, 5.0, 5.8, 6.4, 6.8, 7.0, 7.0, 7.0, 7.0, 0, 0, 0]
        for y in 1...12 {
            let w = halfW[y]
            for x in 0..<16 {
                let dx = abs(Double(x) - 7.5)
                if dx <= w { s.set(x, y, body) }
            }
        }
        // Crown flick: the tip leans left/right with the frame.
        s.set(frame == 0 ? 7 : 8, 0, tip)
        // Tongues along the bottom (3 rows), alternating heights per frame.
        let heights = frame == 0 ? [3, 2, 1, 2, 3, 2, 1, 2] : [1, 2, 3, 2, 1, 2, 3, 2]
        for i in 0..<8 {
            let h = heights[i]
            for k in 0..<h {
                for x in (i * 2)...(i * 2 + 1) where x >= 1 && x <= 14 {
                    s.set(x, 13 + k, k == h - 1 ? tip : body)
                }
            }
        }
        return s
    }

    /// Wisp eyes: narrow glowing slits with dark pupils under a slanted brow
    /// (also drawn alone for an eaten wisp returning home).
    public static func drawEyes(_ fb: Framebuffer, x: Int, y: Int, dir: Dir) {
        let (px, py): (Int, Int)
        switch dir {
        case .left: (px, py) = (0, 1)
        case .right: (px, py) = (1, 1)
        case .up: (px, py) = (0, 0)
        case .down: (px, py) = (1, 2)
        }
        for (i, ex) in [4, 9].enumerated() {
            fb.fillRect(x: x + ex, y: y + 6, w: 3, h: 4, Palette.eyeWhite)
            fb.fillRect(x: x + ex + px, y: y + 6 + py, w: 2, h: 2, Palette.pupil)
            // Brow slants toward the centre.
            let inner = i == 0 ? ex + 2 : ex
            let outer = i == 0 ? ex : ex + 2
            fb.set(x + outer, y + 5, Palette.brow)
            fb.set(x + (ex + 1), y + 5, Palette.brow)
            fb.set(x + inner, y + 6, Palette.brow)
        }
    }

    /// Colour-blind shape cue: 1-4 dark pips below the eyes identify each chaser without colour.
    public static func drawIDPips(_ fb: Framebuffer, x: Int, y: Int, id: ChaserID) {
        let n = id.rawValue + 1
        let w = n * 3 - 1
        let x0 = x + 8 - w / 2
        for i in 0..<n { fb.fillRect(x: x0 + i * 3, y: y + 11, w: 2, h: 2, Palette.pupil) }
    }

    /// Frightened face: two small dots and a zig-zag mouth.
    public static func drawFrightFace(_ fb: Framebuffer, x: Int, y: Int, color: Color) {
        fb.fillRect(x: x + 5, y: y + 6, w: 2, h: 2, color)
        fb.fillRect(x: x + 9, y: y + 6, w: 2, h: 2, color)
        let zig = [0, 1, 0, 1, 0, 1, 0, 1, 0, 1]
        for i in 0..<10 { fb.set(x + 3 + i, y + 10 + zig[i], color) }
    }

    // MARK: Bonus items (original icons).

    static func makeBonus(_ b: BonusItem) -> Sprite {
        let rows: [String]
        var pal: [Character: Color] = [:]
        switch b {
        case .chip:
            rows = [
                "  w w w w   ",
                " gggggggggg ",
                "wgkkkkkkkkgw",
                " gkcccccckg ",
                "wgkcyyyyckgw",
                " gkcyccyckg ",
                "wgkcyyyyckgw",
                " gkcccccckg ",
                "wgkkkkkkkkgw",
                " gggggggggg ",
                "  w w w w   ",
            ]
            pal = ["w": Color(hex: 0xD0D0D0), "g": Color(hex: 0x505860), "k": Color(hex: 0x202428),
                   "c": Color(hex: 0x38D070), "y": Color(hex: 0xFFE060)]
        case .battery:
            rows = [
                "    kkkk    ",
                "  wwwwwwww  ",
                "  wggggggw  ",
                "  wggggggw  ",
                "  wggyyggw  ",
                "  wgyyyygw  ",
                "  wggyyggw  ",
                "  wrrrrrrw  ",
                "  wrrrrrrw  ",
                "  wrrrrrrw  ",
                "  wwwwwwww  ",
            ]
            pal = ["w": Color(hex: 0xE8E8F0), "k": Color(hex: 0xA0A0B0), "g": Color(hex: 0x30C060),
                   "y": Color(hex: 0xFFF080), "r": Color(hex: 0x208040)]
        case .gear:
            rows = [
                "    oo  oo  ",
                "   oooooooo ",
                "  oooooooooo",
                " ooookkkoooo",
                "  oookkkkoo ",
                " oookk  kooo",
                " oookk  kooo",
                "  oookkkkoo ",
                " ooookkkoooo",
                "  oooooooooo",
                "   oooooooo ",
                "    oo  oo  ",
            ]
            pal = ["o": Color(hex: 0xC0C8D8), "k": Color(hex: 0x707888)]
        case .crystal:
            rows = [
                "     ww     ",
                "    wccc    ",
                "   wcccbb   ",
                "  wccccbbb  ",
                " wcccccbbbb ",
                " ccccccbbbb ",
                "  cccccbbb  ",
                "   ccccbb   ",
                "    cccb    ",
                "     cb     ",
            ]
            pal = ["w": Color(hex: 0xFFFFFF), "c": Color(hex: 0x50E8FF), "b": Color(hex: 0x2090D0)]
        case .rocket:
            rows = [
                "     ww     ",
                "    wrrw    ",
                "    wwww    ",
                "    wbbw    ",
                "    wbbw    ",
                "    wwww    ",
                "   rwwwwr   ",
                "  rrwwwwrr  ",
                "  rr yy rr  ",
                "     oo     ",
                "     o      ",
            ]
            pal = ["w": Color(hex: 0xF0F0F0), "r": Color(hex: 0xFF4040), "b": Color(hex: 0x40A0FF),
                   "y": Color(hex: 0xFFE040), "o": Color(hex: 0xFF8020)]
        case .star:
            rows = [
                "     yy     ",
                "     yy     ",
                "    yyyy    ",
                "yyyyyyyyyyyy",
                " yyyyyyyyyy ",
                "  yyyyyyyy  ",
                "  yyyyyyyy  ",
                " yyyy  yyyy ",
                " yyy    yyy ",
                " yy      yy ",
            ]
            pal = ["y": Color(hex: 0xFFE040)]
        case .crown:
            rows = [
                "y    y    y ",
                "yy  yyy  yy ",
                "yyy yyy yyy ",
                "yyyyyyyyyyy ",
                "yyryyyyyryy ",
                "yyyyybyyyyy ",
                "yyyyyyyyyyy ",
                "ooooooooooo ",
            ]
            pal = ["y": Color(hex: 0xFFD030), "r": Color(hex: 0xFF3060), "b": Color(hex: 0x40A0FF),
                   "o": Color(hex: 0xC08010)]
        case .trophy:
            rows = [
                "yyyyyyyyyyyy",
                "y yyyyyyyy y",
                "y yyyyyyyy y",
                " yyyyyyyyyy ",
                "  yyyyyyyy  ",
                "   yyyyyy   ",
                "    yyyy    ",
                "     yy     ",
                "     yy     ",
                "   oooooo   ",
                "  oooooooo  ",
            ]
            pal = ["y": Color(hex: 0xFFC830), "o": Color(hex: 0xA06818)]
        }
        return Sprite(rows: rows, palette: pal)
    }
}

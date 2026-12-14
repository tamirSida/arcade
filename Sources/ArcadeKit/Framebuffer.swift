import Foundation

/// RGBA8 colour packed as 0xAABBGGRR in memory order R,G,B,A (little endian UInt32).
public struct Color: Equatable, Hashable, Sendable {
    public var raw: UInt32
    public init(raw: UInt32) { self.raw = raw }
    /// Create from 0xRRGGBB.
    public init(hex: UInt32, alpha: UInt8 = 255) {
        let r = (hex >> 16) & 0xFF, g = (hex >> 8) & 0xFF, b = hex & 0xFF
        raw = r | (g << 8) | (b << 16) | (UInt32(alpha) << 24)
    }
    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        raw = UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
    }
    public var r: UInt8 { UInt8(raw & 0xFF) }
    public var g: UInt8 { UInt8((raw >> 8) & 0xFF) }
    public var b: UInt8 { UInt8((raw >> 16) & 0xFF) }
    public var a: UInt8 { UInt8((raw >> 24) & 0xFF) }

    public func scaled(_ f: Double) -> Color {
        func s(_ v: UInt8) -> UInt8 { UInt8(max(0, min(255, Double(v) * f))) }
        return Color(r: s(r), g: s(g), b: s(b), a: a)
    }

    public static let black = Color(hex: 0x000000)
    public static let white = Color(hex: 0xFFFFFF)
    public static let clear = Color(raw: 0)
}

/// A fixed-size software framebuffer. Games draw into it at native arcade resolution;
/// the host uploads it to a GPU texture and scales it with integer factors.
public final class Framebuffer {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [UInt32]

    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        pixels = Array(repeating: Color.black.raw, count: width * height)
    }

    @inline(__always) public func set(_ x: Int, _ y: Int, _ c: Color) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        pixels[y * width + x] = c.raw
    }

    @inline(__always) public func get(_ x: Int, _ y: Int) -> Color {
        guard x >= 0, y >= 0, x < width, y < height else { return .black }
        return Color(raw: pixels[y * width + x])
    }

    public func clear(_ c: Color = .black) {
        let raw = c.raw
        pixels.withUnsafeMutableBufferPointer { buf in
            for i in 0..<buf.count { buf[i] = raw }
        }
    }

    public func fillRect(x: Int, y: Int, w: Int, h: Int, _ c: Color) {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + w), y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        let raw = c.raw
        pixels.withUnsafeMutableBufferPointer { buf in
            for yy in y0..<y1 {
                let row = yy * width
                for xx in x0..<x1 { buf[row + xx] = raw }
            }
        }
    }

    /// Darken a rectangle (used for overlays).
    public func dimRect(x: Int, y: Int, w: Int, h: Int, factor: Double) {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + w), y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        let f = UInt32(max(0, min(1, factor)) * 256)
        pixels.withUnsafeMutableBufferPointer { buf in
            for yy in y0..<y1 {
                for xx in x0..<x1 {
                    let p = buf[yy * width + xx]
                    let r = ((p & 0xFF) * f) >> 8, g = (((p >> 8) & 0xFF) * f) >> 8, b = (((p >> 16) & 0xFF) * f) >> 8
                    buf[yy * width + xx] = r | (g << 8) | (b << 16) | (p & 0xFF00_0000)
                }
            }
        }
    }

    /// Copy a whole framebuffer of identical size (fast path for cached backgrounds).
    public func copy(from other: Framebuffer) {
        precondition(other.width == width && other.height == height)
        pixels = other.pixels
    }

    /// Blit a sprite; pixels with alpha 0 are transparent.
    public func blit(_ s: Sprite, x: Int, y: Int, flipX: Bool = false, tint: Color? = nil) {
        for sy in 0..<s.height {
            let dy = y + sy
            if dy < 0 || dy >= height { continue }
            for sx in 0..<s.width {
                let px = s.pixels[sy * s.width + (flipX ? (s.width - 1 - sx) : sx)]
                if px >> 24 == 0 { continue }
                let dx = x + sx
                if dx < 0 || dx >= width { continue }
                pixels[dy * width + dx] = tint?.raw ?? px
            }
        }
    }

    /// Blit at 2x scale (for intermission "giant" characters).
    public func blit2x(_ s: Sprite, x: Int, y: Int) {
        for sy in 0..<s.height {
            for sx in 0..<s.width {
                let px = s.pixels[sy * s.width + sx]
                if px >> 24 == 0 { continue }
                fillRect(x: x + sx * 2, y: y + sy * 2, w: 2, h: 2, Color(raw: px))
            }
        }
    }

    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try pixels.withUnsafeBytes(body)
    }
}

/// A small RGBA image produced procedurally at load time.
public struct Sprite: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt32]

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: 0, count: width * height)
    }

    /// Build from rows of characters mapped through a palette (' ' / '.' = transparent).
    public init(rows: [String], palette: [Character: Color]) {
        height = rows.count
        width = rows.map { $0.count }.max() ?? 0
        pixels = Array(repeating: 0, count: width * height)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() {
                if let c = palette[ch] { pixels[y * width + x] = c.raw }
            }
        }
    }

    public mutating func set(_ x: Int, _ y: Int, _ c: Color) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        pixels[y * width + x] = c.raw
    }

    public func get(_ x: Int, _ y: Int) -> Color {
        guard x >= 0, y >= 0, x < width, y < height else { return .clear }
        return Color(raw: pixels[y * width + x])
    }

    public var opaquePixelCount: Int { pixels.reduce(0) { $0 + ($1 >> 24 != 0 ? 1 : 0) } }
}

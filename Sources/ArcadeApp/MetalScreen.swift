import AppKit
import MetalKit
import QuartzCore
import ArcadeKit

/// Display options for the cabinet screen.
struct ScreenStyle: Equatable {
    var crt = true
    var scanlines = 0.55
    var glow = true
    var bezel = true
    var integerScaling = true
}

/// Composites a game framebuffer onto a Metal drawable: pixel-exact integer scaling (or
/// distortion-free "sharp bilinear" at any size), optional CRT scanlines / aperture mask,
/// a soft phosphor glow and a cabinet bezel lit by the screen. Used live and for snapshots.
final class ScreenRenderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let textures: [MTLTexture]
    private var textureIndex = 0
    private var needsMips = false
    private(set) var hasFrame = false
    let srcWidth: Int, srcHeight: Int
    let pixelFormat: MTLPixelFormat

    struct Uniforms {
        var srcSize: SIMD2<Float>
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var dst: SIMD2<Float>
        var scale: Float
        var crt: Float
        var scan: Float
        var glow: Float
        var bezel: Float
        var sharp: Float
    }

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 pos [[position]]; };
    struct Uniforms {
        float2 srcSize; float2 origin; float2 size; float2 dst;
        float scale; float crt; float scan; float glow; float bezel; float sharp;
    };
    vertex VOut vmain(uint vid [[vertex_id]]) {
        float2 p[4] = { float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1) };
        VOut o; o.pos = float4(p[vid], 0, 1); return o;
    }
    fragment float4 fmain(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]], constant Uniforms& u [[buffer(0)]]) {
        constexpr sampler sn(filter::nearest, address::clamp_to_edge);
        constexpr sampler sl(filter::linear, mip_filter::linear, address::clamp_to_edge);
        float2 px = in.pos.xy;
        float2 uv = (px - u.origin) / u.size;
        if (any(uv < 0.0) || any(uv > 1.0)) {
            if (u.bezel < 0.5) return float4(0, 0, 0, 1);
            // Cabinet bezel: dark plastic, a bevel hugging the glass, lit by the picture.
            float2 q = max(max(u.origin - px, px - (u.origin + u.size)), 0.0);
            float d = length(q);
            float unit = max(u.scale, 1.0);
            float3 plastic = float3(0.030, 0.027, 0.040) * (0.75 + 0.5 * (1.0 - px.y / u.dst.y));
            float bevel = 1.0 - smoothstep(0.0, unit * 5.0, d);
            float lip = smoothstep(unit * 1.0, unit * 2.0, d) * (1.0 - smoothstep(unit * 2.0, unit * 3.5, d));
            float3 c = plastic + float3(0.035, 0.032, 0.05) * bevel + float3(0.06, 0.05, 0.10) * lip;
            float2 cuv = clamp(uv, 0.0, 1.0);
            float3 spill = tex.sample(sl, cuv, level(4.0)).rgb * 0.6 + tex.sample(sl, cuv, level(2.0)).rgb * 0.4;
            c += spill * 0.55 * exp(-d / (unit * 9.0)) * (u.glow > 0.5 ? 1.0 : 0.45);
            return float4(c, 1);
        }
        float3 c;
        if (u.sharp > 0.5) {
            // Sharp bilinear: nearest-neighbour inside each source pixel, a one-output-pixel
            // blend at its edges, so non-integer scales stay crisp without uneven pixels.
            float2 texel = uv * u.srcSize;
            float2 fl = floor(texel);
            float2 s = texel - fl - 0.5;
            float2 range = max(0.5 - 0.5 / u.scale, 0.0);
            float2 f = (s - clamp(s, -range, range)) * max(u.scale, 1.0) + 0.5;
            c = tex.sample(sl, (fl + f) / u.srcSize, level(0.0)).rgb;
        } else {
            c = tex.sample(sn, uv).rgb;
        }
        if (u.crt > 0.5 && u.scale >= 2.0) {
            // Scanlines: darken the gap between source rows (strength adjustable).
            // Symmetric profile: bright mid-row, dark gap centred on the row boundary.
            float fy = fract(uv.y * u.srcSize.y);
            float line = 1.0 - smoothstep(0.25, 0.5, abs(fy - 0.5));
            line = mix(line, line * line, step(u.scale, 2.5)); // keep lines visible at 2x
            float lum = dot(c, float3(0.3, 0.59, 0.11));
            // Bright pixels bloom across the gap, as real phosphor does.
            float k = u.scan * (1.0 - 0.45 * lum);
            c *= (1.0 - k) + k * line;
            // Faint aperture-grille column tint.
            float fx = fract(px.x / 3.0);
            float3 mask = fx < 0.333 ? float3(1.05, 0.97, 0.97) : (fx < 0.666 ? float3(0.97, 1.05, 0.97) : float3(0.97, 0.97, 1.05));
            c *= mask * (1.0 + 0.25 * u.scan);
            float2 d = uv - 0.5;
            c *= 1.0 - dot(d, d) * 0.3;
        }
        if (u.glow > 0.5) {
            float3 b = tex.sample(sl, uv, level(1.5)).rgb * 0.55 + tex.sample(sl, uv, level(3.0)).rgb * 0.45;
            c += b * b * 0.35;
        }
        return float4(min(c, 1.0), 1.0);
    }
    """

    init?(device dev: MTLDevice, width: Int, height: Int, pixelFormat: MTLPixelFormat = .bgra8Unorm) {
        guard let q = dev.makeCommandQueue() else { return nil }
        device = dev
        queue = q
        srcWidth = width
        srcHeight = height
        self.pixelFormat = pixelFormat
        do {
            let lib = try dev.makeLibrary(source: ScreenRenderer.shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "vmain")
            desc.fragmentFunction = lib.makeFunction(name: "fmain")
            desc.colorAttachments[0].pixelFormat = pixelFormat
            pipeline = try dev.makeRenderPipelineState(descriptor: desc)
        } catch {
            NSLog("Metal setup failed: \(error)")
            return nil
        }
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: true)
        td.usage = .shaderRead
        td.storageMode = .shared
        var texs: [MTLTexture] = []
        for _ in 0..<3 {
            guard let tex = dev.makeTexture(descriptor: td) else { return nil }
            texs.append(tex)
        }
        textures = texs
    }

    /// Screen rectangle (in drawable pixels) and its scale. With the bezel on, a margin is
    /// reserved around the picture. Integer mode never scales unevenly; fit mode keeps aspect.
    static func layout(src: (Int, Int), dst: CGSize, integer: Bool, bezel: Bool) -> (origin: CGPoint, size: CGSize, scale: Double) {
        let sw = Double(src.0), sh = Double(src.1)
        let W = Double(dst.width), H = Double(dst.height)
        let margin = bezel ? max(8, min(W, H) * 0.025) : 0
        let fit = max(0.01, min((W - 2 * margin) / sw, (H - 2 * margin) / sh))
        var scale = fit
        if integer && fit >= 1 { scale = floor(fit) }
        let w = max(1, (sw * scale).rounded(.down)), h = max(1, (sh * scale).rounded(.down))
        let x = ((W - w) / 2).rounded(.down), y = ((H - h) / 2).rounded(.down)
        return (CGPoint(x: x, y: y), CGSize(width: w, height: h), scale)
    }

    /// Upload a new frame into the next texture of the ring (caller guarantees it is not in use).
    func upload(_ fb: Framebuffer) {
        textureIndex = (textureIndex + 1) % textures.count
        let texture = textures[textureIndex]
        fb.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                texture.replace(region: MTLRegionMake2D(0, 0, fb.width, fb.height), mipmapLevel: 0,
                                withBytes: base, bytesPerRow: fb.width * 4)
            }
        }
        needsMips = true
        hasFrame = true
    }

    /// Encode the composite into `cb` targeting `rpd`.
    func encode(_ cb: MTLCommandBuffer, rpd: MTLRenderPassDescriptor, drawableSize: CGSize, style: ScreenStyle) {
        let texture = textures[textureIndex]
        if needsMips, let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            needsMips = false
        }
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rpd.colorAttachments[0].loadAction = .clear
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rpd) else { return }
        let l = ScreenRenderer.layout(src: (srcWidth, srcHeight), dst: drawableSize, integer: style.integerScaling, bezel: style.bezel)
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(drawableSize.width), height: Double(drawableSize.height), znear: 0, zfar: 1))
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentTexture(texture, index: 0)
        let pixelExact = l.scale == l.scale.rounded() && l.scale >= 1
        var u = Uniforms(srcSize: SIMD2(Float(srcWidth), Float(srcHeight)),
                         origin: SIMD2(Float(l.origin.x), Float(l.origin.y)),
                         size: SIMD2(Float(l.size.width), Float(l.size.height)),
                         dst: SIMD2(Float(drawableSize.width), Float(drawableSize.height)),
                         scale: Float(l.scale), crt: style.crt ? 1 : 0, scan: Float(max(0, min(1, style.scanlines))),
                         glow: style.glow ? 1 : 0, bezel: style.bezel ? 1 : 0, sharp: pixelExact ? 0 : 1)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }

    /// Offscreen render to RGBA bytes (snapshots / QA).
    func renderOffscreen(_ fb: Framebuffer, size: (Int, Int), style: ScreenStyle) -> [UInt8]? {
        upload(fb)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: size.0, height: size.1, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = .shared
        guard let target = device.makeTexture(descriptor: td), let cb = queue.makeCommandBuffer() else { return nil }
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].storeAction = .store
        encode(cb, rpd: rpd, drawableSize: CGSize(width: size.0, height: size.1), style: style)
        cb.commit()
        cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: size.0 * size.1 * 4)
        target.getBytes(&bytes, bytesPerRow: size.0 * 4, from: MTLRegionMake2D(0, 0, size.0, size.1), mipmapLevel: 0)
        // BGRA -> RGBA
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return bytes
    }
}

/// MTKView delegate: drives the fixed-timestep loop and presents frames.
final class MetalScreen: NSObject, MTKViewDelegate {
    let renderer: ScreenRenderer
    var device: MTLDevice { renderer.device }
    private let inFlight = DispatchSemaphore(value: 3)
    private let host: GameHost
    private let input: InputManager
    var style = ScreenStyle()
    var onExit: (() -> Void)?
    /// While true (e.g. the Settings sheet is up) the game sees no input; `onBlockedInput` still
    /// gets each frame so a gamepad can close the sheet.
    var inputBlocked: () -> Bool = { false }
    var onBlockedInput: ((InputFrame) -> Void)?
    private var exitSent = false

    init?(host: GameHost, input: InputManager) {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let r = ScreenRenderer(device: dev, width: host.framebuffer.width, height: host.framebuffer.height) else { return nil }
        renderer = r
        self.host = host
        self.input = input
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let ticks = host.advance(to: now) { [self] in
            let f = input.nextFrame()
            // Once leaving, or while blocked, the game gets no input.
            if exitSent { return .none }
            if inputBlocked() { onBlockedInput?(f); return .none }
            return f
        }
        if host.state == .exitRequested {
            if !exitSent {
                exitSent = true
                DispatchQueue.main.async { [weak self] in self?.onExit?() }
            }
        }
        let size = view.drawableSize
        guard size.width >= 1, size.height >= 1 else { return }
        // Triple-buffered texture upload: never write a texture the GPU may still be sampling.
        guard inFlight.wait(timeout: .now() + .milliseconds(100)) == .success else { return }
        var signalled = false
        defer { if !signalled { inFlight.signal() } }
        // Nothing changes between ticks (e.g. on a 120 Hz display): redraw the last texture.
        if ticks > 0 || !renderer.hasFrame {
            host.render()
            renderer.upload(host.framebuffer)
        }
        guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = renderer.queue.makeCommandBuffer() else { return }
        renderer.encode(cb, rpd: rpd, drawableSize: size, style: style)
        cb.present(drawable)
        let sem = inFlight
        cb.addCompletedHandler { _ in sem.signal() }
        signalled = true
        cb.commit()
    }
}

/// MTKView subclass that accepts first responder (so key events don't beep) and keeps black.
final class GameMTKView: MTKView {
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func keyUp(with event: NSEvent) {}
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}

import Foundation
import AVFoundation
import os

/// Waveforms of the register synth. All are generated procedurally (no sampled audio).
public enum Waveform: UInt8, Sendable, CaseIterable {
    case square      // 50% duty
    case pulse25     // 25% duty
    case pulse12     // 12.5% duty
    case triangle
    case saw
    case noise       // LFSR noise clocked at the voice frequency
    case soft        // 4-bit quantised sine-ish wave, the "wavetable" tone typical of early arcade boards
    case hollow      // 4-bit quantised two-harmonic wave (sine + octave), reedy
}

/// Mixer bus a voice is routed to; each bus has a user-adjustable gain.
public enum Bus: UInt8, Sendable, CaseIterable {
    case effects    // one-shots, munching, chimes
    case music      // jingles and tunes
    case ambient    // looping background (sirens, warbles)
}

/// Per-bus gains (0...1).
public struct BusGains: Equatable, Sendable {
    public var music: Double
    public var effects: Double
    public var ambient: Double
    public init(music: Double = 1, effects: Double = 1, ambient: Double = 1) {
        self.music = music
        self.effects = effects
        self.ambient = ambient
    }
    @inline(__always) public func gain(_ b: Bus) -> Double {
        switch b {
        case .effects: return effects
        case .music: return music
        case .ambient: return ambient
        }
    }
}

/// Short interface sounds the host can trigger (menu moves, coins); synthesised on the audio
/// thread so they are sample-accurate and need no per-frame driving.
public enum UIEffect: UInt8, Sendable, CaseIterable {
    case move, select, back, coin, denied, toggle, start

    /// (frequency Hz, duration s) steps; 0 Hz = rest. Precomputed so the audio thread never allocates.
    static let table: [[(Double, Double)]] = UIEffect.allCases.map { $0.makeSteps() }
    var steps: [(Double, Double)] { UIEffect.table[Int(rawValue)] }

    private func makeSteps() -> [(Double, Double)] {
        switch self {
        case .move: return [(1320, 0.028)]
        case .toggle: return [(990, 0.025), (1480, 0.03)]
        case .select: return [(880, 0.045), (1320, 0.07)]
        case .back: return [(740, 0.045), (494, 0.07)]
        case .coin: return [(1175, 0.05), (1760, 0.05), (2349, 0.16)]
        case .denied: return [(196, 0.09), (0, 0.03), (185, 0.14)]
        case .start: return [(523, 0.05), (659, 0.05), (784, 0.05), (1047, 0.14)]
        }
    }
    var waveform: Waveform { self == .denied ? .square : .pulse25 }
    var level: Double { self == .move ? 0.30 : 0.42 }
}

/// One voice's registers, written by a game once per frame (60 Hz), like early arcade sound hardware.
public struct VoiceRegister: Sendable, Equatable {
    public var frequency: Double   // Hz
    public var volume: Double      // 0...1
    public var waveform: Waveform
    public var bus: Bus

    public init(frequency: Double = 0, volume: Double = 0, waveform: Waveform = .square, bus: Bus = .effects) {
        self.frequency = frequency
        self.volume = volume
        self.waveform = waveform
        self.bus = bus
    }

    public static let silent = VoiceRegister()
}

/// The complete register file: 4 voices.
public struct SoundRegisters: Sendable, Equatable {
    public static let voiceCount = 4
    public var v0 = VoiceRegister.silent
    public var v1 = VoiceRegister.silent
    public var v2 = VoiceRegister.silent
    public var v3 = VoiceRegister.silent

    public init() {}

    public subscript(i: Int) -> VoiceRegister {
        get {
            switch i {
            case 0: return v0
            case 1: return v1
            case 2: return v2
            default: return v3
            }
        }
        set {
            switch i {
            case 0: v0 = newValue
            case 1: v1 = newValue
            case 2: v2 = newValue
            default: v3 = newValue
            }
        }
    }

    public static let silent = SoundRegisters()
    public var isSilent: Bool { (0..<Self.voiceCount).allSatisfy { self[$0].volume <= 0 } }
}

/// Pure DSP core, independent of AVFoundation so it can be unit tested.
public struct SynthCore {
    public let sampleRate: Double
    /// Game voices plus one interface voice (index 4).
    static let totalVoices = SoundRegisters.voiceCount + 1
    private var phase: [Double] = [0, 0, 0, 0, 0]
    private var smoothedVol: [Double] = [0, 0, 0, 0, 0]
    private var lfsr: [UInt32] = [0x7FFF, 0x5A5A, 0x1234, 0x0F0F, 0x3C3C]
    private var noiseOut: [Double] = [1, 1, 1, 1, 1]
    private var envelope: Double = 0
    private var limiterRelease: Double
    // Interface effect playback.
    private var uiEffect: UIEffect?
    private var uiTime: Double = 0
    public var uiGain: Double = 1
    private var lowpass: Double = 0
    private var smoothedMaster: Double = 0
    private var dcIn: Double = 0
    private var dcOut: Double = 0
    private let lpCoeff: Double
    private let volStep: Double

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        // ~7 kHz one-pole lowpass: the soft, slightly muffled character of an arcade amp + speaker.
        let fc = 7000.0
        lpCoeff = 1 - exp(-2 * Double.pi * fc / sampleRate)
        // Volume ramps over ~1.5 ms to avoid clicks while keeping attacks crisp.
        volStep = 1.0 / (0.0015 * sampleRate)
        limiterRelease = exp(-1 / (0.12 * sampleRate))
    }

    /// Start an interface sound (replaces any playing one).
    public mutating func play(_ e: UIEffect) {
        uiEffect = e
        uiTime = 0
    }

    public var isPlayingUI: Bool { uiEffect != nil }

    /// The interface voice's register at the current UI time.
    mutating func uiRegister(advance dt: Double) -> VoiceRegister {
        guard let e = uiEffect else { return .silent }
        var t = uiTime
        uiTime += dt
        let steps = UIEffect.table[Int(e.rawValue)]
        for i in 0..<steps.count {
            let (f, d) = steps[i]
            if t < d {
                if f <= 0 { return .silent }
                // Quick decay within each step for a percussive blip.
                let env = 1 - 0.5 * t / d
                return VoiceRegister(frequency: f, volume: e.level * env * uiGain, waveform: e.waveform)
            }
            t -= d
        }
        uiEffect = nil
        return .silent
    }

    @inline(__always) static func quantize4(_ v: Double) -> Double {
        // 16-level amplitude, like a 4-bit wavetable DAC.
        (v * 7.5).rounded() / 7.5
    }

    /// PolyBLEP correction around a discontinuity at phase 0 (dt = phase increment).
    @inline(__always) static func blep(_ t: Double, _ dt: Double) -> Double {
        if t < dt { let x = t / dt; return x + x - x * x - 1 }
        if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
        return 0
    }

    /// Band-limited pulse of the given duty cycle.
    @inline(__always) static func pulse(_ p: Double, duty: Double, dt: Double) -> Double {
        var v: Double = p < duty ? 1 : -1
        v += blep(p, dt)
        var q = p - duty
        if q < 0 { q += 1 }
        v -= blep(q, dt)
        return v
    }

    @inline(__always) static func wave(_ w: Waveform, _ p: Double, dt: Double = 0) -> Double {
        switch w {
        case .square: return pulse(p, duty: 0.5, dt: dt)
        case .pulse25: return pulse(p, duty: 0.25, dt: dt)
        case .pulse12: return pulse(p, duty: 0.125, dt: dt)
        case .triangle: return quantize4(p < 0.5 ? (4 * p - 1) : (3 - 4 * p))
        case .saw: return quantize4(2 * p - 1)
        case .soft: return quantize4(sin(2 * Double.pi * p))
        case .hollow: return quantize4(0.65 * sin(2 * Double.pi * p) + 0.35 * sin(4 * Double.pi * p))
        case .noise: return 0 // handled separately
        }
    }

    /// Render `count` mono samples. `master` is the overall volume 0...1; `gains` balances the buses.
    public mutating func render(_ regs: SoundRegisters, master: Double, gains: BusGains = BusGains(),
                                into out: UnsafeMutablePointer<Float>, count: Int) {
        let dt = 1 / sampleRate
        for i in 0..<count {
            var mix = 0.0
            let ui = uiRegister(advance: dt)
            for v in 0..<SynthCore.totalVoices {
                let r = v < SoundRegisters.voiceCount ? regs[v] : ui
                let busGain = v < SoundRegisters.voiceCount ? gains.gain(r.bus) : 1
                let target = (r.frequency > 0 && r.frequency < sampleRate / 2) ? max(0, min(1, r.volume)) * max(0, min(1, busGain)) : 0
                // Linear volume smoothing.
                if smoothedVol[v] < target { smoothedVol[v] = min(target, smoothedVol[v] + volStep) }
                else if smoothedVol[v] > target { smoothedVol[v] = max(target, smoothedVol[v] - volStep) }
                if smoothedVol[v] <= 0 { continue }
                let inc = r.frequency / sampleRate
                var p = phase[v] + inc
                if r.waveform == .noise {
                    // Clock the LFSR once per wrap.
                    while p >= 1 {
                        p -= 1
                        let bit = ((lfsr[v] >> 0) ^ (lfsr[v] >> 1)) & 1
                        lfsr[v] = (lfsr[v] >> 1) | (bit << 14)
                        noiseOut[v] = (lfsr[v] & 1) == 1 ? 1 : -1
                    }
                    phase[v] = p
                    mix += noiseOut[v] * smoothedVol[v]
                } else {
                    if p >= 1 { p -= floor(p) }
                    phase[v] = p
                    mix += SynthCore.wave(r.waveform, p, dt: inc) * smoothedVol[v]
                }
            }
            // Smooth the master gain (no zipper noise on slider drags).
            smoothedMaster += (master - smoothedMaster) * 0.002
            mix *= 0.3 * smoothedMaster
            // Lowpass, then DC blocker.
            lowpass += lpCoeff * (mix - lowpass)
            var y = lowpass - dcIn + 0.995 * dcOut
            dcIn = lowpass
            dcOut = y
            // Peak limiter (instant attack, 120 ms release) keeps busy moments from crunching.
            let a = abs(y)
            envelope = a > envelope ? a : envelope * limiterRelease + a * (1 - limiterRelease)
            let ceiling = 0.85
            if envelope > ceiling { y *= ceiling / envelope }
            // Gentle soft clip for anything the limiter's release lets through.
            out[i] = Float(abs(y) < 0.8 ? y : (y > 0 ? 1 : -1) * (0.8 + 0.2 * tanh((abs(y) - 0.8) / 0.2)))
            // (limiter ceiling 0.85 sits just above the soft-clip knee, so the knee rounds limiter overshoot)
        }
    }
}

/// Real-time audio output: hosts the synth on an AVAudioSourceNode.
/// Games write registers from the main thread; the audio thread reads them lock-free-ish
/// (try-lock; on contention it reuses the previous registers).
public final class ArcadeAudio {
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var sharedRegs = SoundRegisters()
    private var sharedMaster: Double = 0.8
    private var sharedMuted = false
    private var sharedGains = BusGains()
    private var sharedUIGain: Double = 1
    private var pendingUI: [UIEffect] = []
    // Audio-thread-only state.
    private var audioGains = BusGains()
    private var core: SynthCore
    private var audioRegs = SoundRegisters()
    private var audioMaster: Double = 0.8
    private var audioMuted = false
    public private(set) var isRunning = false
    private var configObserver: NSObjectProtocol?

    public init() {
        lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        core = SynthCore(sampleRate: rate > 0 ? rate : 48000)
    }

    deinit {
        stop()
        if let n = sourceNode { engine.detach(n) }
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    private var wantsRunning = false

    public func start() {
        wantsRunning = true
        guard !isRunning else { return }
        if engine.isRunning { engine.stop() }
        let outFormat = engine.outputNode.outputFormat(forBus: 0)
        let rate = outFormat.sampleRate > 0 ? outFormat.sampleRate : 48000
        if rate != core.sampleRate || sourceNode == nil {
            // Engine is stopped here, so the render block isn't touching `core`.
            if let old = sourceNode {
                engine.detach(old)
                sourceNode = nil
            }
            core = SynthCore(sampleRate: rate)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        if sourceNode == nil {
            let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, abl -> OSStatus in
                guard let self else { return noErr }
                self.renderBlock(frameCount: Int(frameCount), abl: abl)
                return noErr
            }
            sourceNode = node
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = 1.0
        do {
            engine.prepare()
            try engine.start()
            isRunning = true
        } catch {
            NSLog("Arcade audio failed to start: \(error)")
            isRunning = false
        }
        if configObserver == nil {
            // Output device changed (headphones etc): restart the engine.
            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                guard let self, self.wantsRunning else { return }
                self.isRunning = false
                self.start()
            }
        }
    }

    public func stop() {
        wantsRunning = false
        if engine.isRunning { engine.stop() }
        isRunning = false
    }

    private func renderBlock(frameCount: Int, abl: UnsafeMutablePointer<AudioBufferList>) {
        if os_unfair_lock_trylock(lock) {
            audioRegs = sharedRegs
            audioMaster = sharedMaster
            audioMuted = sharedMuted
            audioGains = sharedGains
            core.uiGain = sharedUIGain
            // Several effects in one frame: the last one wins (they are all short blips).
            if let e = pendingUI.last {
                core.play(e)
                pendingUI.removeAll(keepingCapacity: true)
            }
            os_unfair_lock_unlock(lock)
        }
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        guard let first = buffers.first, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        let regs = audioMuted ? SoundRegisters.silent : audioRegs
        core.render(regs, master: audioMuted ? 0 : audioMaster, gains: audioGains, into: data, count: frameCount)
        // Duplicate mono into any further channels.
        if buffers.count > 1 {
            for b in 1..<buffers.count {
                if let d = buffers[b].mData?.assumingMemoryBound(to: Float.self) {
                    d.update(from: data, count: frameCount)
                }
            }
        }
    }

    /// Called once per game frame from the main thread.
    public func submit(_ regs: SoundRegisters) {
        os_unfair_lock_lock(lock)
        sharedRegs = regs
        os_unfair_lock_unlock(lock)
    }

    public var masterVolume: Double {
        get { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return sharedMaster }
        set { os_unfair_lock_lock(lock); sharedMaster = max(0, min(1, newValue)); os_unfair_lock_unlock(lock) }
    }

    /// Trigger an interface sound (menu blip, coin) on the dedicated UI voice.
    public func playUI(_ e: UIEffect) {
        os_unfair_lock_lock(lock)
        if pendingUI.count < 4 { pendingUI.append(e) } else { pendingUI[3] = e }
        os_unfair_lock_unlock(lock)
    }

    public var busGains: BusGains {
        get { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return sharedGains }
        set { os_unfair_lock_lock(lock); sharedGains = newValue; os_unfair_lock_unlock(lock) }
    }

    /// 0 silences interface sounds (Settings > Interface sounds).
    public var uiGain: Double {
        get { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return sharedUIGain }
        set { os_unfair_lock_lock(lock); sharedUIGain = max(0, min(1, newValue)); os_unfair_lock_unlock(lock) }
    }

    public var muted: Bool {
        get { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return sharedMuted }
        set { os_unfair_lock_lock(lock); sharedMuted = newValue; os_unfair_lock_unlock(lock) }
    }
}

/// Note helpers for composing music in code.
public enum Note {
    /// Frequency of a MIDI note number (A4 = 69 = 440 Hz).
    public static func freq(_ midi: Int) -> Double { 440.0 * pow(2.0, Double(midi - 69) / 12.0) }
}

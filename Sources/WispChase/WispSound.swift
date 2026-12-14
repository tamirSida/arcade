import Foundation
import ArcadeKit

/// Sound program for Wisp Chase. Every effect is a function of ticks that writes synth registers,
/// the way early arcade sound code drove a wavetable chip once per video frame.
/// Voice use: v0 lead / one-shot effects, v1 ambient (siren, fright warble, returning eyes),
/// v2 munch blips, v3 bass / extra-life chime.
/// Mix: jingles go to the music bus, the v1 loops to the ambient bus, everything else to effects,
/// so players can turn the siren down without losing the munch or the music.
public final class WispSound {
    public private(set) var regs = SoundRegisters()

    enum OneShot: Equatable { case none, chaserEaten, bonus, death, powerUp }
    private(set) var oneShot: OneShot = .none
    private(set) var oneShotTick = 0
    private(set) var munchTick = -1
    private(set) var munchAlt = false
    private(set) var extraLifeTick = -1
    private(set) var jingleTick = -1
    private(set) var interTick = -1
    private var ambientTick = 0
    /// Normalised siren sweep phase (0..<1), so stage changes keep the sweep continuous.
    private var sirenPhase = 0.0
    static let munchLength = 6
    private var lastAmbient: Ambient = .none

    public enum Ambient: Equatable { case none, siren(stage: Int), fright, eyes }

    public init() {}

    // MARK: Music data (original compositions). Each entry: (MIDI note or 0 for rest, ticks).
    static let jingleLead: [(Int, Int)] = {
        var s: [(Int, Int)] = []
        for n in [72, 76, 79, 84, 83, 79, 76, 79,
                  74, 77, 81, 86, 84, 81, 77, 81,
                  76, 79, 83, 88, 86, 83, 79, 83,
                  81, 79, 77, 76, 74, 79] { s.append((n, 7)) }
        s.append((72, 42))
        return s
    }()

    static let jingleBass: [(Int, Int)] = {
        var s: [(Int, Int)] = []
        for n in [48, 55, 48, 55, 50, 57, 50, 57, 52, 59, 52, 59, 53, 55, 43] { s.append((n, 14)) }
        s.append((48, 42))
        return s
    }()

    static let interLead: [(Int, Int)] = {
        let bar1 = [79, 0, 76, 79, 81, 79, 76, 72]
        let bar2 = [74, 76, 77, 79, 77, 74, 71, 67]
        return (bar1 + bar2).map { ($0, 6) }
    }()

    static let interBass: [(Int, Int)] = {
        [48, 55, 52, 55, 43, 50, 47, 50].map { ($0, 12) }
    }()

    /// Expand a note list to per-tick (frequency, tickInNote, noteLength).
    static func expand(_ notes: [(Int, Int)]) -> [(Double, Int, Int)] {
        var out: [(Double, Int, Int)] = []
        for (n, len) in notes {
            for t in 0..<len { out.append((n == 0 ? 0 : Note.freq(n), t, len)) }
        }
        return out
    }

    static let jingleLeadTicks = expand(jingleLead)
    static let jingleBassTicks = expand(jingleBass)
    static let interLeadTicks = expand(interLead)
    static let interBassTicks = expand(interBass)

    public static var jingleLength: Int { jingleLeadTicks.count }

    // MARK: Siren parameters per stage: (low Hz, high Hz, period ticks).
    static let sirenStages: [(Double, Double, Int)] = [
        (380, 620, 40), (420, 700, 34), (470, 780, 28), (520, 860, 22), (580, 960, 17),
    ]

    public static func sirenStage(dotsRemaining: Int, total: Int) -> Int {
        let f = Double(dotsRemaining) / Double(max(1, total))
        switch f {
        case 0.75...: return 0
        case 0.5..<0.75: return 1
        case 0.3..<0.5: return 2
        case 0.15..<0.3: return 3
        default: return 4
        }
    }

    // MARK: Event intake

    public func handle(_ events: [SimEvent]) {
        for e in events {
            switch e {
            case .introStart:
                jingleTick = 0
                extraLifeTick = -1
                reset(keepJingle: true)
            case .readyStart:
                extraLifeTick = -1
                reset(keepJingle: false)
            case .dot:
                munchTick = 0
                munchAlt.toggle()
            case .energizer:
                // The power-up zap replaces the munch blip so it isn't masked.
                if oneShot == .none { startOneShot(.powerUp) } else { munchTick = 0; munchAlt.toggle() }
            case .chaserEaten:
                startOneShot(.chaserEaten)
            case .bonusEaten:
                if oneShot != .death && oneShot != .chaserEaten { startOneShot(.bonus) }
            case .caught:
                munchTick = -1
                extraLifeTick = -1
                oneShot = .none
            case .deathAnimStart:
                startOneShot(.death)
            case .extraLife:
                extraLifeTick = 0
            case .intermissionStart:
                interTick = 0
            case .levelClear, .gameOver:
                munchTick = -1
                if oneShot != .death { oneShot = .none }
            case .frightStart, .frightEnd:
                break
            }
        }
    }

    private func reset(keepJingle: Bool) {
        oneShot = .none
        munchTick = -1
        interTick = -1
        if !keepJingle { jingleTick = -1 }
    }

    private func startOneShot(_ k: OneShot) {
        oneShot = k
        oneShotTick = 0
    }

    /// Stop the opening jingle (intro skipped).
    public func stopJingle() { jingleTick = -1 }

    public func silence() {
        regs = SoundRegisters()
        munchAlt = false
        oneShotTick = 0
        ambientTick = 0
        sirenPhase = 0
        lastAmbient = .none
        oneShot = .none
        munchTick = -1
        extraLifeTick = -1
        jingleTick = -1
        interTick = -1
    }

    // MARK: Per-tick register update

    public static func ambient(for sim: WispSim) -> Ambient {
        guard sim.phase == .playing else { return .none }
        if sim.chasers.contains(where: { $0.state == .eyes || $0.state == .entering }) { return .eyes }
        if sim.isFrightened { return .fright }
        return .siren(stage: sirenStage(dotsRemaining: sim.maze.dotsRemaining, total: Maze.totalDots))
    }

    public func update(sim: WispSim) -> SoundRegisters {
        var r = SoundRegisters()

        // v0 / v3: intro jingle or intermission tune.
        if jingleTick >= 0 {
            if jingleTick < WispSound.jingleLeadTicks.count {
                let (f, t, len) = WispSound.jingleLeadTicks[jingleTick]
                r.v0 = note(f, t, len, wave: .pulse25, vol: 0.55, bus: .music)
                if jingleTick < WispSound.jingleBassTicks.count {
                    let (bf, bt, bl) = WispSound.jingleBassTicks[jingleTick]
                    r.v3 = note(bf, bt, bl, wave: .triangle, vol: 0.85, bus: .music)
                }
                jingleTick += 1
            } else {
                jingleTick = -1
            }
        }
        if case .intermission = sim.phase, interTick >= 0 {
            let lt = WispSound.interLeadTicks[interTick % WispSound.interLeadTicks.count]
            let bt = WispSound.interBassTicks[interTick % WispSound.interBassTicks.count]
            // Fade out over the scene's last 24 ticks so the loop never cuts mid-phrase.
            var fade = 1.0
            if case let .intermission(tk, _) = sim.phase {
                fade = min(1, Double(WispSim.intermissionTicks - tk) / 24)
            }
            r.v0 = note(lt.0, lt.1, lt.2, wave: .square, vol: 0.4 * fade, bus: .music)
            r.v3 = note(bt.0, bt.1, bt.2, wave: .triangle, vol: 0.8 * fade, bus: .music)
            interTick += 1
        } else {
            interTick = -1
        }

        // v1: ambient loop.
        let amb = WispSound.ambient(for: sim)
        if amb != lastAmbient {
            // Siren stage changes keep the sweep phase; switching kind restarts it.
            if case .siren = amb, case .siren = lastAmbient {} else { ambientTick = 0; sirenPhase = 0 }
            lastAmbient = amb
        }
        switch amb {
        case .none: break
        case let .siren(stage):
            let (lo, hi, period) = WispSound.sirenStages[stage]
            let p = sirenPhase
            sirenPhase += 1.0 / Double(period)
            if sirenPhase >= 1 { sirenPhase -= 1 }
            let tri = p < 0.5 ? p * 2 : 2 - p * 2
            // Ease the sweep so it lingers at the extremes, the classic "wee-oo".
            let eased = 0.5 - 0.5 * cos(Double.pi * tri)
            r.v1 = VoiceRegister(frequency: lo + (hi - lo) * eased, volume: 0.36, waveform: .soft, bus: .ambient)
        case .fright:
            let p = Double(ambientTick % 9) / 9
            r.v1 = VoiceRegister(frequency: 180 + 620 * p, volume: 0.46, waveform: .hollow, bus: .ambient)
        case .eyes:
            let p = Double(ambientTick % 7) / 7
            r.v1 = VoiceRegister(frequency: 1900 - 1300 * p, volume: 0.38, waveform: .soft, bus: .ambient)
        }
        ambientTick &+= 1

        // v2: munch blips, alternating falling and rising halves.
        if munchTick >= 0 {
            if sim.phase == .playing && munchTick < WispSound.munchLength {
                let p = Double(munchTick) / Double(WispSound.munchLength - 1)
                let f = munchAlt ? (760 - 520 * p) : (240 + 520 * p)
                r.v2 = VoiceRegister(frequency: f, volume: 0.62 * (1 - 0.35 * p), waveform: .triangle)
                munchTick += 1
            } else {
                munchTick = -1
            }
        }

        // v0: one-shots (override music; music never overlaps them in practice).
        switch oneShot {
        case .none: break
        case .chaserEaten:
            let t = oneShotTick
            if t < 32 {
                r.v0 = VoiceRegister(frequency: 160 * pow(2, Double(t) / 7.0), volume: 0.45, waveform: .hollow)
            } else { oneShot = .none }
        case .powerUp:
            // A bright rising zap as the energizer kicks in.
            let t = oneShotTick
            if t < 16 {
                let f = 260 * pow(2, Double(t) / 5.0)
                r.v0 = VoiceRegister(frequency: f, volume: 0.52 * (1 - Double(t) / 24), waveform: .pulse12)
            } else { oneShot = .none }
        case .bonus:
            let seq = [84, 88, 91, 96, 91, 96]
            let i = oneShotTick / 4
            if i < seq.count {
                r.v0 = VoiceRegister(frequency: Note.freq(seq[i]), volume: 0.5, waveform: .soft)
            } else { oneShot = .none }
        case .death:
            let t = oneShotTick
            if t < 65 {
                // Five falling wobbles, each starting lower.
                let k = t / 13, s = Double(t % 13) / 12
                let starts = [900.0, 780, 670, 570, 480]
                let f = starts[k] * (1 - 0.45 * s) * (1 + 0.03 * sin(Double(t) * 2.1))
                r.v0 = VoiceRegister(frequency: f, volume: 0.5, waveform: .soft)
            } else if t >= 72 && t < 80 || t >= 84 && t < 92 {
                let s = Double((t - (t < 80 ? 72 : 84))) / 7
                r.v0 = VoiceRegister(frequency: 1400 - 1200 * s, volume: 0.5, waveform: .soft)
            } else if t >= 92 {
                oneShot = .none
            }
        }
        if oneShot != .none { oneShotTick += 1 }

        // v3: extra-life chime: six bright beeps.
        if extraLifeTick >= 0 {
            if extraLifeTick < 72 {
                if (extraLifeTick / 6) % 2 == 0 {
                    r.v3 = VoiceRegister(frequency: Note.freq(91), volume: 0.4, waveform: .pulse25)
                }
                extraLifeTick += 1
            } else {
                extraLifeTick = -1
            }
        }

        regs = r
        return r
    }

    private func note(_ f: Double, _ t: Int, _ len: Int, wave: Waveform, vol: Double, bus: Bus) -> VoiceRegister {
        guard f > 0, t < len - 1 else { return .silent } // one-tick gap articulates repeated notes
        let decay = 1 - 0.4 * Double(t) / Double(max(1, len))
        return VoiceRegister(frequency: f, volume: vol * decay, waveform: wave, bus: bus)
    }
}

import BoothSound
import Foundation

/// The kind of keyboard a style's keys sound is played with in Booth's own synth.
enum KeysTone { case piano, electricPiano, pluck, organ, synth, harmonium, tumbi }

/// What the composer plays: some parts of a composition over some bars, as audio.
/// Stems are stereo, as loud as they are in the mix, and start at the same moment, so adding them up gives the mix.
struct SketchRender {
    var mix: AudioBuffer
    var stems: [ComposerPart: AudioBuffer]
    var startSeconds: Double
}

struct RenderCancelled: Error {}

/// Booth's own band for the composer: a small offline synth (piano, electric piano, pluck, organ, synth, bass, 808,
/// strings, a hummed guide voice, six drum kits, and the hand drums, harmonium and tumbi of `BoothSounds`) so the singer
/// can hear every choice at once, with no music program. It is a sketch: Ardour plays the same notes with its own
/// instruments once the song goes to the studio. A port of the Windows app's SketchSynth.cs.
enum SketchSynth {
    static let rate = 44100
    /// Seconds after the last bar for notes and the room to ring out.
    static let tail = 2.5

    static func tone(for keysSound: String) -> KeysTone {
        let s = keysSound.lowercased()
        if s == "harmonium" { return .harmonium }
        if s == "tumbi" { return .tumbi }
        if s.contains("pluck") { return .pluck }
        if s.contains("electric") || s.contains("funk") || s.contains("bright keys") { return .electricPiano }
        if s.contains("rock") { return .organ }
        if s.contains("synth") || s.contains("stab") { return .synth }
        return .piano
    }

    /// How much of each part goes to the room (reverb).
    static func send(_ p: ComposerPart) -> Double {
        switch p {
        case .keys: return 0.22
        case .strings: return 0.35
        case .melody: return 0.28
        case .drums: return 0.07
        case .bass: return 0
        }
    }

    static func room(_ g: Genre) -> Double {
        switch g {
        case .ballad, .lofi, .jazz, .rnb: return 1.0
        case .trap, .hipHop, .funk: return 0.55
        default: return 0.75
        }
    }

    /// Renders bars `fromBar` (1-based) up to, not including, `toBar`, or to the end of the song.
    /// `stemRooms` gives every stem its own share of the room, so stems add up to the mix exactly (slower: for export).
    /// `keepStems` false lets each stem go once it is in the mix, which is all playback needs.
    static func render(_ c: Composition, notes given: [ComposerPart: [NoteEvent]]? = nil, fromBar: Int = 1, toBar: Int? = nil,
                       master: Bool = false, withTune: Bool = true, stemRooms: Bool = false, keepStems: Bool = false,
                       only: Set<ComposerPart>? = nil, mixToo: Bool = true, cancelled: @escaping @Sendable () -> Bool = { false }) throws -> SketchRender {
        let a = c.arrangement()
        let notes = given ?? c.notes(a)
        let total = a.totalBars
        let from = max(1, min(total, fromBar))
        let last = max(from + 1, min(toBar ?? total + 1, total + 1))
        let beatSeconds = 60 / a.exactBPM
        let startBeats = Double(from - 1) * 4, endBeats = Double(last - 1) * 4
        let length = Int((endBeats - startBeats) * beatSeconds * Double(rate) + tail * Double(rate))
        let parts = ComposerPart.allCases.filter { c.plays($0) && (withTune || $0 != .melody) && (only?.contains($0) ?? true) }
        let keys = tone(for: a.genre.keysSound)

        // Each part in its own buffer, side by side.
        let made = Stems(count: ComposerPart.allCases.count)
        DispatchQueue.concurrentPerform(iterations: parts.count) { i in
            let part = parts[i]
            var left = [Float](repeating: 0, count: length), right = [Float](repeating: 0, count: length)
            let voices = Voices(a: a, keys: keys, beatSeconds: beatSeconds, cancelled: cancelled)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    voices.out = (l, r)
                    for n in notes[part] ?? [] where n.startBeats >= startBeats - 1e-6 && n.startBeats < endBeats - 1e-6 {
                        if voices.stopped { break }
                        voices.play(part, n, beats: n.startBeats - startBeats)
                    }
                    voices.out = nil
                }
            }
            if voices.stopped { return }
            var buffer = AudioBuffer(sampleRate: rate, channels: [left, right])
            left = []; right = []
            if part == .strings { widen(&buffer) }
            buffer.gain(Float(pow(10, c.level(part) / 20)))
            made.put(part, buffer)
        }
        if cancelled() { throw RenderCancelled() }

        var mix = AudioBuffer.silence(sampleRate: rate, channels: 2, length: mixToo ? length : 0)
        let room = self.room(a.genre)
        var send = [Float](repeating: 0, count: mixToo && !stemRooms ? length : 0)
        var stems: [ComposerPart: AudioBuffer] = [:]
        for part in parts {
            guard var s = made.take(part) else { continue }
            if mixToo { add(s, into: &mix) }
            let amount = Float(self.send(part) * room)
            if amount > 0 {
                if stemRooms {
                    var m = s.mono()
                    m.withUnsafeMutableBufferPointer { b in for i in b.indices { b[i] *= amount } }
                    let wet = Reverb.process(m, rate: rate, roomSize: 0.84, damp: 0.4, wet: 1.6)
                    for ch in 0..<2 {
                        for i in 0..<length { s.channels[ch][i] += wet[ch][i] }
                        if mixToo { for i in 0..<length { mix.channels[ch][i] += wet[ch][i] } }
                    }
                } else if mixToo {
                    let m = s.mono()
                    for i in 0..<length { send[i] += m[i] * amount }
                }
            }
            if keepStems { stems[part] = s }
            if cancelled() { throw RenderCancelled() }
        }
        if !stemRooms && send.contains(where: { $0 != 0 }) {
            let wet = Reverb.process(send, rate: rate, roomSize: 0.84, damp: 0.4, wet: 1.6)
            for ch in 0..<2 { for i in 0..<length { mix.channels[ch][i] += wet[ch][i] } }
        }
        let out = !mixToo ? mix : master ? Mastering.process(mix, style: c.master) : safe(mix)
        return SketchRender(mix: out, stems: stems, startSeconds: startBeats * beatSeconds)
    }

    /// The whole song as one mix, played one part at a time so only the mix and one part are ever in memory.
    static func bounce(_ c: Composition, withTune: Bool, master: Bool, cancelled: @escaping @Sendable () -> Bool = { false }) throws -> AudioBuffer {
        let a = c.arrangement()
        let notes = c.notes(a)
        var mix: AudioBuffer?
        for part in ComposerPart.allCases where c.plays(part) && (withTune || part != .melody) {
            let r = try render(c, notes: notes, withTune: withTune, stemRooms: true, keepStems: true, only: [part], mixToo: false, cancelled: cancelled)
            guard let stem = r.stems[part] else { continue }
            if mix == nil { mix = AudioBuffer.silence(sampleRate: rate, channels: 2, length: stem.length) }
            add(stem, into: &mix!)
        }
        guard let m = mix else { throw RenderCancelled() }
        return master ? Mastering.process(m, style: c.master) : safe(m)
    }

    static func add(_ s: AudioBuffer, into mix: inout AudioBuffer) {
        let n = min(s.length, mix.length)
        for ch in 0..<min(s.channels.count, mix.channels.count) {
            s.channels[ch].withUnsafeBufferPointer { src in
                mix.channels[ch].withUnsafeMutableBufferPointer { dst in for i in 0..<n { dst[i] += src[i] } }
            }
        }
    }

    /// A soft ceiling that never changes the level of a quiet mix, so pieces rendered apart match when joined.
    static func safe(_ mix: AudioBuffer) -> AudioBuffer {
        var m = mix
        for c in m.channels.indices {
            m.channels[c].withUnsafeMutableBufferPointer { b in
                for i in b.indices {
                    let x = b[i], a = abs(x)
                    if a > 0.8 { b[i] = (x < 0 ? -1 : 1) * (0.8 + 0.2 * Float(tanh(Double((a - 0.8) / 0.2)))) }
                }
            }
        }
        return m
    }

    /// Spreads the strings: the right side hears them 11 ms later and a little darker.
    private static func widen(_ b: inout AudioBuffer) {
        let d = Int(0.011 * Double(b.sampleRate))
        let copy = b.channels[1]
        var lp: Float = 0
        b.channels[1].withUnsafeMutableBufferPointer { r in
            for i in r.indices {
                let x = i >= d ? copy[i - d] : 0
                lp += (x - lp) * 0.35
                r[i] = lp
            }
        }
    }

    /// Stems made side by side, collected under a lock.
    private final class Stems: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [ComposerPart: AudioBuffer] = [:]
        init(count: Int) {}
        func put(_ p: ComposerPart, _ b: AudioBuffer) { lock.lock(); all[p] = b; lock.unlock() }
        func take(_ p: ComposerPart) -> AudioBuffer? { lock.lock(); defer { lock.unlock() }; return all.removeValue(forKey: p) }
    }

    // MARK: - The instruments

    private static let tableSize = 8192
    private static let sineTable: [Float] = (0...tableSize).map { Float(sin(2 * Double.pi * Double($0) / Double(tableSize))) }

    @inline(__always) static func sinT(_ phase: Double) -> Double {
        let x = (phase - phase.rounded(.down)) * Double(tableSize)
        let i = Int(x)
        let f = Float(x - Double(i))
        return Double(sineTable[i] + (sineTable[i + 1] - sineTable[i]) * f)
    }

    /// A small fast random source for noise, the same every render.
    struct Rng {
        var state: UInt32
        init(_ seed: Int) { state = UInt32(truncatingIfNeeded: seed) &* 2654435761 &+ 1 }
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 17; state ^= state << 5
            return Double(state) / Double(UInt32.max) * 2 - 1
        }
    }

    private final class Voices {
        let a: Arrangement
        let keys: KeysTone
        let beatSeconds: Double
        let kit: DrumKit
        let eight: Bool
        let cancelled: () -> Bool
        var out: (UnsafeMutableBufferPointer<Float>, UnsafeMutableBufferPointer<Float>)?
        var played = 0
        var stopped = false
        private let r = Double(SketchSynth.rate)

        init(a: Arrangement, keys: KeysTone, beatSeconds: Double, cancelled: @escaping () -> Bool) {
            self.a = a; self.keys = keys; self.beatSeconds = beatSeconds; self.cancelled = cancelled
            kit = a.kit
            eight = a.kit == .eightOhEight
        }

        static func hz(_ note: Int) -> Double { 440 * pow(2, Double(note - 69) / 12) }
        @inline(__always) func sin(_ p: Double) -> Double { SketchSynth.sinT(p) }

        /// Pan -1 (left) ... 1 (right), equal power.
        func add(_ at: Int, _ mono: [Float], _ pan: Double) {
            guard let (L, R) = out, at >= 0 else { return }
            let angle = (pan + 1) * .pi / 4
            let l = Float(cos(angle) * 1.414), rr = Float(Foundation.sin(angle) * 1.414)
            let n = min(mono.count, L.count - at)
            guard n > 0 else { return }
            for i in 0..<n { L[at + i] += mono[i] * l; R[at + i] += mono[i] * rr }
        }

        func buffer(_ seconds: Double) -> [Float] { [Float](repeating: 0, count: max(1, Int(seconds * r))) }

        func play(_ part: ComposerPart, _ n: NoteEvent, beats: Double) {
            played += 1
            if played % 64 == 0 && cancelled() { stopped = true; return }
            let at = Int(beats * beatSeconds * r)
            guard let o = out, at < o.0.count else { return }
            let seconds = n.length * beatSeconds
            let vel = Double(n.velocity) / 127
            switch part {
            case .drums: drum(at, n.note, vel)
            case .bass:
                if eight && [.trap, .hipHop, .rnb, .reggaeton].contains(a.genre) { eight08(at, n.note, vel, seconds) } else { bass(at, n.note, vel, seconds) }
            case .strings: strings(at, n.note, vel, seconds)
            case .melody: hum(at, n.note, vel, seconds)
            case .keys: keysNote(at, n.note, vel, seconds)
            }
        }

        func keysNote(_ at: Int, _ note: Int, _ vel: Double, _ seconds: Double) {
            let f = Voices.hz(note)
            switch keys {
            case .harmonium: sample(at, BoothSounds.get(BoothSounds.harmonium), note - 60, vel * 0.5, -0.1, held: seconds)
            case .tumbi: sample(at, BoothSounds.get(BoothSounds.tumbi), note - 60, vel * 0.6, -0.15)
            case .electricPiano:
                var y = buffer(seconds + 0.25)
                let off = Int(seconds * r)
                var body = 1.0, bell = 1.0, tine = 1.0, rel = 1.0
                let kb = exp(-1 / (1.6 * r)), kl = exp(-1 / (0.4 * r)), kt = exp(-1 / (0.12 * r)), kr = exp(-1 / (0.07 * r))
                for i in y.indices {
                    let t = Double(i) / r
                    let s = sin(f * t) * body + sin(2 * f * t) * 0.25 * bell + sin(4.01 * f * t) * 0.08 * tine
                    y[i] = Float(s * min(1, t / 0.004) * vel * 0.42 * rel)
                    body *= kb; bell *= kl; tine *= kt
                    if i > off { rel *= kr }
                }
                add(at, y, -0.15)
            case .pluck:
                var y = buffer(min(seconds, 2.5) + 0.3)
                let period = max(2, Int((r / f).rounded()))
                var line = [Float](repeating: 0, count: period)
                var rnd = Rng(at * 31 + note)
                for i in 0..<period { line[i] = Float(rnd.next()) }
                var lastSample: Float = 0
                let off = Int(min(seconds, 2.5) * r)
                let damp: Float = 0.996
                for i in y.indices {
                    let j = i % period
                    let cur = line[j]
                    line[j] = 0.5 * (cur + lastSample) * (i > off ? 0.97 : damp)
                    lastSample = cur
                    y[i] = Float(Double(cur) * vel * 0.5)
                }
                add(at, y, -0.2)
            case .organ:
                var y = buffer(seconds + 0.08)
                let off = Int(seconds * r)
                var rel = 1.0
                let kr = exp(-1 / (0.03 * r))
                for i in y.indices {
                    let t = Double(i) / r
                    let trem = 1 + 0.05 * sin(6.2 * t)
                    let s = sin(f * t) + 0.6 * sin(2 * f * t) + 0.4 * sin(3 * f * t) + 0.2 * sin(4 * f * t) + 0.12 * sin(0.5 * f * t)
                    y[i] = Float(tanh(s * 0.8) * min(1, t / 0.01) * trem * vel * 0.26 * rel)
                    if i > off { rel *= kr }
                }
                add(at, y, -0.1)
            case .synth:
                var y = buffer(seconds + 0.18)
                let off = Int(seconds * r)
                var p1 = 0.0, p2 = 0.0, lp = 0.0, rel = 1.0
                let kr = exp(-1 / (0.06 * r))
                for i in y.indices {
                    let t = Double(i) / r
                    p1 += f * 1.003 / r; p2 += f * 0.997 / r
                    let saw = (2 * (p1 - p1.rounded(.down)) - 1) + (2 * (p2 - p2.rounded(.down)) - 1)
                    let cutoff = 600 + 2600 * exp(-t / 0.25) * vel
                    lp += (saw - lp) * min(1, 2 * .pi * cutoff / r)
                    let env = min(1, t / 0.005) * (0.6 + 0.4 * exp(-t / 0.3))
                    y[i] = Float(lp * env * vel * 0.22 * rel)
                    if i > off { rel *= kr }
                }
                add(at, y, -0.15)
            case .piano:
                // Six partials, the high ones fading first, a little brighter when played harder.
                var y = buffer(min(seconds, 4) + 0.3)
                let off = Int(min(seconds, 4) * r)
                var amp = [Double](repeating: 0, count: 6), decay = [Double](repeating: 0, count: 6)
                for h in 0..<6 {
                    amp[h] = pow(Double(h + 1), -1.25) * (h == 0 ? 1 : 0.45 + 0.55 * vel)
                    decay[h] = exp(-1 / ((2.8 / pow(Double(h + 1), 0.75)) * (note > 72 ? 0.6 : 1) * r))
                }
                var rel = 1.0
                let kr = exp(-1 / (0.09 * r))
                for i in y.indices {
                    let t = Double(i) / r
                    var s = 0.0
                    for h in 0..<6 {
                        s += sin(f * Double(h + 1) * (1 + 0.0004 * Double(h * h)) * t) * amp[h]
                        amp[h] *= decay[h]
                    }
                    y[i] = Float(s * min(1, t / 0.002) * vel * 0.36 * rel)
                    if i > off { rel *= kr }
                }
                add(at, y, -0.15)
            }
        }

        /// One of Booth's own sounds, moved by some semitones. With `held` seconds it stops when the key is let go.
        func sample(_ at: Int, _ sound: [Float], _ semitones: Int, _ level: Double, _ pan: Double, held: Double? = nil) {
            let step = Double(BoothSounds.rate) / r * pow(2, Double(semitones) / 12)
            let whole = Double(sound.count - 2) / step / r
            var y = buffer(held.map { min($0 + 0.25, whole) } ?? whole)
            let off = held.map { Int($0 * r) } ?? Int.max
            var rel = 1.0
            let kr = exp(-1 / (0.05 * r))
            for i in y.indices {
                let p = Double(i) * step
                let j = Int(p)
                guard j + 1 < sound.count else { break }
                y[i] = Float((Double(sound[j]) + Double(sound[j + 1] - sound[j]) * (p - Double(j))) * level * rel)
                if i > off { rel *= kr }
            }
            add(at, y, pan)
        }

        func bass(_ at: Int, _ note: Int, _ vel: Double, _ seconds: Double) {
            let f = Voices.hz(note)
            var y = buffer(seconds + 0.1)
            let off = Int(seconds * r)
            var rel = 1.0, lp = 0.0
            let kr = exp(-1 / (0.025 * r))
            for i in y.indices {
                let t = Double(i) / r
                let s = sin(f * t) + 0.32 * sin(2 * f * t) + 0.1 * sin(3 * f * t)
                lp += (s - lp) * 0.25
                let env = min(1, t / 0.005) * (0.72 + 0.28 * exp(-t / 0.25))
                y[i] = Float(tanh(lp * 1.2) * env * vel * 0.62 * rel)
                if i > off { rel *= kr }
            }
            add(at, y, 0)
        }

        func eight08(_ at: Int, _ note: Int, _ vel: Double, _ seconds: Double) {
            let f = Voices.hz(note)
            var y = buffer(max(seconds, 0.4) + 0.12)
            let off = Int(max(seconds, 0.4) * r)
            var phase = 0.0, rel = 1.0
            let kr = exp(-1 / (0.04 * r))
            for i in y.indices {
                let t = Double(i) / r
                phase += f * (1 + 0.6 * exp(-t / 0.03)) / r
                let env = min(1, t / 0.003) * exp(-t / 1.4)
                y[i] = Float(tanh(sin(phase) * 1.8) * env * vel * 0.7 * rel)
                if i > off { rel *= kr }
            }
            add(at, y, 0)
        }

        func strings(_ at: Int, _ note: Int, _ vel: Double, _ seconds: Double) {
            let f = Voices.hz(note)
            var y = buffer(seconds + 0.7)
            let off = Int(seconds * r)
            var p = [0, 0.33, 0.67]
            var lp = 0.0, lp2 = 0.0, rel = 1.0
            let kr = exp(-1 / (0.25 * r))
            let a1 = min(1, 2 * .pi * 1900 / r)
            for i in y.indices {
                let t = Double(i) / r
                let vib = 1 + 0.003 * sin(5.1 * t + Double(note) * 0.1)
                var s = 0.0
                for k in 0..<3 {
                    p[k] += f * vib * (1 + Double(k - 1) * 0.0045) / r
                    s += 2 * (p[k] - p[k].rounded(.down)) - 1
                }
                lp += (s / 3 - lp) * a1
                lp2 += (lp - lp2) * a1
                y[i] = Float(lp2 * min(1, t / 0.35) * vel * 0.4 * rel)
                if i > off { rel *= kr }
            }
            add(at, y, 0.1)
        }

        /// The guide tune: a soft hummed "ooh", with a little vibrato on held notes.
        func hum(_ at: Int, _ note: Int, _ vel: Double, _ seconds: Double) {
            let f = Voices.hz(note)
            var y = buffer(seconds + 0.15)
            let off = Int(seconds * r)
            var phase = 0.0, lp = 0.0, rel = 1.0
            let kr = exp(-1 / (0.045 * r))
            for i in y.indices {
                let t = Double(i) / r
                let vib = 1 + 0.005 * min(1, max(0, (t - 0.22) / 0.3)) * sin(5.5 * t)
                phase += f * vib / r
                let s = sin(phase) + 0.22 * sin(2 * phase) + 0.06 * sin(3 * phase)
                lp += (s - lp) * 0.3
                y[i] = Float(lp * min(1, t / 0.035) * vel * 0.42 * rel)
                if i > off { rel *= kr }
            }
            add(at, y, 0)
        }

        func drum(_ at: Int, _ note: Int, _ vel: Double) {
            if Arranger.isHandStroke(note) {
                let hand = kit.handDrum
                // The bass side sits on the singer's left, the high side on the right.
                sample(at, BoothSounds.get(hand, note), BoothSounds.tune(hand, note, a.key), vel * 0.8, note == Arranger.handBass ? -0.12 : 0.12)
                return
            }
            var rnd = Rng(at * 7 + note)
            switch note {
            case Arranger.kick:
                let (tau, top, bottom): (Double, Double, Double) = {
                    switch kit {
                    case .eightOhEight: return (0.75, 110, 42)
                    case .rock: return (0.3, 140, 50)
                    case .brushed: return (0.2, 100, 50)
                    case .dusty: return (0.24, 115, 48)
                    default: return (0.19, 150, 52)
                    }
                }()
                var y = buffer(tau * 4)
                var phase = 0.0, lp = 0.0
                let clicky = kit == .tight || kit == .rock || kit == .funk
                for i in y.indices {
                    let t = Double(i) / r
                    phase += (bottom + (top - bottom) * exp(-t / 0.032)) / r
                    let click = clicky ? rnd.next() * exp(-t / 0.002) * 0.4 : 0
                    let s = tanh(sin(phase) * 1.5) * exp(-t / tau) + click
                    lp += (s - lp) * (kit == .dusty ? 0.35 : 0.8)
                    y[i] = Float(lp * vel * 0.95)
                }
                add(at, y, 0)
            case Arranger.snare, Arranger.clap:
                let clap = note == Arranger.clap || kit == .eightOhEight
                let brush = kit == .brushed
                let (tone, tau): (Double, Double) = {
                    switch kit { case .funk: return (240, 0.09); case .rock: return (180, 0.2); case .dusty: return (190, 0.14); default: return (200, 0.12) }
                }()
                var y = buffer(brush ? 0.5 : 0.45)
                var phase = 0.0, lp = 0.0, prev = 0.0
                for i in y.indices {
                    let t = Double(i) / r
                    let n = rnd.next()
                    let hp = n - prev; prev = n
                    var s: Double
                    if brush { s = (n * 0.6 + hp * 0.2) * min(1, t / 0.015) * exp(-t / 0.22) * 0.6 }
                    else if clap {
                        s = n * (exp(-t / 0.008) * 0.6 + (t > 0.011 ? exp(-(t - 0.011) / 0.008) * 0.6 : 0) + (t > 0.022 ? exp(-(t - 0.022) / 0.11) : 0)) * 0.7
                    } else {
                        phase += tone / r
                        s = n * 0.62 * exp(-t / tau) + sin(phase) * 0.5 * exp(-t / 0.05)
                    }
                    lp += (s - lp) * (kit == .dusty || brush ? 0.4 : 0.85)
                    y[i] = Float(lp * vel * 0.85)
                }
                add(at, y, -0.05)
            case Arranger.rim:
                var y = buffer(0.12)
                for i in y.indices {
                    let t = Double(i) / r
                    y[i] = Float((sin(1700 * t) * 0.5 * exp(-t / 0.018) + rnd.next() * 0.25 * exp(-t / 0.008)) * vel * 0.7)
                }
                add(at, y, -0.1)
            case Arranger.closedHat, Arranger.openHat, Arranger.crash, Arranger.ride:
                let (tau, level, pan, bright): (Double, Double, Double, Bool) = {
                    switch note {
                    case Arranger.closedHat: return (kit == .eightOhEight ? 0.025 : 0.035, 0.32, 0.25, true)
                    case Arranger.openHat: return (0.22, 0.26, 0.25, true)
                    case Arranger.crash: return (1.1, 0.3, -0.25, true)
                    default: return (0.4, 0.2, 0.3, false)
                    }
                }()
                let dull = kit == .dusty || kit == .brushed
                var y = buffer(tau * 4)
                var prev = 0.0, lp = 0.0
                for i in y.indices {
                    let t = Double(i) / r
                    let n = rnd.next()
                    let hp = n - prev; prev = n
                    var s = (bright ? hp : n * 0.4 + hp * 0.6) * exp(-t / tau)
                    if note == Arranger.ride { s += sin(3100 * t) * 0.15 * exp(-t / 0.09) }
                    lp += (s - lp) * (dull ? 0.45 : 1)
                    y[i] = Float(lp * level * vel)
                }
                add(at, y, pan)
            default:
                // Toms, low to high across the kit.
                let f0: Double = note == 50 ? 200 : note == 47 ? 160 : note == 45 ? 130 : 100
                var y = buffer(0.9)
                var phase = 0.0
                for i in y.indices {
                    let t = Double(i) / r
                    phase += f0 * (1 + 0.5 * exp(-t / 0.04)) / r
                    y[i] = Float(sin(phase) * 0.8 * exp(-t / 0.28) * vel)
                }
                add(at, y, Double(note - 46) / 10)
            }
        }
    }
}

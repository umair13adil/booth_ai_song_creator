import Accelerate
import Foundation

/// One sung line: from the first note to the breath after it, in seconds of the take.
struct Phrase: Codable, Equatable {
    var start: Double
    var end: Double
    var levelDb: Double
    var seconds: Double { end - start }
}

/// How someone sings, measured from the take: what the three-ideas recommender decides from. VocalAnalysis says
/// what was sung (tempo, key, notes); this says how. Everything is measured on this Mac. A port of VocalTraits.cs.
struct VocalTraits: Codable, Equatable {
    var phrases: [Phrase] = []
    /// Sung range as MIDI notes: the 5th, 50th and 95th percentile, so one stray note doesn't count.
    var lowNote = 0.0
    var midNote = 0.0
    var highNote = 0.0
    /// New notes per second while singing.
    var notesPerSecond = 0.0
    /// 0..1: share of the sung time spent on notes held 0.7 s or longer.
    var longNotes = 0.0
    /// 0..1: share of the sung time spent sliding between notes.
    var slides = 0.0
    /// Difference between loud and quiet singing, in dB.
    var dynamicsDb = 0.0
    /// 0 dark .. 1 bright. Nil when only the low-passed analysis audio was available.
    var brightness: Double?
    /// 0 clear .. 1 breathy.
    var breathiness: Double?
    /// How far the room noise between lines sits below the singing, in dB (bigger is cleaner).
    var noiseBelowVoiceDb = 60.0
    /// 0..1: how regularly notes fall on the best tempo's beat.
    var beatStrength = 0.0

    /// Below this the take has no beat a drummer could follow.
    static let steadyBeat = 0.12
    var freeTime: Bool { beatStrength < VocalTraits.steadyBeat }
    var noisy: Bool { noiseBelowVoiceDb < 20 }
}

enum VocalTraitsAnalyzer {
    static let gap = 0.35       // a silence this long ends a line
    static let shortest = 0.25  // shorter blips are not lines

    /// `original` is the take at its own sample rate (mono): the analysis audio is cut above 5 kHz, where brightness
    /// and breath are.
    static func measure(_ a: VocalAnalysis, original: [Float]? = nil, rate: Double = 0) -> VocalTraits {
        let fs = a.frameSeconds
        let n = min(a.pitch.count, a.energy.count)
        guard n > 0, fs > 0 else { return VocalTraits() }
        let voiced = (0..<n).filter { a.pitch[$0] != nil }
        guard !voiced.isEmpty else { return VocalTraits() }

        let pitches = voiced.map { Double(a.pitch[$0]!) }.sorted()
        let levels = voiced.map { db(Double(a.energy[$0])) }.sorted()
        let notes = self.notes(a, n)
        let sung = Double(voiced.count) * fs
        let phrases = findPhrases(a, n)

        var slide = 0
        if n > 2 {
            for i in 2..<n {
                // Moving 0.25 to 2 semitones over two frames (about 43 ms) is a slide; more is a jump to another note.
                guard let p = a.pitch[i], let q = a.pitch[i - 2], a.pitch[i - 1] != nil else { continue }
                let d = abs(p - q)
                if d >= 0.25 && d <= 2 { slide += 1 }
            }
        }

        // Room noise: the frames outside the lines.
        var inLine = [Bool](repeating: false, count: n)
        for p in phrases {
            let from = max(0, Int(p.start / fs) - 4), to = min(n, Int(p.end / fs) + 12)
            if from < to { for i in from..<to { inLine[i] = true } }
        }
        let gaps = (0..<n).filter { !inLine[$0] }.map { db(Double(a.energy[$0])) }.sorted()
        let noise = gaps.count < 5 ? 60 : min(60, max(0, at(levels, 0.5) - at(gaps, 0.5)))

        let tone = original.map { self.tone($0, rate: rate, a) } ?? (nil, nil)
        let noteSeconds = notes.reduce(0) { $0 + $1.seconds }
        var t = VocalTraits()
        t.phrases = phrases
        t.lowNote = at(pitches, 0.05); t.midNote = at(pitches, 0.5); t.highNote = at(pitches, 0.95)
        t.notesPerSecond = Double(notes.count) / sung
        t.longNotes = notes.filter { $0.seconds >= 0.7 }.reduce(0) { $0 + $1.seconds } / max(sung, noteSeconds)
        t.slides = Double(slide) / Double(voiced.count)
        t.dynamicsDb = at(levels, 0.9) - at(levels, 0.1)
        t.brightness = tone.0
        t.breathiness = tone.1
        t.noiseBelowVoiceDb = noise
        t.beatStrength = beat(a)
        return t
    }

    static func db(_ v: Double) -> Double { 20 * log10(max(v, 1e-6)) }
    static func at(_ sorted: [Double], _ q: Double) -> Double { sorted[min(sorted.count - 1, max(0, Int(q * Double(sorted.count - 1))))] }

    static func findPhrases(_ a: VocalAnalysis, _ n: Int) -> [Phrase] {
        let fs = a.frameSeconds
        var o: [Phrase] = []
        var start = -1, last = -1
        func close() {
            guard start >= 0 else { return }
            if Double(last - start + 1) * fs >= shortest {
                var e = 0.0
                for i in start...last { e += Double(a.energy[i]) * Double(a.energy[i]) }
                o.append(Phrase(start: Double(start) * fs, end: Double(last + 1) * fs, levelDb: db(sqrt(e / Double(last - start + 1)))))
            }
            start = -1
        }
        for i in 0..<n where a.pitch[i] != nil {
            if start >= 0 && Double(i - last) * fs > gap { close() }
            if start < 0 { start = i }
            last = i
        }
        close()
        return o
    }

    /// Notes as runs of frames that stay within 0.7 semitones of the run's start, ended by silence, a jump or a new attack.
    static func notes(_ a: VocalAnalysis, _ n: Int) -> [(start: Double, seconds: Double)] {
        let fs = a.frameSeconds
        var o: [(start: Double, seconds: Double)] = []
        var start = -1
        var centre = 0.0
        func close(_ end: Int) {
            if start >= 0 && Double(end - start) * fs >= 0.06 { o.append((Double(start) * fs, Double(end - start) * fs)) }
            start = -1
        }
        for i in 0..<n {
            guard let p = a.pitch[i].map({ Double($0) }) else { close(i); continue }
            let attack = i < a.onset.count && a.onset[i] > 0.5 && start >= 0 && Double(i - start) * fs > 0.1
            if start >= 0 && (abs(p - centre) > 0.7 || attack) { close(i) }
            if start < 0 { start = i; centre = p } else { centre += (p - centre) * 0.15 }
        }
        close(n)
        return o
    }

    /// How alike the pattern of note starts is one beat (or two, or four) later, for the best tempo. 0 = no pulse.
    static func beat(_ a: VocalAnalysis) -> Double {
        guard a.onset.count >= 50, let best = a.tempos.first else { return 0 }
        // Smooth over about 60 ms: nobody sings with a drum machine's timing.
        let m = a.onset.count
        var x = [Double](repeating: 0, count: m)
        for i in 0..<m {
            var s = 0.0, c = 0.0
            for k in max(0, i - 1)...min(m - 1, i + 1) { s += Double(a.onset[k]); c += 1 }
            x[i] = s / c
        }
        let mean = x.reduce(0, +) / Double(m)
        for i in 0..<m { x[i] -= mean }
        let power = x.reduce(0) { $0 + $1 * $1 }
        guard power > 0 else { return 0 }
        func alike(_ lag: Double) -> Double {
            let l = Int(lag.rounded())
            guard l >= 1 && l < m / 2 else { return 0 }
            var s = 0.0
            for i in 0..<(m - l) { s += x[i] * x[i + l] }
            return s / power * Double(m) / Double(m - l)
        }
        let beat = 60 / best.bpm / a.frameSeconds
        return min(1, max(0, (alike(beat) + alike(beat * 2) + alike(beat * 4)) / 3))
    }

    /// Brightness from where the energy sits (spectral centroid), breathiness from how much of it is above 5 kHz.
    static func tone(_ mono: [Float], rate: Double, _ a: VocalAnalysis) -> (Double?, Double?) {
        let size = 2048
        guard rate >= 16_000, mono.count >= size, let setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .FORWARD) else { return (nil, nil) }
        defer { vDSP_DFT_DestroySetupD(setup) }
        var re = [Double](repeating: 0, count: size), im = [Double](repeating: 0, count: size)
        var outRe = [Double](repeating: 0, count: size), outIm = [Double](repeating: 0, count: size)
        var centroids: [Double] = []
        var high = 0.0, all = 0.0
        let step = max(size, mono.count / 1500)   // enough frames for a steady answer, whatever the length
        var p = 0
        while p + size <= mono.count {
            defer { p += step }
            let f = Int((Double(p) + Double(size) / 2) / rate / a.frameSeconds)
            guard f < a.pitch.count, a.pitch[f] != nil else { continue }
            for i in 0..<size {
                re[i] = Double(mono[p + i]) * (0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(size)))
                im[i] = 0
            }
            vDSP_DFT_ExecuteD(setup, re, im, &outRe, &outIm)
            var num = 0.0, den = 0.0
            for k in 1..<(size / 2) {
                let hz = Double(k) * rate / Double(size)
                if hz < 80 { continue }
                let pow = outRe[k] * outRe[k] + outIm[k] * outIm[k]
                let mag = sqrt(pow)
                num += hz * mag; den += mag
                all += pow
                if hz > 5000 { high += pow }
            }
            if den > 0 { centroids.append(num / den) }
        }
        guard !centroids.isEmpty, all > 0 else { return (nil, nil) }
        centroids.sort()
        // Sung voices sit around 900 Hz (dark, close) to 3500 Hz (bright, forward).
        let bright = min(1, max(0, (at(centroids, 0.5) - 900) / 2600))
        // Air above 5 kHz: about -45 dB for a clear tone, -20 dB for a breathy one.
        let breath = min(1, max(0, (10 * log10(max(high / all, 1e-9)) + 45) / 25))
        return (bright, breath)
    }
}

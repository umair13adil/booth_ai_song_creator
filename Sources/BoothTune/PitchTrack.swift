import BoothSound
import Foundation

/// The sung pitch every 5 ms, precise enough to retune from. YIN candidates per frame, then the smoothest path
/// through them, so a breathy note doesn't jump an octave. The same as the Windows app's PitchTrack.
public struct PitchTrack: Sendable {
    public static let frameSeconds = 0.005
    /// The analysis rate: 12 kHz.
    public static let rate = 12_000.0
    static let hop = 60, window = 400, minLag = 12, maxLag = 184, slots = 4   // at 12 kHz: 65 Hz to 1 kHz

    /// MIDI note (fractional) per frame; NaN where there's no pitch. Frame i is centred on i * frameSeconds.
    public let midi: [Float]

    public init(midi: [Float]) { self.midi = midi }

    /// The same singing, counted from another reference pitch (A = 440 Hz is the usual one).
    public func from(a4: Double) -> PitchTrack {
        abs(a4 - 440) < 0.01 ? self : PitchTrack(midi: midi.map { $0 - Float(12 * log2(a4 / 440)) })
    }

    /// Stretches of continuous pitch as [from, to) frames.
    public func voiced(minFrames: Int = 10) -> [(from: Int, to: Int)] {
        var o: [(from: Int, to: Int)] = []
        var i = 0
        while i < midi.count {
            if midi[i].isNaN { i += 1; continue }
            var j = i
            while j < midi.count && !midi[j].isNaN { j += 1 }
            if j - i >= minFrames { o.append((i, j)) }
            i = j
        }
        return o
    }

    /// The take, mono, at 12 kHz: two low-pass passes, then a linear step down.
    public static func analysisRate(_ buf: AudioBuffer) -> [Float] {
        var mono = buf.mono()
        if buf.sampleRate == Int(rate) { return mono }
        Biquad.lowPass(Double(buf.sampleRate), 5000).process(&mono)
        Biquad.lowPass(Double(buf.sampleRate), 5000).process(&mono)
        let step = Double(buf.sampleRate) / rate
        let n = Int(Double(mono.count) / step)
        guard n > 0, !mono.isEmpty else { return [] }
        var o = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let x = Double(i) * step
            let i0 = Int(x)
            let f = Float(x - Double(i0))
            let a = mono[min(i0, mono.count - 1)], b = mono[min(i0 + 1, mono.count - 1)]
            o[i] = a + (b - a) * f
        }
        return o
    }

    public static func of(_ take: AudioBuffer) -> PitchTrack { of(analysis: analysisRate(take)) }

    /// From samples already at 12 kHz.
    public static func of(analysis x: [Float]) -> PitchTrack {
        let frames = x.count / hop + 1
        let pad = window + maxLag
        var p = [Float](repeating: 0, count: x.count + 2 * pad)
        for i in 0..<x.count { p[pad + i] = x[i] }

        var level = [Float](repeating: 0, count: frames)
        var lag = [Double](repeating: 0, count: frames * slots)
        var cost = [Double](repeating: .infinity, count: frames * slots)
        p.withUnsafeBufferPointer { pp in
            let base = pp.baseAddress!
            for f in 0..<frames {
                let a = pad + f * hop - window / 2
                level[f] = (dot(base, a, a, window) / Float(window)).squareRoot()
            }
            let sorted = level.sorted()
            let loud = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.95)]
            let gate = max(0.0008, loud * 0.03)   // 30 dB under the loud parts
            lag.withUnsafeMutableBufferPointer { lp in
                cost.withUnsafeMutableBufferPointer { cp in
                    let lb = lp.baseAddress!, cb = cp.baseAddress!
                    let chunks = max(1, min(frames, ProcessInfo.processInfo.activeProcessorCount * 4))
                    DispatchQueue.concurrentPerform(iterations: chunks) { c in
                        let lo = c * frames / chunks, hi = (c + 1) * frames / chunks
                        for f in lo..<hi where level[f] > gate {
                            candidates(base, pad + f * hop, lb + f * slots, cb + f * slots)
                        }
                    }
                }
            }
            _ = gate
        }
        let sorted = level.sorted()
        let loud = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.95)]
        let gate = max(0.0008, loud * 0.03)
        return PitchTrack(midi: bestPath(frames, lag, cost, level, gate))
    }

    @inline(__always) static func dot(_ x: UnsafePointer<Float>, _ a: Int, _ b: Int, _ n: Int) -> Float {
        var s: Float = 0
        var i = 0
        while i + 4 <= n {
            s += x[a + i] * x[b + i] + x[a + i + 1] * x[b + i + 1] + x[a + i + 2] * x[b + i + 2] + x[a + i + 3] * x[b + i + 3]
            i += 4
        }
        while i < n { s += x[a + i] * x[b + i]; i += 1 }
        return s
    }

    /// The deepest dips of YIN's normalised difference function around `centre`.
    static func candidates(_ x: UnsafePointer<Float>, _ centre: Int, _ lag: UnsafeMutablePointer<Double>, _ cost: UnsafeMutablePointer<Double>) {
        var d = [Double](repeating: 0, count: maxLag + 2)
        var norm = [Double](repeating: 0, count: maxLag + 2)
        var sum = 0.0
        norm[0] = 1
        for t in 1...(maxLag + 1) {
            let a = centre - (window + t) / 2   // both windows straddle the centre, whatever the lag
            d[t] = max(0, Double(dot(x, a, a, window)) + Double(dot(x, a + t, a + t, window)) - 2 * Double(dot(x, a, a + t, window)))
            sum += d[t]
            norm[t] = sum <= 1e-12 ? 1 : d[t] * Double(t) / sum
        }
        for t in minLag...maxLag {
            if norm[t] >= 0.5 || norm[t] > norm[t - 1] || norm[t] >= norm[t + 1] { continue }
            let l = norm[t - 1], m = norm[t], r = norm[t + 1], curve = l - 2 * m + r
            let shift = curve > 1e-12 ? min(max((l - r) / (2 * curve), -0.5), 0.5) : 0
            // Twice the period fits just as well: lean towards the shorter one. The dip's true depth lies between samples.
            let depth = curve > 1e-12 ? m - (l - r) * (l - r) / (8 * curve) : m
            let c = max(0, depth) + 0.06 * log2(Double(t) / Double(minLag))
            var worst = 0
            for s in 1..<slots where cost[s] > cost[worst] { worst = s }
            if c < cost[worst] { cost[worst] = c; lag[worst] = Double(t) + shift }
        }
    }

    static func bestPath(_ frames: Int, _ lag: [Double], _ cost: [Double], _ level: [Float], _ gate: Float) -> [Float] {
        let un = slots   // the "no pitch" state
        let unCost = 0.6, turn = 0.25, perOctave = 2.0
        var midi = [Float](repeating: .nan, count: frames)
        if frames == 0 { return midi }
        var back = [UInt8](repeating: 0, count: frames * (slots + 1))
        var score = [Double](repeating: 0, count: slots + 1)
        var next = [Double](repeating: 0, count: slots + 1)
        for f in 0..<frames {
            for s in 0...un {
                let here = s == un ? (level[f] > gate ? unCost : 0) : cost[f * slots + s]
                if here.isInfinite { next[s] = here; continue }
                if f == 0 { next[s] = here; continue }
                var best = Double.infinity
                for q in 0...un {
                    if score[q].isInfinite { continue }
                    let move = (s == un) != (q == un) ? turn : s == un ? 0 : perOctave * abs(log2(lag[f * slots + s] / lag[(f - 1) * slots + q]))
                    if score[q] + move < best { best = score[q] + move; back[f * (slots + 1) + s] = UInt8(q) }
                }
                next[s] = best + here
            }
            swap(&score, &next)
        }
        var state = score.indices.min { score[$0] < score[$1] } ?? un
        for f in stride(from: frames - 1, through: 0, by: -1) {
            if state != un { midi[f] = Float(69 + 12 * log2(rate / lag[f * slots + state] / 440)) }
            state = Int(back[f * (slots + 1) + state])
        }
        return midi
    }
}

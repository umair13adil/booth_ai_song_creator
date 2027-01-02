import BoothSound
import Foundation

/// Moves a sung note up or down while keeping the voice's own character (TD-PSOLA): the take is cut into grains, one per
/// vibration of the vocal cords, and the grains are laid out closer together or further apart. Each grain keeps its
/// shape, so vowels don't turn into a chipmunk's. Parts without pitch pass through. The same as on Windows.
public final class VoiceShifter: @unchecked Sendable {
    let x: [Float]
    let rate: Int
    /// Per voiced stretch: where each vibration sits, in samples.
    private(set) var stretches: [[Double]] = []

    public init(_ samples: [Float], sampleRate: Int, pitch: PitchTrack) {
        x = samples
        rate = sampleRate
        var guide = samples
        Biquad.lowPass(Double(sampleRate), 900).process(&guide)
        let voiced = pitch.voiced()
        var found = [[Double]?](repeating: nil, count: voiced.count)
        let lock = NSLock()
        let g = guide
        DispatchQueue.concurrentPerform(iterations: voiced.count) { i in
            let m = Self.marks(g, samples, pitch, voiced[i].from, voiced[i].to, sampleRate)
            lock.lock(); found[i] = m; lock.unlock()
        }
        stretches = found.compactMap { $0 }.filter { $0.count >= 4 }
    }

    static func period(_ p: PitchTrack, _ sample: Double, _ from: Int, _ to: Int, _ rate: Int) -> Double {
        let f = min(max(sample / Double(rate) / PitchTrack.frameSeconds, Double(from)), Double(to - 1))
        let i = Int(f), j = min(i + 1, to - 1)
        let midi = Double(p.midi[i]) + Double(p.midi[j] - p.midi[i]) * (f - Double(i))
        return Double(rate) / (440 * pow(2, (midi - 69) / 12))
    }

    /// Finds the vibrations, starting from the strongest peak and stepping one period at a time both ways,
    /// each step landing where the wave looks most like the one before.
    static func marks(_ guide: [Float], _ x: [Float], _ p: PitchTrack, _ from: Int, _ to: Int, _ rate: Int) -> [Double]? {
        let s0 = max(0, Int(Double(from) * PitchTrack.frameSeconds * Double(rate))), s1 = min(x.count, Int(Double(to) * PitchTrack.frameSeconds * Double(rate)))
        if s1 - s0 < 8 { return nil }
        // Voices aren't symmetrical: follow whichever side of the wave has the sharper peaks.
        var hi: Float = 0, lo: Float = 0
        for i in s0..<s1 { hi = max(hi, guide[i]); lo = min(lo, guide[i]) }
        let sign: Float = hi >= -lo ? 1 : -1
        var anchor = s0
        for i in s0..<s1 where guide[i] * sign > guide[anchor] * sign { anchor = i }

        var after: [Double] = [], before: [Double] = []
        for dir in [1.0, -1.0] {
            var at = Double(anchor)
            while true {
                let period = Self.period(p, at, from, to, rate)
                let expect = at + dir * period
                if expect < Double(s0) || expect >= Double(s1) { break }
                at = step(guide, sign, at, expect, period)
                if dir > 0 { after.append(at) } else { before.append(at) }
            }
        }
        let marks = before.reversed() + [Double(anchor)] + after
        return onTheBurst(Array(marks), x)
    }

    /// Slides every mark by the same part of a vibration, to where the voice has most of its energy.
    static func onTheBurst(_ marks: [Double], _ x: [Float]) -> [Double] {
        let parts = 32
        if marks.count < 4 { return marks }
        var energy = [Double](repeating: 0, count: parts)
        for i in 0..<(marks.count - 1) {
            let period = marks[i + 1] - marks[i]
            for k in 0..<parts {
                let at = Int(marks[i] + period * Double(k) / Double(parts))
                if at > 0 && at < x.count { let d = Double(x[at] - x[at - 1]); energy[k] += d * d }
            }
        }
        var re = 0.0, im = 0.0
        for k in 0..<parts { re += energy[k] * cos(2 * .pi * Double(k) / Double(parts)); im += energy[k] * sin(2 * .pi * Double(k) / Double(parts)) }
        let turn = atan2(im, re) / (2 * .pi)
        var o = marks
        for i in 0..<marks.count {
            o[i] = marks[i] + turn * (i + 1 < marks.count ? marks[i + 1] - marks[i] : marks[i] - marks[i - 1])
        }
        return o
    }

    static func step(_ guide: [Float], _ sign: Float, _ at: Double, _ expect: Double, _ period: Double) -> Double {
        let half = Int(period * 0.6), reach = max(1, Int(period * 0.12)), a = Int(at.rounded()), e = Int(expect.rounded())
        if a - half < 0 || a + half >= guide.count || e - half - reach - 1 < 0 || e + half + reach + 1 >= guide.count { return expect }
        let len = 2 * half + 1
        return guide.withUnsafeBufferPointer { gp -> Double in
            let g = gp.baseAddress!
            let ea = Double(PitchTrack.dot(g, a - half, a - half, len))
            var top: Float = 1e-9
            for i in (e - half)...(e + half) { top = max(top, g[i] * sign) }
            var score = [Double](repeating: 0, count: 2 * reach + 1)
            var best = reach
            for k in -reach...reach {
                let c = e + k
                let like = Double(PitchTrack.dot(g, a - half, c - half, len)) / (ea * Double(PitchTrack.dot(g, c - half, c - half, len)) + 1e-18).squareRoot()
                score[k + reach] = like + 0.15 * Double(g[c] * sign / top) - 0.05 * Double(abs(k)) / Double(reach)
                if score[k + reach] > score[best] { best = k + reach }
            }
            var shift = 0.0
            if best > 0 && best < 2 * reach {
                let l = score[best - 1], m = score[best], r = score[best + 1], curve = l - 2 * m + r
                if curve < -1e-12 { shift = min(max((l - r) / (2 * curve), -0.5), 0.5) }
            }
            return Double(e + best - reach) + shift
        }
    }

    /// The take moved by `semitones(seconds)`. `through` is how much of the parts without pitch (breaths, s, t) to keep.
    /// `source` is what gets moved when it isn't the sound the vibrations were found in: one side of a stereo take.
    public func shift(_ semitones: @escaping @Sendable (Double) -> Double, through: Float = 1, source: [Float]? = nil) -> [Float] {
        let x = source.flatMap { $0.count == self.x.count ? $0 : nil } ?? self.x
        var o = x.map { $0 * through }
        let rate = self.rate
        let lock = NSLock()
        let all = stretches
        DispatchQueue.concurrentPerform(iterations: all.count) { si in
            let m = all[si]
            let start = max(0, Int(m[0].rounded(.up))), end = min(x.count, Int(m[m.count - 1]) + 1)
            if end <= start { return }
            var y = [Float](repeating: 0, count: end - start)
            var i = 0
            var last = Double.nan
            var t = m[0]
            while t <= m[m.count - 1] {
                while i < m.count - 1 && abs(m[i + 1] - t) <= abs(m[i] - t) { i += 1 }
                let before = i > 0 ? m[i] - m[i - 1] : m[1] - m[0]
                let after = i < m.count - 1 ? m[i + 1] - m[i] : m[m.count - 1] - m[m.count - 2]
                let ratio = pow(2, min(max(semitones(t / Double(rate)), -14), 14) / 12)
                // Moving up, the grains sit closer than they are long: cut to the new spacing so they still add up to one voice.
                let next = after / ratio
                Self.grain(x, &y, start, m[i], t, min(before, last.isNaN ? before : last), min(after, next))
                last = next
                t += max(next, 1)
            }
            // Blend into the untouched take at both ends of the stretch.
            let fade = min(Int(Double(rate) * 0.006), y.count / 4)
            lock.lock()
            for k in 0..<y.count {
                let g = min(1, Float(min(k + 1, y.count - k)) / Float(fade + 1))
                o[start + k] = o[start + k] * (1 - g) + y[k] * g
            }
            lock.unlock()
        }
        return o
    }

    static func grain(_ x: [Float], _ y: inout [Float], _ start: Int, _ from: Double, _ to: Double, _ before: Double, _ after: Double) {
        let a = max(start, Int((to - before).rounded(.up))), b = min(start + y.count - 1, Int((to + after).rounded(.down)))
        if b < a { return }
        for n in a...b {
            let d = Double(n) - to
            let w = 0.5 + 0.5 * cos(.pi * d / (d < 0 ? before : after))
            y[n - start] += Float(w * at(x, from + d))
        }
    }

    /// The take between samples (cubic).
    @inline(__always) static func at(_ x: [Float], _ p: Double) -> Double {
        let i = Int(p.rounded(.down))
        let f = p - Double(i)
        @inline(__always) func s(_ k: Int) -> Double { k >= 0 && k < x.count ? Double(x[k]) : 0 }
        let a = s(i - 1), b = s(i), c = s(i + 1), d = s(i + 2)
        return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
    }
}
